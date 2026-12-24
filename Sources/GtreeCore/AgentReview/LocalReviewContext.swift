import CryptoKit
import Foundation

extension GitService {
    public func localReviewContext(_ directory: URL) throws -> AgentReviewContext {
        let root = try repository(directory)
        let changes = try status(root, outputLimit: 8_000_000)
        let head = try git(root, ["rev-parse", "--verify", "HEAD"], accepted: [0, 128]).trimmingCharacters(in: .newlines)
        let branch = try git(root, ["symbolic-ref", "--quiet", "HEAD"], accepted: [0, 1]).trimmingCharacters(in: .newlines)
        let scratch = fm.temporaryDirectory.appendingPathComponent("gtree-local-review-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: scratch, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: scratch) }

        var admitted: [AgentReviewFile] = []
        var bytes = 0
        var attempts = 0
        var omitted = 0
        for change in changes {
            try Task.checkCancellation()
            let layers: [ReviewLayer]
            if change.index == "?" {
                layers = [.untracked]
            } else {
                layers = (change.isStaged ? [.staged] : []) + (change.isUnstaged ? [.unstaged] : [])
            }
            for layer in layers {
                guard attempts < 55, admitted.count < 40, bytes < AgentReviewContext.totalByteLimit,
                      change.supportsLineActions, !AgentReviewContext.sensitivePath(change.path),
                      !AgentReviewContext.containsCredential(change.path) else {
                    omitted += 1
                    continue
                }
                attempts += 1
                guard let file = try? localReviewFile(root, change: change, layer: layer, scratch: scratch),
                      file.textBytes <= AgentReviewContext.fileByteLimit,
                      bytes + file.textBytes <= AgentReviewContext.totalByteLimit,
                      !AgentReviewContext.containsCredential(file.content) else {
                    omitted += 1
                    continue
                }
                admitted.append(file)
                bytes += file.textBytes
            }
        }
        let verifiedHead = try git(root, ["rev-parse", "--verify", "HEAD"], accepted: [0, 128]).trimmingCharacters(in: .newlines)
        let verifiedBranch = try git(root, ["symbolic-ref", "--quiet", "HEAD"], accepted: [0, 1]).trimmingCharacters(in: .newlines)
        guard head == verifiedHead, branch == verifiedBranch, changes == (try status(root, outputLimit: 8_000_000)) else {
            throw AgentReviewFailure.staleLocalSnapshot
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        var fingerprint = Data((branch + "\0").utf8)
        fingerprint.append(try encoder.encode(admitted))
        let digest = SHA256.hash(data: fingerprint)
            .map { String(format: "%02x", $0) }.joined()
        let revision = "local-\(head.isEmpty ? "unborn" : String(head.prefix(12)))-\(digest)"
        return try AgentReviewContext(revision: revision, files: admitted, additionalOmitted: omitted)
    }

    private enum ReviewLayer: String { case staged = "Staged", unstaged = "Unstaged", untracked = "Untracked" }

    private func localReviewFile(_ root: URL, change: Change, layer: ReviewLayer, scratch: URL) throws -> AgentReviewFile {
        let limit = AgentReviewContext.fileByteLimit
        let path = "\(layer.rawValue)/\(change.path)"
        let patch: String
        switch layer {
        case .untracked:
            guard let text = try boundedWorkingText(root, path: change.path, limit: limit), !text.isEmpty else {
                throw AgentReviewFailure.noReviewableContent
            }
            return AgentReviewFile(path: path, content: text)
        case .staged:
            patch = try git(root, ["--no-replace-objects", "--no-lazy-fetch", "diff", "--cached", "--no-ext-diff",
                                   "--no-textconv", "--no-renames", "--no-color", "--ignore-submodules=all",
                                   "--", change.path], literalPaths: true, outputLimit: limit)
            let headers = patch.split(separator: "\n").prefix { !$0.hasPrefix("@@") }
            guard !headers.contains(where: { $0.hasSuffix(" 120000") || $0.hasSuffix(" 160000") }) else {
                throw AgentReviewFailure.noReviewableContent
            }
        case .unstaged:
            let entry = try git(root, ["ls-files", "--stage", "-z", "--", change.path],
                                literalPaths: true, outputLimit: 16_000)
            guard entry.hasPrefix("100644 ") || entry.hasPrefix("100755 ") else {
                throw AgentReviewFailure.noReviewableContent
            }
            let before = try runner.runData(root, ["--no-replace-objects", "--no-lazy-fetch", "cat-file", "blob", ":\(change.path)"], outputLimit: limit)
            let working = try boundedWorkingText(root, path: change.path, limit: limit)
            try before.write(to: scratch.appendingPathComponent("before"), options: .atomic)
            if let working {
                try Data(working.utf8).write(to: scratch.appendingPathComponent("after"), options: .atomic)
            }
            patch = try git(scratch, ["diff", "--no-index", "--no-ext-diff", "--no-textconv", "--no-color", "--",
                                      "before", working == nil ? "/dev/null" : "after"], accepted: [0, 1],
                            outputLimit: limit)
        }
        let diff = UnifiedDiff(patch)
        guard diff.hasCompleteHunks, diff.lines.contains(where: \.isChange), !patch.contains("\0") else {
            throw AgentReviewFailure.noReviewableContent
        }
        return AgentReviewFile(path: path, content: patch, format: .unifiedDiff)
    }
}
