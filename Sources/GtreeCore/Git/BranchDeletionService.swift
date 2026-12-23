import Foundation

public struct BranchDeletionPlan: Equatable, Sendable {
    public enum Status: Equatable, Sendable {
        case merged(into: String)
        case matchingSnapshot(String)
        case unmerged
    }

    public let reference: Ref
    public let branch: String
    public let remote: String?
    public let status: Status

    public var description: String {
        switch status {
        case .merged(let target): "The branch is included in \(target)."
        case .matchingSnapshot(let target): "The branch has the same file snapshot as \(target), as can occur after a squash merge. Its individual branch history will no longer have this reference."
        case .unmerged: "The branch contains commits or changes that could not be verified as incorporated. Deleting this reference may make those commits difficult to recover."
        }
    }
}

extension GitService {
    public func prepareBranchDeletion(_ directory: URL, reference: Ref) throws -> BranchDeletionPlan {
        let remotes = try git(directory, ["remote"]).split(separator: "\n").map(String.init)
        var protected = Set(["main", "master", "HEAD"])
        var targets = ["HEAD"]
        if let configured = try? git(directory, ["config", "--get", "init.defaultBranch"]).trimmingCharacters(in: .newlines),
           !configured.isEmpty {
            protected.insert(configured)
            targets.append("refs/heads/\(configured)")
        }
        for remote in remotes {
            guard let defaultRef = try? git(directory, ["symbolic-ref", "--quiet", "refs/remotes/\(remote)/HEAD"])
                .trimmingCharacters(in: .newlines),
                defaultRef.hasPrefix("refs/remotes/\(remote)/") else { continue }
            let defaultName = String(defaultRef.dropFirst("refs/remotes/\(remote)/".count))
            protected.insert(defaultName)
            targets.append(defaultRef)
            targets.append("refs/heads/\(defaultName)")
        }
        targets += ["refs/heads/main", "refs/heads/master"]

        let branch: String
        let remote: String?
        if reference.kind == "local", reference.id.hasPrefix("refs/heads/") {
            branch = String(reference.id.dropFirst("refs/heads/".count))
            remote = nil
            let worktrees = try git(directory, ["worktree", "list", "--porcelain", "-z"])
            guard !worktrees.components(separatedBy: "\0").contains("branch \(reference.id)") else {
                throw GitFailure(message: "This branch is checked out in a worktree. Switch that worktree first.")
            }
        } else if reference.kind == "remote",
                  let selectedRemote = remotes.sorted(by: { $0.count > $1.count })
                    .first(where: { reference.id.hasPrefix("refs/remotes/\($0)/") }),
                  !selectedRemote.hasPrefix("-") {
            remote = selectedRemote
            branch = String(reference.id.dropFirst("refs/remotes/\(selectedRemote)/".count))
        } else {
            throw GitFailure(message: "Select a local or remote branch to delete.")
        }
        guard !branch.isEmpty, !branch.hasPrefix("-"), !protected.contains(branch) else {
            throw GitFailure(message: "The default or protected branch cannot be deleted.")
        }
        let fullBranch = "refs/heads/\(branch)"
        _ = try git(directory, ["check-ref-format", fullBranch])
        guard (try? git(directory, ["show-ref", "--verify", "--hash", reference.id]).trimmingCharacters(in: .newlines)) == reference.commit else {
            throw GitFailure(message: "The branch changed or no longer exists. Refresh and review it again.")
        }

        if let remote {
            let advertised: String
            do {
                advertised = try git(directory, ["ls-remote", "--symref", "--", remote, "HEAD", fullBranch], outputLimit: 32_000)
            } catch {
                // Git transport diagnostics can include a credential-bearing remote URL.
                throw GitFailure(message: "Could not verify the remote branch. Check your Git connection and retry.")
            }
            let rows = advertised.split(separator: "\n").map { $0.split(separator: "\t", maxSplits: 1).map(String.init) }
            guard let defaultLine = rows.first(where: { $0.count == 2 && $0[1] == "HEAD" && $0[0].hasPrefix("ref: refs/heads/") }) else {
                throw GitFailure(message: "The remote default branch could not be determined safely.")
            }
            guard defaultLine[0] != "ref: \(fullBranch)" else {
                throw GitFailure(message: "The remote default branch cannot be deleted.")
            }
            guard rows.contains([reference.commit, fullBranch]) else {
                throw GitFailure(message: "The remote branch changed or no longer exists. Fetch and review it again.")
            }
        }

        let branchTree = try git(directory, ["rev-parse", "--verify", "\(reference.commit)^{tree}"]).trimmingCharacters(in: .newlines)
        var status: BranchDeletionPlan.Status = .unmerged
        for target in targets where target != reference.id {
            guard let targetCommit = try? git(directory, ["rev-parse", "--verify", "\(target)^{commit}"]).trimmingCharacters(in: .newlines) else { continue }
            let display = target == "HEAD" ? "the checked-out branch" : target.replacingOccurrences(of: "refs/heads/", with: "").replacingOccurrences(of: "refs/remotes/", with: "")
            if try git(directory, ["rev-list", "--count", reference.commit, "--not", targetCommit]).trimmingCharacters(in: .newlines) == "0" {
                status = .merged(into: display)
                break
            }
            let targetTree = try git(directory, ["rev-parse", "--verify", "\(targetCommit)^{tree}"]).trimmingCharacters(in: .newlines)
            if targetTree == branchTree { status = .matchingSnapshot(display) }
        }
        return BranchDeletionPlan(reference: reference, branch: branch, remote: remote, status: status)
    }

    func deleteBranch(_ directory: URL, plan: BranchDeletionPlan) throws -> GitResult {
        let current = try prepareBranchDeletion(directory, reference: plan.reference)
        guard current == plan else { throw GitFailure(message: "The deletion plan changed. Review it again.") }
        let args: [String]
        if let remote = plan.remote {
            let full = "refs/heads/\(plan.branch)"
            args = ["push", "--force-with-lease=\(full):\(plan.reference.commit)", "--", remote, ":\(full)"]
            do {
                _ = try git(directory, args, outputLimit: 32_000)
            } catch {
                throw GitFailure(message: "Remote deletion failed or could not be confirmed. Fetch to verify the branch before retrying.")
            }
            return GitResult(command: "Delete remote branch \(remote)/\(plan.branch)", output: "Remote branch deleted.")
        } else {
            // The plan verifies the tip, target snapshot and all checked-out worktrees.
            // A normal Git deletion still checks worktree ownership and cleans branch configuration.
            if case .merged = plan.status {
                let safe = ["branch", "-d", "--", plan.branch]
                do {
                    let output = try git(directory, safe, includeDiagnostics: true)
                    return GitResult(command: "git " + safe.joined(separator: " "), output: output.trimmingCharacters(in: .whitespacesAndNewlines))
                } catch {
                    // Git's default comparison uses the upstream or checked-out branch;
                    // our separately verified target may be a different default branch.
                    guard error.localizedDescription.contains("not fully merged"),
                          try prepareBranchDeletion(directory, reference: plan.reference) == plan else { throw error }
                }
            }
            args = ["branch", "-D", "--", plan.branch]
        }
        let output = try git(directory, args, includeDiagnostics: true)
        return GitResult(command: "git " + args.joined(separator: " "), output: output.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}
