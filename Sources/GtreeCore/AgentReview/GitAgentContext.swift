import Foundation

extension GitService {
    /// Compare immutable locally available source and target objects. No checkout,
    /// external diff driver, working-tree file or Git credential store is consulted.
    public func agentBranchContext(_ directory: URL, source: String, target: String) throws -> AgentReviewContext {
        try validateAgentRevision(source)
        try validateAgentRevision(target)
        let environment = ["GIT_NO_LAZY_FETCH": "1"]
        let base = try git(directory, ["merge-base", target, source], environment: environment).trimmingCharacters(in: .newlines)
        try validateAgentRevision(base)
        let names = try git(directory, ["diff", "--name-only", "-z", "--no-renames", "--no-ext-diff", "--no-textconv", base, source, "--"],
                            environment: environment, outputLimit: 1_000_000).split(separator: "\0").map(String.init)
        let eligible = names.filter { !AgentReviewContext.sensitivePath($0) }
        let files = eligible.prefix(100).map { path in
            let patch = try? git(directory, ["diff", "--no-renames", "--no-ext-diff", "--no-textconv", "--src-prefix=a/", "--dst-prefix=b/", base, source, "--", path],
                                 literalPaths: true, environment: environment, outputLimit: 60_000)
            return AgentReviewFile(path: path, content: patch ?? "", format: .unifiedDiff)
        }
        return try AgentReviewContext(revision: source, files: files, additionalOmitted: names.count - files.count)
    }

    public func agentRepositoryContext(_ directory: URL, revision: String) throws -> AgentReviewContext {
        try validateAgentRevision(revision)
        let environment = ["GIT_NO_LAZY_FETCH": "1"]
        let names = try git(directory, ["ls-tree", "-r", "-z", "--name-only", revision], environment: environment, outputLimit: 1_000_000)
            .split(separator: "\0").map(String.init)
        let eligible = names.filter { !AgentReviewContext.sensitivePath($0) }
        let files = eligible.prefix(100).map { path in
            let data = try? runner.runData(directory, ["show", "\(revision):\(path)"], environment: environment, outputLimit: 60_000)
            let content = data.flatMap { String(data: $0, encoding: .utf8) }
            return AgentReviewFile(path: path, content: content?.contains("\0") == false ? content ?? "" : "")
        }
        return try AgentReviewContext(revision: revision, files: files, additionalOmitted: names.count - files.count)
    }

    private func validateAgentRevision(_ id: String) throws {
        guard (id.count == 40 || id.count == 64), id.utf8.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) }) else {
            throw GitFailure(message: "Select an available immutable commit for AI review.")
        }
    }
}
