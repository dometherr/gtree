import Foundation

public struct CommitAmendPlan: Equatable, Sendable {
    public let repository: URL
    public let branch: String
    public let head: String
    public let message: String
    public let stagedDiff: String
    public let appearsPublished: Bool
    fileprivate let indexEntries: Data

    public var hasStagedChanges: Bool { !stagedDiff.isEmpty }
}

extension GitService {
    public func amendPlan(_ directory: URL) throws -> CommitAmendPlan {
        let root = try repository(directory)
        let (branch, head) = try amendTarget(root)
        let entries = try amendIndex(root)
        let stagedDiff = try git(root, ["diff", "--cached", "--no-ext-diff", "--no-textconv", "--no-relative",
                                        "--no-color", "--ignore-submodules=none", head, "--"], outputLimit: 8_000_000)
        let message = try git(root, ["show", "--no-notes", "--no-show-signature", "--pretty=format:%B",
                                     "--no-patch", head, "--"], outputLimit: 64_000)
        let published = try git(root, ["for-each-ref", "--count=1", "--contains", head,
                                       "--format=%(refname)", "refs/remotes"])
        let latest = try amendTarget(root)
        guard latest.branch == branch, latest.head == head, try amendIndex(root) == entries else {
            throw GitFailure(message: "The branch or staged changes changed. Open a new amend preview.")
        }
        return CommitAmendPlan(repository: root, branch: branch, head: head, message: message,
                               stagedDiff: stagedDiff, appearsPublished: !published.isEmpty, indexEntries: entries)
    }

    func amendCommit(_ directory: URL, plan: CommitAmendPlan, includeStaged: Bool, message: String?) throws -> GitResult {
        guard includeStaged || message != nil, !includeStaged || plan.hasStagedChanges else {
            throw GitFailure(message: "Select staged changes or edit the commit message.")
        }
        var arguments = ["commit", "--amend"]
        if !includeStaged { arguments.append("--only") }
        if let message {
            let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !message.contains("\0"), message.utf8.count <= 64_000,
                  trimmed != plan.message.trimmingCharacters(in: .whitespacesAndNewlines) else {
                throw GitFailure(message: "Enter a different, nonempty commit message.")
            }
            arguments += ["--cleanup=verbatim", "-m", message]
        } else {
            arguments += ["--no-edit", "--allow-empty-message"]
        }
        guard try amendPlan(directory) == plan else {
            throw GitFailure(message: "The branch or staged changes changed. Open a new amend preview.")
        }
        let output = try git(directory, arguments, includeDiagnostics: true)
        return GitResult(command: "git commit --amend", output: output.trimmingCharacters(in: .newlines))
    }

    private func amendTarget(_ directory: URL) throws -> (branch: String, head: String) {
        guard try !historyOperationInProgress(directory) else {
            throw GitFailure(message: "Finish or abort the active Git operation before amending.")
        }
        let branch = try git(directory, ["symbolic-ref", "--quiet", "HEAD"], accepted: [0, 1])
            .trimmingCharacters(in: .newlines)
        guard branch.hasPrefix("refs/heads/") else {
            throw GitFailure(message: "Check out a local branch before amending.")
        }
        guard let head = try? git(directory, ["rev-parse", "--verify", "HEAD^{commit}"]).trimmingCharacters(in: .newlines),
              !head.isEmpty else {
            throw GitFailure(message: "This branch has no commit to amend.")
        }
        return (String(branch.dropFirst("refs/heads/".count)), head)
    }

    private func amendIndex(_ directory: URL) throws -> Data {
        let unresolved = try runner.runData(directory, ["ls-files", "--unmerged", "-z"], outputLimit: 2_000_000)
        guard unresolved.isEmpty else {
            throw GitFailure(message: "Resolve the unmerged index before amending.")
        }
        return try runner.runData(directory, ["ls-files", "--stage", "-z"], outputLimit: 16_000_000)
    }
}
