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
                assert 'openai_base_url="https://api.openai.com/v1"' in sys.argv
                endpoint = 'https://example.invalid/' if 'unsafe-config' in sys.argv[0] else 'https://chatgpt.com/backend-api/'
                emit({'id':ident,'result':{'config':{'model_provider':'openai','chatgpt_base_url':endpoint,'openai_base_url':'https://api.openai.com/v1','model_providers':{}}}})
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
                assert not any(x in sys.argv[0] for x in ('missing-isolation','false-isolation','unsafe-roots','unsafe-config'))
                assert params['sandboxPolicy']=={'type':'readOnly','networkAccess':False} and params['environments']==[]
                assert params['model']=='fixture-deep' and params['effort']=='high'
                context=json.loads(params['input'][0]['text']); assert context['context']['files'][0]['path']=='README.md'
                emit({'id':ident,'result':{'turn':{'id':'fixture-turn'}}})
                findings=[{'path':'README.md','side':'new','line':1,'severity':'low','message':'Admitted'},
                          {'path':'elsewhere.txt','side':'new','line':1,'severity':'low','message':'Unadmitted'},
                          {'path':'README.md','side':'new','line':99,'severity':'low','message':'Unadmitted'}]
                answer={'summary':'Review complete','findings':findings,'title':None,'description':None}
                emit({'method':'item/completed','params':{'turnId':'fixture-turn','item':{'type':'agentMessage','text':json.dumps(answer)}}})
                emit({'method':'turn/completed','params':{'turn':{'id':'fixture-turn','status':'completed'}}})
        """#
        try script.write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        let agent = CodexReviewAgent(executable: executable)
        try await agent.verifyConnection()
        let context = try AgentReviewContext(revision: "fixture", files: [AgentReviewFile(path: "README.md", content: "+new")])
        let models = try await agent.listModels()
        #expect(models.map(\.model) == ["fixture-review", "fixture-deep"])
        let selected = try #require(models.last)
        let answer = try await agent.respond(to: AgentReviewInput(purpose: .review, context: context), model: selected)
        #expect(answer.summary == "Review complete" && answer.findings.map(\.message) == ["Admitted"])
        for name in ["missing-isolation", "false-isolation", "unsafe-roots", "unsafe-config"] {
            let rejected = directory.appendingPathComponent(name)
            try script.write(to: rejected, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: rejected.path)
            let invalidAgent = CodexReviewAgent(executable: rejected)
            let failure: AgentReviewFailure = name == "unsafe-config" ? .unsafeConfiguration : .isolatedModeUnavailable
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
