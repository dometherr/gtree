import Foundation

public actor GitService {
    public init() {}
    let fm = FileManager.default
    let dateParser = ISO8601DateFormatter()
    let filePreviewLimit = 2_000_000
    private let diffPreviewLimit = 8_000_000

    let runner = GitCommandRunner()

    func git(_ directory: URL, _ arguments: [String], accepted: Set<Int32> = [0], literalPaths: Bool = false, environment: [String: String] = [:], includeDiagnostics: Bool = false, outputLimit: Int? = nil) throws -> String {
        try runner.run(directory, arguments, accepted: accepted, literalPaths: literalPaths, environment: environment, includeDiagnostics: includeDiagnostics, outputLimit: outputLimit)
    }

    public func repository(_ url: URL) throws -> URL {
        let output = try runner.runData(url, ["rev-parse", "--show-toplevel"])
        guard output.last == 10, let root = String(data: output.dropLast(), encoding: .utf8), !root.isEmpty else {
            throw GitFailure(message: "Could not determine the repository directory.")
        }
        return URL(fileURLWithPath: root, isDirectory: true).standardizedFileURL
    }

    func worktreeGitDirectory(_ directory: URL) throws -> URL {
        let output = try runner.runData(directory, ["rev-parse", "--absolute-git-dir"], outputLimit: 16_000)
        guard output.last == 10, let path = String(data: output.dropLast(), encoding: .utf8),
              path.hasPrefix("/") else {
            throw GitFailure(message: "Could not determine the worktree’s Git directory.")
        }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    static func parseStatus(_ output: String) -> [Change] {
        let fields = output.split(separator: "\0", omittingEmptySubsequences: true).map(String.init)
        var changes: [Change] = [], position = 0
        while position < fields.count {
            let row = fields[position]
            position += 1
            // Porcelain status uses a fixed three-byte ASCII header. Characters
            // at the start of a path may combine with the preceding space.
            let bytes = row.utf8
            guard bytes.count >= 4, bytes[bytes.index(bytes.startIndex, offsetBy: 2)] == 32 else { continue }
            let index = String(decoding: bytes.prefix(1), as: UTF8.self)
            let worktree = String(decoding: bytes.dropFirst().prefix(1), as: UTF8.self)
            let path = String(decoding: bytes.dropFirst(3), as: UTF8.self)
            var original: String?
            if (index + worktree).contains(where: { "RC".contains($0) }), position < fields.count {
                original = fields[position]
                position += 1
            }
            changes.append(Change(path: path, index: index, worktree: worktree, original: original))
        }
        return changes
    }

    func status(_ directory: URL, outputLimit: Int? = nil) throws -> [Change] {
        let data = try runner.runData(directory, ["--no-optional-locks", "status", "--porcelain=v1", "-z", "--untracked-files=all"],
                                      outputLimit: outputLimit)
        guard let output = String(data: data, encoding: .utf8) else {
            throw GitFailure(message: "This repository contains changed paths that cannot be represented as UTF-8.")
        }
        return Self.parseStatus(output)
    }

    public func headSummary(_ directory: URL) throws -> (id: String, subject: String) {
        let parts = try git(directory, ["show", "-s", "--format=%H%x1f%s", "HEAD"]).trimmingCharacters(in: .newlines).split(separator: "\u{1f}", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2 else { throw GitFailure(message: "Could not read HEAD.") }
        return (String(parts[0]), String(parts[1]))
    }    
    
    public func overview(_ directory: URL, historyLimit: Int = 180) throws -> Repository {
        let limit = min(max(1, historyLimit), 100_000)
        let branch = try git(directory, ["branch", "--show-current"]).trimmingCharacters(in: .newlines)
        let changes = try status(directory)
        let format = "--format=%H%x00%P%x00%an%x00%ae%x00%aI%x00%s%x00%D"
        var logArgs = ["log", "--all", "-z", "--topo-order", "-n", String(limit + 1), format]
        let headCommit = (try? git(directory, ["rev-parse", "--verify", "HEAD"]))?.trimmingCharacters(in: .newlines)
        if headCommit != nil { logArgs.insert("HEAD", at: 2) }
        let rawLog = try git(directory, logArgs)
        let fields = rawLog.components(separatedBy: "\0")
        guard (fields.count - 1).isMultiple(of: 7), fields.last == "" else {
            throw GitFailure(message: "Could not read the Git commit history.")
        }
        let commits = stride(from: 0, to: fields.count - 1, by: 7).map { index in
            Commit(id: fields[index], parents: fields[index + 1].split(separator: " ").map(String.init), author: fields[index + 2], email: fields[index + 3], date: dateParser.date(from: fields[index + 4]), subject: fields[index + 5], refs: fields[index + 6].isEmpty ? [] : fields[index + 6].components(separatedBy: ", "))
        }
        let rawRefs = try git(directory, ["for-each-ref", "--format=%(refname)%09%(objectname)%09%(upstream:short)%09%(upstream:track)%09%(*objectname)", "refs/heads", "refs/remotes", "refs/tags"])
        let refs = rawRefs.split(separator: "\n").compactMap { row -> Ref? in
            let values = row.components(separatedBy: "\t")
            guard values.count == 5 else { return nil }
            let full = values[0]
            let kind = full.hasPrefix("refs/heads/") ? "local" : full.hasPrefix("refs/remotes/") ? "remote" : "tag"
            let name = full.split(separator: "/", maxSplits: 2).last.map(String.init) ?? full
            return Ref(id: full, commit: values[4].isEmpty ? values[1] : values[4], name: name, kind: kind, upstream: values[2], tracking: values[3], objectID: values[1])
        }
        let stashes = try git(directory, ["stash", "list", "--format=%gd%x09%gs"]).split(separator: "\n").compactMap { row -> Stash? in
            let values = row.split(separator: "\t", maxSplits: 1).map(String.init)
            guard values.count == 2 else { return nil }
            return Stash(id: values[0], message: values[1])
        }
        let remotes = try git(directory, ["remote"]).split(separator: "\n").map(String.init)
        let worktrees = try git(directory, ["worktree", "list", "--porcelain"]).split(separator: "\n").filter { $0.hasPrefix("worktree ") }.map { URL(fileURLWithPath: String($0.dropFirst(9)), isDirectory: true) }
        let version = try git(directory, ["--version"]).trimmingCharacters(in: .newlines)
        let name = directory.lastPathComponent == "demo" && directory.path.contains("/.gtree/") ? "Canopy" : directory.lastPathComponent
        return Repository(path: directory, name: name, branch: branch.isEmpty ? "Detached HEAD" : branch, headCommit: headCommit, changes: changes, commits: Array(commits.prefix(limit)), hasMoreCommits: commits.count > limit, refs: refs, stashes: stashes, remotes: remotes, worktrees: worktrees, sync: syncStatus(branch: branch, refs: refs, remotes: remotes), version: version,
                          operation: try? operationState(directory))
    }

    private func syncStatus(branch: String, refs: [Ref], remotes: [String]) -> RepositorySync {
        guard let current = refs.first(where: { $0.kind == "local" && $0.name == branch }),
              !current.upstream.isEmpty else {
            return remotes.isEmpty ? .localOnly : .noUpstream
        }
        if current.tracking == "[gone]" { return .upstreamGone(current.upstream) }

        func count(_ term: String) -> Int {
            guard let range = current.tracking.range(of: term + " ") else { return 0 }
            return Int(current.tracking[range.upperBound...].prefix(while: \.isNumber)) ?? 0
        }
        return .tracking(upstream: current.upstream, ahead: count("ahead"), behind: count("behind"))
    }

    public func detail(_ directory: URL, _ id: String, outputLimit: Int? = nil, localOnly: Bool = false) throws -> CommitDetail {
        try validateCommit(id)
        let options = localOnly ? ["--no-replace-objects", "--no-lazy-fetch"] : []
        let message = try git(directory, options + ["show", "-s", "--format=%B", id], outputLimit: outputLimit)
            .trimmingCharacters(in: .newlines)
        let data = try runner.runData(directory, options + ["show", "--format=", "--name-status", "-z", "--diff-merges=first-parent", "--find-renames", "--no-ext-diff", "--no-textconv", id],
                                      outputLimit: outputLimit)
        let files = try Self.parseCommitFiles(data)
        let stats = try git(directory, options + ["show", "--format=", "--shortstat", "--no-ext-diff", "--no-textconv", "--diff-merges=first-parent", "--find-renames", id],
                            outputLimit: outputLimit).trimmingCharacters(in: .whitespacesAndNewlines)
        return CommitDetail(message: message, files: files, stats: stats)
    }

    private static func parseCommitFiles(_ data: Data) throws -> [CommitFile] {
        guard let output = String(data: data, encoding: .utf8) else {
            throw GitFailure(message: "The comparison contains paths that cannot be represented as UTF-8.")
        }
        let entries = output.split(separator: "\0").map(String.init)
        var files: [CommitFile] = [], position = 0
        while position < entries.count {
            guard position + 1 < entries.count else { throw GitFailure(message: "Git returned an incomplete changed-file list.") }
            let status = String(entries[position].prefix(1))
            position += 1
            var path = entries[position]
            position += 1
            var original: String?
            if ["R", "C"].contains(status) {
                guard position < entries.count else { throw GitFailure(message: "Git returned an incomplete renamed-file entry.") }
                original = path
                path = entries[position]
                position += 1
            }
            files.append(CommitFile(path: path, status: status, original: original))
        }
        return files
    }

    /// Resolve both existing branches once and compare their committed trees.
    /// All subsequent file previews use the captured object IDs.
    public func compareBranches(_ directory: URL, source: Ref, target: Ref) throws -> BranchComparison {
        guard source.id != target.id else { throw GitFailure(message: "Choose two different branches.") }
        let sourceCommit = try comparisonCommit(directory, ref: source)
        let targetCommit = try comparisonCommit(directory, ref: target)
        let commits = [targetCommit, sourceCommit]
        let counts = try git(directory, ["rev-list", "--left-right", "--count", "\(targetCommit)...\(sourceCommit)"])
            .split(whereSeparator: \.isWhitespace).compactMap { Int($0) }
        guard counts.count == 2 else { throw GitFailure(message: "Could not count branch divergence.") }
        let common = try git(directory, ["merge-base", targetCommit, sourceCommit], accepted: [0, 1])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let options = ["diff", "--no-ext-diff", "--no-textconv", "--find-renames"]
        let data = try runner.runData(directory, options + ["--name-status", "-z"] + commits + ["--"], outputLimit: diffPreviewLimit)
        let files = try Self.parseCommitFiles(data)
        let stats = try git(directory, options + ["--shortstat"] + commits + ["--"], outputLimit: diffPreviewLimit)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return BranchComparison(repository: directory.standardizedFileURL, source: source, target: target,
                                sourceCommit: sourceCommit, targetCommit: targetCommit,
                                sourceOnlyCommits: counts[1], targetOnlyCommits: counts[0], hasCommonAncestor: !common.isEmpty,
                                files: files, stats: stats)
    }

    public func comparisonFileDiff(_ directory: URL, comparison: BranchComparison, file: CommitFile) throws -> String {
        guard directory.standardizedFileURL == comparison.repository, comparison.files.contains(file) else {
            throw GitFailure(message: "The file is not part of this comparison.")
        }
        try validateCommit(comparison.targetCommit)
        try validateCommit(comparison.sourceCommit)
        return try git(directory, ["diff", "--no-ext-diff", "--no-textconv", "--find-renames", "--src-prefix=a/", "--dst-prefix=b/",
                                   comparison.targetCommit, comparison.sourceCommit, "--", file.path] + (file.original.map { [$0] } ?? []),
                       literalPaths: true, outputLimit: diffPreviewLimit)
    }

    private func comparisonCommit(_ directory: URL, ref: Ref) throws -> String {
        guard (ref.kind == "local" && ref.id.hasPrefix("refs/heads/")) ||
              (ref.kind == "remote" && ref.id.hasPrefix("refs/remotes/")) else {
            throw GitFailure(message: "Choose a local or remote-tracking branch.")
        }
        _ = try git(directory, ["check-ref-format", ref.id])
        let commit = try git(directory, ["rev-parse", "--verify", "--end-of-options", "\(ref.id)^{commit}"])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        try validateCommit(commit)
        return commit
    }

    public func fileContents(_ directory: URL, path: String, staged: Bool, commit: String? = nil) throws -> String {
        if let commit {
            try validateCommit(commit)
            return try textBlob(directory, object: "\(commit):\(path)")
        }
        if staged { return try textBlob(directory, object: ":\(path)") }
        let changes = try status(directory)
        guard changes.contains(where: { $0.path == path }) else { throw GitFailure(message: "File is no longer changed.") }
        let url = directory.appendingPathComponent(path)
        let values = try url.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey])
        if values.isSymbolicLink == true { return try fm.destinationOfSymbolicLink(atPath: url.path) }
        guard values.isRegularFile == true, (values.fileSize ?? 0) <= filePreviewLimit else {
            throw GitFailure(message: "This file cannot be displayed as a text preview.")
        }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var data = Data()
        while data.count <= filePreviewLimit,
              let chunk = try handle.read(upToCount: min(64_000, filePreviewLimit + 1 - data.count)), !chunk.isEmpty {
            data.append(chunk)
        }
        guard data.count <= filePreviewLimit else { throw GitFailure(message: "This file is too large to preview.") }
        guard !data.contains(0), let text = String(data: data, encoding: .utf8) else {
            throw GitFailure(message: "Binary file · no text preview.")
        }
        return text
    }

    public func commitFileDiff(_ directory: URL, _ id: String, _ path: String, original: String? = nil, localOnly: Bool = false) throws -> String {
        try validateCommit(id)
        let options = localOnly ? ["--no-replace-objects", "--no-lazy-fetch"] : []
        return try git(directory, options + ["show", "--format=", "--no-ext-diff", "--no-textconv", "--diff-merges=first-parent", "--find-renames", "--src-prefix=a/", "--dst-prefix=b/", id, "--", path] + (original.map { [$0] } ?? []), literalPaths: true, outputLimit: diffPreviewLimit)
    }

    public func fileDiff(_ directory: URL, _ change: Change, staged: Bool) throws -> String {
        let changes = try status(directory)
        guard let current = changes.first(where: { $0.path == change.path }) else { throw GitFailure(message: "The file is no longer changed.") }
        if current.index == "?" && !staged {
            return try git(directory, ["diff", "--no-index", "--no-ext-diff", "--no-textconv", "--src-prefix=a/", "--dst-prefix=b/", "--", "/dev/null", current.path], accepted: [0, 1], outputLimit: diffPreviewLimit)
        }
        return try git(directory, ["diff", "--no-ext-diff", "--no-textconv", "--src-prefix=a/", "--dst-prefix=b/"] + (staged ? ["--cached"] : []) + ["--", current.path] + (current.original.map { [$0] } ?? []), literalPaths: true, outputLimit: diffPreviewLimit)
    }

    func validateCommit(_ id: String) throws {
        guard (id.count == 40 || id.count == 64) && id.allSatisfy(\.isHexDigit) else { throw GitFailure(message: "Invalid commit.") }
    }
    private func validateBranch(_ directory: URL, _ name: String) throws {
        guard !name.isEmpty && !name.hasPrefix("-") else { throw GitFailure(message: "Invalid branch name.") }
        _ = try git(directory, ["check-ref-format", "--branch", name])
    }

    public func perform(_ directory: URL, _ action: GitAction) throws -> GitResult {
        var args: [String]
        var literalPaths = false
        switch action {
        case .stage(let paths), .unstage(let paths):
            guard !paths.isEmpty else { throw GitFailure(message: "Select at least one file.") }
            let changes = try status(directory)
            var selected = [String]()
            for path in paths {
                guard let file = changes.first(where: { $0.path == path }) else { throw GitFailure(message: "The file is no longer changed.") }
                for item in [file.path, file.original].compactMap({ $0 }) where !selected.contains(item) { selected.append(item) }
            }
            if case .unstage = action {
                let headExists = (try? git(directory, ["rev-parse", "--verify", "HEAD"])) != nil
                args = (headExists ? ["reset", "HEAD", "--"] : ["rm", "--cached", "-r", "--"]) + selected
            } else { args = ["add", "--"] + selected }
            literalPaths = true
        case .stageAll: args = ["add", "-A"]
        case .workingFile(let plan): return try performWorkingFile(directory, plan: plan)
        case .discardAll(let plan): return try discardAll(directory, plan: plan)
        case .commit(let message):
            guard !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw GitFailure(message: "Enter a commit message.") }
            if let operation = try operationState(directory) {
                let recovery = operation.canManage
                    ? "Use the \(operation.kind.rawValue.lowercased()) controls to continue."
                    : "Use Git in the terminal to continue."
                throw GitFailure(message: "A \(operation.kind.rawValue.lowercased()) is in progress. \(recovery)")
            }
            args = ["commit", "-m", message]
        case .amend(let plan, let includeStaged, let message):
            return try amendCommit(directory, plan: plan, includeStaged: includeStaged, message: message)
        case .operation(let state, let action, let message):
            return try finishOperation(directory, state: state, action: action, message: message)
        case .interactiveRebase(let plan, let todo):
            return try startInteractiveRebase(directory, plan: plan, todo: todo)
        case .branch(let name, let commit):
            try validateBranch(directory, name)
            if let commit { try validateCommit(commit) }
            args = ["switch", "-c", name] + (commit.map { [$0] } ?? [])
        case .switchBranch(let name): try validateBranch(directory, name); args = ["switch", "--", name]
        case .merge(let name): try validateBranch(directory, name); args = ["merge", "--no-edit", "--", name]
        case .deleteBranch(let plan): return try deleteBranch(directory, plan: plan)
        case .fetch: args = ["fetch", "--all"]
        case .fetchRemote(let remote):
            let remotes = try git(directory, ["remote"]).split(separator: "\n").map(String.init)
            guard !remote.hasPrefix("-"), remotes.contains(remote) else { throw GitFailure(message: "The selected remote no longer exists.") }
            do { _ = try git(directory, ["fetch", "--", remote]) }
            catch { throw GitFailure(message: "The remote fetch could not be confirmed. Check your Git connection and retry.") }
            return GitResult(command: "Fetch remote \(remote)", output: "Remote references fetched.")
        case .pull: args = ["pull", "--ff-only"]
        case .push: args = ["push"]
        case .stash(let message): args = ["stash", "push", "-u", "-m", message]
        case .stashApply(let id):
            guard id.range(of: #"^stash@\{\d+\}$"#, options: .regularExpression) != nil else { throw GitFailure(message: "Invalid stash.") }
            args = ["stash", "apply", id]
        case .tag(let name, let id): try validateCommit(id); args = ["tag", "--", name, id]
        case .deleteTag(let reference): return try deleteLocalTag(directory, reference: reference)
        case .revert(let id): try validateCommit(id); args = ["revert", "--no-edit", id]
        case .cherryPick(let id): try validateCommit(id); args = ["cherry-pick", id]
        }
        let output = try git(directory, args, literalPaths: literalPaths, includeDiagnostics: true)
        return GitResult(command: "git " + args.map { $0.contains(where: \.isWhitespace) ? String(reflecting: $0) : $0 }.joined(separator: " "), output: output.trimmingCharacters(in: .whitespacesAndNewlines))
    }

}
