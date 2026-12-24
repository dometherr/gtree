import Foundation

extension GitService {
    /// Compare immutable locally available source and target objects. No checkout,
    /// external diff driver, working-tree file or Git credential store is consulted.
    public func agentBranchContext(_ directory: URL, source: String, target: String) throws -> AgentReviewContext {
        try validateAgentRevision(source)
        try validateAgentRevision(target)
        let environment = ["GIT_NO_LAZY_FETCH": "1", "GIT_NO_REPLACE_OBJECTS": "1"]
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

    /// Supplement admitted hosted patches with locally available, verified
    /// regular file blobs from the exact reviewed head. Never fetch, check out,
    /// follow a symlink or read the working copy to prepare a review.
    public func agentHostedReviewContext(_ directory: URL, revision: String, files: [HostedReviewFile]) throws -> AgentReviewContext {
        try validateAgentRevision(revision)
        let primary = try AgentReviewContext.fromHosted(revision: revision, files: files)
        var remaining = AgentReviewContext.totalByteLimit - primary.files.reduce(0) { $0 + $1.textBytes }
        guard remaining > 0 else { return primary }
        let candidates = primary.files.filter { file in
            // A complete deletion already supplies its old content in the patch.
            UnifiedDiff(file.content).lines.contains { $0.newNumber != nil }
        }
        guard !candidates.isEmpty else { return primary }

        let environment = ["GIT_NO_LAZY_FETCH": "1", "GIT_NO_REPLACE_OBJECTS": "1"]
        guard let tree = try? git(directory, ["ls-tree", "-r", "-l", "-z", "--full-tree", revision, "--"] + candidates.map(\.path),
                                  literalPaths: true, environment: environment, outputLimit: 1_000_000) else {
            try Task.checkCancellation()
            return primary
        }
        var metadata: [String: (object: String, bytes: Int)] = [:]
        for record in tree.split(separator: "\0") {
            guard let tab = record.firstIndex(of: "\t") else { continue }
            let fields = record[..<tab].split(separator: " ")
            guard fields.count == 4, ["100644", "100755"].contains(fields[0]), fields[1] == "blob",
                  let bytes = Int(fields[3]), bytes > 0, bytes <= AgentReviewContext.fileByteLimit,
                  (try? validateAgentRevision(String(fields[2]))) != nil else { continue }
            metadata[String(record[record.index(after: tab)...])] = (String(fields[2]), bytes)
        }
        var sources: [String: String] = [:]
        for file in candidates {
            try Task.checkCancellation()
            guard let entry = metadata[file.path], entry.bytes <= remaining,
                  let bytes = try? runner.runData(directory, ["cat-file", "blob", entry.object], environment: environment, outputLimit: entry.bytes),
                  bytes.count == entry.bytes, let text = String(data: bytes, encoding: .utf8),
                  file.acceptsHeadSource(text) else { continue }
            sources[file.path] = text
            remaining -= entry.bytes
        }
        try Task.checkCancellation()
        let enriched = primary.files.map {
            AgentReviewFile(path: $0.path, content: $0.content, format: $0.format, headSource: sources[$0.path])
        }
        return try AgentReviewContext(revision: revision, files: enriched, additionalOmitted: primary.omittedFileCount)
    }

    public func agentRepositoryContext(_ directory: URL, revision: String) throws -> AgentReviewContext {
        try validateAgentRevision(revision)
        let environment = ["GIT_NO_LAZY_FETCH": "1", "GIT_NO_REPLACE_OBJECTS": "1"]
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
