import Foundation
import Testing
@testable import GtreeCore

struct AgentReviewTests {
    @Test func capturesOnlyImmutableTrackedReviewContent() async throws {
        let git = GitService()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("gtree-agent-context-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        _ = try await git.git(directory, ["init", "-b", "main"])
        _ = try await git.git(directory, ["config", "user.name", "Gtree Tests"])
        _ = try await git.git(directory, ["config", "user.email", "test@example.test"])
        _ = try await git.git(directory, ["config", "commit.gpgsign", "false"])
        let readme = directory.appendingPathComponent("README.md")
        try "Before\n".write(to: readme, atomically: true, encoding: .utf8)
        _ = try await git.git(directory, ["add", "README.md"])
        _ = try await git.git(directory, ["commit", "-m", "Base"])
        let base = try await git.headSummary(directory).id
        try "After\n".write(to: readme, atomically: true, encoding: .utf8)
        try "fixture-password\n".write(to: directory.appendingPathComponent(".env"), atomically: true, encoding: .utf8)
        _ = try await git.git(directory, ["add", "README.md", ".env"])
        _ = try await git.git(directory, ["commit", "-m", "Feature"])
        let head = try await git.headSummary(directory).id
        try "Uncommitted private edit\n".write(to: readme, atomically: true, encoding: .utf8)
        let context = try await git.agentBranchContext(directory, source: head, target: base)
        #expect(context.files.map(\.path) == ["README.md"] && context.omittedFileCount == 1)
        #expect(context.files[0].content.contains("+After") && !context.files[0].content.contains("Uncommitted"))
        let snapshot = try await git.agentRepositoryContext(directory, revision: head)
        #expect(snapshot.files.map(\.content) == ["After\n"] && snapshot.omittedFileCount == 1)
    }

    @Test func hostedReviewAddsOnlyMatchingImmutableHeadSource() async throws {
        let git = GitService()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("gtree-contextual-review-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        _ = try await git.git(directory, ["init", "-b", "main"])
        _ = try await git.git(directory, ["config", "user.name", "Gtree Tests"])
        _ = try await git.git(directory, ["config", "user.email", "test@example.test"])
        _ = try await git.git(directory, ["config", "commit.gpgsign", "false"])
        let source = directory.appendingPathComponent("Example.swift")
        let sensitive = directory.appendingPathComponent("Settings.swift")
        let contextLines = (1...12).map { "// unchanged context \($0)" }.joined(separator: "\n")
        let old = "func unchangedHelper() {}\n" + contextLines + "\nlet value = 1\n"
        let new = "func unchangedHelper() {}\n" + contextLines + "\nlet value = 2\n"
        let secretPrefix = #"    let api_key = "fictional-fixture-secret""# + "\n" + contextLines + "\n"
        try old.write(to: source, atomically: true, encoding: .utf8)
        try (secretPrefix + "let value = 1\n").write(to: sensitive, atomically: true, encoding: .utf8)
        _ = try await git.git(directory, ["add", "."])
        _ = try await git.git(directory, ["commit", "-m", "Base"])
        let base = try await git.headSummary(directory).id
        try new.write(to: source, atomically: true, encoding: .utf8)
        try (secretPrefix + "let value = 2\n").write(to: sensitive, atomically: true, encoding: .utf8)
        _ = try await git.git(directory, ["add", "."])
        _ = try await git.git(directory, ["commit", "-m", "Change"])
        let head = try await git.headSummary(directory).id
        let patch = try await git.git(directory, ["diff", base, head, "--", "Example.swift"])
        let secretPatch = try await git.git(directory, ["diff", base, head, "--", "Settings.swift"])
        let files = [
            HostedReviewFile(path: "Example.swift", previousPath: nil, status: "modified", patch: patch, additions: 1, deletions: 1),
            HostedReviewFile(path: "Settings.swift", previousPath: nil, status: "modified", patch: secretPatch, additions: 1, deletions: 1),
            HostedReviewFile(path: "Missing.swift", previousPath: nil, status: "modified", patch: "@@ -1 +1 @@\n-old\n+new", additions: 1, deletions: 1)
        ]
        try "uncommitted private edit\n".write(to: source, atomically: true, encoding: .utf8)
        _ = try await git.git(directory, ["add", "Example.swift"])
        _ = try await git.git(directory, ["commit", "-m", "Unrelated later commit"])
        let later = try await git.headSummary(directory).id
        _ = try await git.git(directory, ["replace", head, later])
        let review = try await git.agentHostedReviewContext(directory, revision: head, files: files)
        #expect(review.files.map(\.path) == files.map(\.path))
        let contextual = try #require(review.files.first { $0.path == "Example.swift" })
        let filtered = try #require(review.files.first { $0.path == "Settings.swift" })
        let missing = try #require(review.files.first { $0.path == "Missing.swift" })
        #expect(contextual.content == patch)
        #expect(contextual.headSource == new)
        #expect(contextual.headSource?.contains("unchangedHelper") == true)
        #expect(filtered.headSource == nil)
        #expect(missing.headSource == nil)
        #expect(!review.contains(AgentReviewFinding(path: "Example.swift", side: "new", line: 1, severity: "low", message: "Outside patch")))
        #expect(review.contains(AgentReviewFinding(path: "Example.swift", side: "new", line: 14, severity: "low", message: "Changed line")))
        try AgentReviewInput(purpose: .review, context: review).validateForTransfer()
        let missingRevision = try await git.agentHostedReviewContext(directory, revision: String(repeating: "f", count: 40), files: files)
        #expect(missingRevision.files.map(\.content) == review.files.map(\.content))
        #expect(missingRevision.files.allSatisfy { $0.headSource == nil })
    }

    @Test func hostedReviewOmitsIncompletePatchesInsteadOfGuessing() throws {
        let patch = "@@ -1 +1 @@\n-old\n+new"
        let files = [
            HostedReviewFile(path: "Complete.swift", previousPath: nil, status: "modified", patch: patch, additions: 1, deletions: 1),
            HostedReviewFile(path: "Incomplete.swift", previousPath: nil, status: "modified", patch: patch, additions: 2, deletions: 1)
        ]
        let context = try AgentReviewContext.fromHosted(revision: "fixture", files: files,
                                                         headSources: ["Complete.swift": "new\ncontext", "Incomplete.swift": "new\ncontext"])
        #expect(context.files.map(\.path) == ["Complete.swift"])
        #expect(context.omittedFileCount == 1)
    }

    @Test func supplementalSourceRespectsPatchCoverageAndTransferValidation() throws {
        let patch = "@@ -1 +1 @@\n-old\n+new"
        let files = (0..<4).map { index in
            AgentReviewFile(path: "Example\(index).swift", content: patch, format: .unifiedDiff,
                            headSource: "new\n" + String(repeating: "context ", count: 6_000))
        }
        let context = try AgentReviewContext(revision: "fixture", files: files)
        #expect(context.files.count == 4)
        #expect(context.files.filter { $0.headSource != nil }.count == 3)
        #expect(context.files.reduce(0) { $0 + $1.textBytes } <= AgentReviewContext.totalByteLimit)
        let mismatching = try AgentReviewContext(revision: "fixture", files: [
            AgentReviewFile(path: "Example.swift", content: patch, format: .unifiedDiff, headSource: "wrong\n")
        ])
        #expect(mismatching.files[0].headSource == nil)
        let safe = try AgentReviewInput(purpose: .review, context: context)
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(safe)) as? [String: Any])
        var decoded = try #require(json["context"] as? [String: Any])
        var entries = try #require(decoded["files"] as? [[String: Any]])
        entries[0]["headSource"] = "new\n" + #"let api_key = "fictional-fixture-secret""#
        decoded["files"] = entries
        json["context"] = decoded
        let forged = try JSONDecoder().decode(AgentReviewInput.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(throws: AgentReviewFailure.sensitiveInput) { try forged.validateForTransfer() }
    }

    @Test func filtersSensitivePathsAndTokensAndValidatesDiffAnchors() throws {
        let context = try AgentReviewContext(revision: "fixture", files: [
            AgentReviewFile(path: ".env", content: "PASSWORD=fixture"),
            AgentReviewFile(path: "Credentials.swift", content: "let token = \"ghp_fixture123456789012345\""),
            AgentReviewFile(path: "README.md", content: "@@ -1 +1 @@\n-old\n+new")
        ])
        #expect(context.files.map(\.path) == ["README.md"])
        #expect(context.omittedFileCount == 2)
        #expect(throws: AgentReviewFailure.sensitiveInput) { try AgentReviewInput(purpose: .question, context: context, question: "api_key = \"fixture-secret-value\"") }
        let file = HostedReviewFile(path: "README.md", previousPath: nil, status: "modified", patch: context.files[0].content, additions: 1, deletions: 1)
        let finding = AgentReviewFinding(path: "README.md", side: "new", line: 1, severity: "medium", message: "Add an example")
        #expect(finding.anchor(in: [file]) == HostedLineAnchor(path: "README.md", side: .new, line: 1))
        let invalid = AgentReviewFinding(path: "README.md", side: "new", line: 100, severity: "medium", message: "Invalid")
        #expect(invalid.anchor(in: [file]) == nil)
    }

    @Test func anchorIndexMatchesLiveValidationForLargeReviewAndIncompletePatches() {
        let lineCount = 1_500
        let patch = "@@ -0,0 +1,\(lineCount) @@\n" + (1...lineCount).map { "+let value\($0) = \($0)" }.joined(separator: "\n")
        let files = (0..<6).map { number in
            HostedReviewFile(path: "Source\(number).swift", previousPath: nil, status: "added", patch: patch, additions: lineCount, deletions: 0)
        } + [HostedReviewFile(path: "Partial.swift", previousPath: nil, status: "added", patch: patch, additions: lineCount + 1, deletions: 0)]
        let findings = (0..<100).map { number in
            AgentReviewFinding(path: "Source\(number % 6).swift", side: "new", line: number * 13 + 1, severity: "low", message: "Fixture finding")
        } + [AgentReviewFinding(path: "Partial.swift", side: "new", line: 1, severity: "low", message: "Incomplete"),
             AgentReviewFinding(path: "Source0.swift", side: "old", line: 1, severity: "low", message: "Wrong side"),
             AgentReviewFinding(path: "Source0.swift", side: "new", line: lineCount + 1, severity: "low", message: "Outside diff")]
        let clock = ContinuousClock()
        let start = clock.now
        let uncached = (0..<3).map { _ in findings.map { $0.anchor(in: files) } }
        let baseline = start.duration(to: clock.now)
        let indexedStart = clock.now
        let index = HostedReviewAnchorIndex(files: files)
        let indexed = (0..<3).map { _ in findings.map { $0.anchor(in: index) } }
        let elapsed = indexedStart.duration(to: clock.now)
        #expect(indexed == uncached)
        #expect(indexed[0].compactMap { $0 }.count == 100)
        print("AI review anchor benchmark: \(findings.count * 3) lookups, uncached \(baseline), indexed including construction \(elapsed)")
    }

    @Test func requiresToolFreeEphemeralModeAndParsesStructuredResponse() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("gtree-agent-test-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let executable = directory.appendingPathComponent("fixture-codex")
        let script = #"""
        #!/usr/bin/python3
        import sys, json, os
        def emit(value):
            print(json.dumps(value), flush=True)
        for line in sys.stdin:
            req=json.loads(line); method=req['method']; params=req.get('params',{}); ident=req.get('id')
            if method == 'initialize': emit({'id':ident,'result':{}})
            elif method == 'initialized': pass
            elif method == 'config/read':
                assert 'chatgpt_base_url="https://chatgpt.com/backend-api/"' in sys.argv
                assert 'openai_base_url="https://chatgpt.com/backend-api/codex"' in sys.argv
                endpoint = 'https://example.invalid/' if 'unsafe-config' in sys.argv[0] else 'https://chatgpt.com/backend-api/'
                emit({'id':ident,'result':{'config':{'model_provider':'openai','chatgpt_base_url':endpoint,'openai_base_url':'https://chatgpt.com/backend-api/codex','model_providers':{}}}})
            elif method == 'modelProvider/list':
                route='https://api.openai.com/v1' if 'wrong-provider-route' in sys.argv[0] else 'https://chatgpt.com/backend-api/codex'
                emit({'id':ident,'result':{'defaultProviderId':'openai','data':[{'id':'openai','baseUrl':route}]}})
            elif method == 'account/read': emit({'id':ident,'result':{'account':{'type':'chatgpt'}}})
            elif method == 'model/list':
                assert params['modelProvider']=='openai' and not params['includeHidden']
                if 'cursor' not in params:
                    emit({'id':ident,'result':{'data':[{'model':'fixture-review','displayName':'Fixture Review','defaultReasoningEffort':'low','isDefault':True},{'model':'hidden','displayName':'Hidden','hidden':True}],'nextCursor':'page2'}})
                else:
                    assert params['cursor']=='page2'
                    emit({'id':ident,'result':{'data':[{'model':'fixture-deep','displayName':'Fixture Deep','defaultReasoningEffort':'high','isDefault':False}],'nextCursor':None}})
            elif method == 'thread/start':
                assert params['isolatedDynamicTools'] and params['ephemeral'] and params['approvalPolicy']=='never' and params['sandbox']=='read-only'
                assert params['dynamicTools']==[] and params['environments']==[] and params['baseInstructions'] and params['developerInstructions']
                if 'model' in params: assert params['model']=='fixture-deep'
                assert 'GITHUB_TOKEN' not in os.environ and 'OPENAI_API_KEY' not in os.environ
                result={'thread':{'id':'fixture-thread','ephemeral':True,'environments':[]},'isolatedDynamicTools':True,
                    'approvalPolicy':'never','modelProvider':'openai','sandbox':{'type':'readOnly','networkAccess':False},
                    'cwd':params['cwd'],'runtimeWorkspaceRoots':[],'instructionSources':[],'model':params.get('model','fixture-review')}
                if 'missing-isolation' in sys.argv[0]: result.pop('isolatedDynamicTools')
                if 'false-isolation' in sys.argv[0]: result['isolatedDynamicTools']=False
                if 'unsafe-roots' in sys.argv[0]: result['runtimeWorkspaceRoots']=['/']
                emit({'id':ident,'result':result})
            elif method == 'turn/start':
                assert not any(x in sys.argv[0] for x in ('missing-isolation','false-isolation','unsafe-roots','unsafe-config','wrong-provider-route'))
                assert params['sandboxPolicy']=={'type':'readOnly','networkAccess':False} and params['environments']==[]
                assert params['model']=='fixture-deep' and params['effort']=='high'
                context=json.loads(params['input'][0]['text']); assert context['context']['files'][0]['path']=='README.md'
                assert context['context']['files'][0]['headSource']=='new\ncontext'
                mode=os.path.basename(sys.argv[0])
                findings=[{'path':'README.md','side':'new','line':1,'severity':'low','message':'Admitted'},
                          {'path':'elsewhere.txt','side':'new','line':1,'severity':'low','message':'Unadmitted'},
                          {'path':'README.md','side':'new','line':99,'severity':'low','message':'Unadmitted'}]
                answer={'summary':'Review complete','findings':findings,'title':None,'description':None}
                item={'type':'agentMessage','text':json.dumps(answer),'phase':'final_answer'}
                def completed_item(item, thread='fixture-thread'):
                    emit({'method':'item/completed','params':{'threadId':thread,'turnId':'fixture-turn','item':item}})
                def completed_turn(status='completed',items=None,error=None):
                    emit({'method':'turn/completed','params':{'threadId':'fixture-thread','turn':{'id':'fixture-turn','status':status,'items':items or [],'error':error}}})
                if mode == 'early-result':
                    completed_item(item)
                    completed_turn()
                if mode == 'early-terminal-ack-answer': completed_turn()
                reply={'id':'fixture-turn','status':'inProgress','items':[]}
                if mode in ('terminal-reply','early-terminal-ack-answer'): reply={'id':'fixture-turn','status':'completed','items':[item]}
                emit({'id':ident,'result':{'turn':reply}})
                if mode in ('early-result','terminal-reply','early-terminal-ack-answer'): continue
                if mode == 'terminal-items': completed_turn(items=[item]); continue
                if mode == 'stable-answer': completed_turn(items=[dict(item,phase='partial_answer')]); continue
                if mode == 'legacy-answer': completed_turn(items=[{'type':'agentMessage','text':json.dumps(answer)}]); continue
                if mode == 'unexpected-terminal-tool': completed_turn(items=[item,{'type':'commandExecution'}]); continue
                if mode == 'failed-usage': completed_turn('failed',error={'codexErrorInfo':'usageLimitExceeded','message':'untrusted test details'}); continue
                if mode == 'failed-authorization': completed_turn('failed',error={'codexErrorInfo':'unauthorized','message':'untrusted test details'}); continue
                if mode in ('failed-rate','failed-rate-generic','failed-terminal-specific'):
                    emit({'method':'error','params':{'threadId':'fixture-thread','turnId':'fixture-turn','willRetry':False,'error':{'codexErrorInfo':{'responseStreamConnectionFailed':{'httpStatusCode':429}},'message':'private fixture details'}}})
                    error={'codexErrorInfo':'other'} if mode=='failed-rate-generic' else {'codexErrorInfo':'usageLimitExceeded'} if mode=='failed-terminal-specific' else None
                    completed_turn('failed',error=error); continue
                if mode == 'failed-usage-generic-notification':
                    for code in ('usageLimitExceeded','other'):
                        emit({'method':'error','params':{'threadId':'fixture-thread','turnId':'fixture-turn','willRetry':False,'error':{'codexErrorInfo':code,'message':'private fixture details'}}})
                    completed_turn('failed',error={'codexErrorInfo':'other'}); continue
                if mode == 'interrupted': completed_turn('interrupted'); continue
                if mode == 'unrelated-thread': completed_item(item,thread='other-thread'); completed_turn(); continue
                if mode == 'commentary-only': completed_item({'type':'agentMessage','phase':'commentary','text':json.dumps(answer)}); completed_turn(); continue
                if mode == 'invalid-json': completed_item({'type':'agentMessage','phase':'final_answer','text':'not JSON'}); completed_turn(); continue
                completed_item(item)
                completed_item({'type':'agentMessage','phase':'commentary','text':'still working'})
                completed_turn()
        """#
        try script.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        let agent = CodexReviewAgent(executable: executable)
        try await agent.verifyConnection()
        let context = try AgentReviewContext(revision: "fixture", files: [
            AgentReviewFile(path: "README.md", content: "@@ -1 +1 @@\n-old\n+new", format: .unifiedDiff, headSource: "new\ncontext")
        ])
        let models = try await agent.listModels()
        #expect(models.map(\.model) == ["fixture-review", "fixture-deep"])
        let selected = try #require(models.last)
        await #expect(throws: AgentReviewFailure.staleLocalSnapshot) {
            try await agent.respond(to: AgentReviewInput(purpose: .review, context: context), model: selected) {
                throw AgentReviewFailure.staleLocalSnapshot
            }
        }
        let answer = try await agent.respond(to: AgentReviewInput(purpose: .review, context: context), model: selected)
        #expect(answer.summary == "Review complete" && answer.findings.map(\.message) == ["Admitted"])
        for name in ["early-result", "terminal-items", "terminal-reply", "early-terminal-ack-answer", "stable-answer", "legacy-answer"] {
            let alternate = directory.appendingPathComponent(name)
            try script.write(to: alternate, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: alternate.path)
            let result = try await CodexReviewAgent(executable: alternate).respond(to: AgentReviewInput(purpose: .review, context: context), model: selected)
            #expect(result == answer)
        }
        let rejectedResults: [(String, AgentReviewFailure)] = [
            ("unexpected-terminal-tool", .isolatedModeUnavailable), ("failed-usage", .usageLimit),
            ("failed-rate", .rateLimited), ("failed-rate-generic", .rateLimited),
            ("failed-usage-generic-notification", .usageLimit), ("failed-terminal-specific", .usageLimit), ("failed-authorization", .providerUnauthorized), ("interrupted", .interrupted), ("unrelated-thread", .malformedResponse),
            ("commentary-only", .malformedResponse), ("invalid-json", .malformedResponse)
        ]
        for (name, failure) in rejectedResults {
            let rejected = directory.appendingPathComponent(name)
            try script.write(to: rejected, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: rejected.path)
            await #expect(throws: failure) {
                try await CodexReviewAgent(executable: rejected).respond(to: AgentReviewInput(purpose: .review, context: context), model: selected)
            }
        }
        for name in ["missing-isolation", "false-isolation", "unsafe-roots", "unsafe-config", "wrong-provider-route"] {
            let rejected = directory.appendingPathComponent(name)
            try script.write(to: rejected, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: rejected.path)
            let invalidAgent = CodexReviewAgent(executable: rejected)
            let failure: AgentReviewFailure = ["unsafe-config", "wrong-provider-route"].contains(name) ? .unsafeConfiguration : .isolatedModeUnavailable
            await #expect(throws: failure) {
                try await invalidAgent.respond(to: AgentReviewInput(purpose: .review, context: context), model: selected)
            }
        }
    }

    @Test func decodedReviewInputCannotBypassAdmissionChecks() throws {
        let context = try AgentReviewContext(revision: "fixture", files: [AgentReviewFile(path: "README.md", content: "fictional code")])
        let input = try AgentReviewInput(purpose: .review, context: context)
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(input)) as? [String: Any])
        var decodedContext = try #require(json["context"] as? [String: Any])
        decodedContext["files"] = [["path": ".git-credentials", "content": "fictional secret", "format": "source"]]
        json["context"] = decodedContext
        let forged = try JSONDecoder().decode(AgentReviewInput.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(throws: AgentReviewFailure.noReviewableContent) { try forged.validateForTransfer() }
        try input.validateForTransfer()
    }

    @Test func filtersCredentialFormatsAndConstrainsFindingsToAdmittedLines() throws {
        let excluded = [".docker/config.json", "deployment/.kube/config", "keys/signing.p8", "keystore.jks", "infra/terraform.tfstate",
                        ".git-credentials", "config/service-account.prod.json", "secrets.toml"]
        let files = excluded.map { AgentReviewFile(path: $0, content: "fictional credential file") } + [
            AgentReviewFile(path: "config.json", content: #"{"refresh_token":"fictional-fixture-token"}"#),
            AgentReviewFile(path: "settings.env", content: "password=fictional-fixture-password"),
            AgentReviewFile(path: "sample.swift", content: "@@ -10 +10 @@\n-old\n+new", format: .unifiedDiff),
            AgentReviewFile(path: "selection.swift", content: "old — | new 21 | +value\nold 8 | new — | -before", format: .selectedLines),
            AgentReviewFile(path: "source.swift", content: "one\ntwo\n", format: .source)
        ]
        let context = try AgentReviewContext(revision: "fixture", files: files)
        #expect(context.files.map(\.path) == ["sample.swift", "selection.swift", "source.swift"])
        #expect(context.omittedFileCount == excluded.count + 2)
        func finding(_ path: String, _ side: String, _ line: Int) -> AgentReviewFinding {
            AgentReviewFinding(path: path, side: side, line: line, severity: "low", message: "Fixture")
        }
        #expect(context.contains(finding("sample.swift", "old", 10)))
        #expect(context.contains(finding("selection.swift", "new", 21)))
        #expect(context.contains(finding("selection.swift", "old", 8)))
        #expect(!context.contains(finding("selection.swift", "new", 8)))
        #expect(!context.contains(finding("sample.swift", "new", 11)))
        #expect(context.contains(finding("source.swift", "new", 2)))
        #expect(!context.contains(finding("source.swift", "new", 3)))
        #expect(!context.contains(finding("source.swift", "old", 1)))
        #expect(!context.contains(finding("secrets.toml", "new", 1)))
    }
}
