import Foundation

/// A snapshot of the checked-out branch's linear history, oldest descendant first.
public struct CommitSquashPlan: Equatable, Sendable {
    public let branch: String
    public let head: String
    public let anchor: String
    public let descendants: [String]
}

extension GitService {
    public func squashPlan(_ directory: URL, anchor: String) throws -> CommitSquashPlan {
        guard (anchor.count == 40 || anchor.count == 64), anchor.allSatisfy(\.isHexDigit) else {
            throw GitFailure(message: "Invalid commit.")
        }
        guard let branch = try? git(directory, ["symbolic-ref", "--short", "HEAD"]).trimmingCharacters(in: .newlines),
              !branch.isEmpty else {
            throw GitFailure(message: "Switch to the branch you want to edit first.")
        }
        guard try git(directory, ["--no-optional-locks", "status", "--porcelain=v1", "-z", "--untracked-files=all"]).isEmpty else {
            throw GitFailure(message: "Commit or stash your working changes before merging commits.")
        }
        guard try !historyOperationInProgress(directory) else {
            throw GitFailure(message: "Finish or abort the active Git operation first.")
        }

        let rows = try git(directory, ["rev-list", "--first-parent", "--parents", "HEAD"])
            .split(separator: "\n").map { $0.split(separator: " ").map(String.init) }
        guard let index = rows.firstIndex(where: { $0.first == anchor }), index > 0,
              let head = rows.first?.first else {
            throw GitFailure(message: "Choose an older commit on the checked-out branch.")
        }
        // Replaying a merge as a normal commit would flatten its history.
        guard rows.prefix(index + 1).allSatisfy({ $0.count <= 2 }) else {
            throw GitFailure(message: "The selected range crosses a merge commit. Choose a linear section after the most recent merge.")
        }
        let descendants = rows.prefix(index).reversed().compactMap(\.first)
        return CommitSquashPlan(branch: branch, head: head, anchor: anchor, descendants: descendants)
    }

    /// Combine the anchor with a contiguous prefix of its descendants, retaining
    /// the remaining commits and Git's normal author/commit-message semantics.
    public func squashCommits(_ directory: URL, plan: CommitSquashPlan, count: Int) throws -> GitResult {
        guard count > 0, count <= plan.descendants.count else {
            throw GitFailure(message: "Select at least one descendant commit.")
        }
        guard try squashPlan(directory, anchor: plan.anchor) == plan else {
            throw GitFailure(message: "The branch changed. Review the commit selection again.")
        }
        let commits = [plan.anchor] + plan.descendants
        let root = (try? git(directory, ["rev-parse", "--verify", "\(plan.anchor)^"])) == nil
        let scratch = fm.temporaryDirectory.appendingPathComponent("gtree-squash-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: scratch, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: scratch) }
        let editor = scratch.appendingPathComponent("sequence-editor")
        try sequenceEditor(commits: commits, count: count).write(to: editor, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: editor.path)

        let args = ["-c", "rebase.abbreviateCommands=false", "-c", "rebase.instructionFormat=%s",
                    "rebase", "--interactive", "--no-autosquash", "--no-rebase-merges",
                    "--no-update-refs", "--no-autostash", "--no-fork-point", "--reapply-cherry-picks",
                    "--keep-empty", "--empty=keep"] + (root ? ["--root"] : ["\(plan.anchor)^"])
        do {
            let output = try git(directory, args, environment: [
                "GIT_SEQUENCE_EDITOR": shellQuoted(editor.path),
                "GIT_EDITOR": "true"
            ], includeDiagnostics: true)
            return GitResult(command: "git rebase -i (merge \(count + 1) commits)", output: output)
        } catch {
            // Only abort a rebase started by this operation. The plan rejected any
            // pre-existing sequencer state before Git was invoked.
            if fm.fileExists(atPath: scratch.appendingPathComponent("edited").path),
               (try? rebaseInProgress(directory)) == true {
                do { _ = try git(directory, ["rebase", "--abort"]) }
                catch { throw GitFailure(message: "The merge failed and Git could not restore the original history. Resolve or abort the rebase before continuing.") }
            }
            throw error
        }
    }

    private func gitStateExists(_ directory: URL, name: String) throws -> Bool {
        let path = try git(directory, ["rev-parse", "--path-format=absolute", "--git-path", name])
            .trimmingCharacters(in: .newlines)
        return fm.fileExists(atPath: path)
    }

    private func rebaseInProgress(_ directory: URL) throws -> Bool {
        try gitStateExists(directory, name: "rebase-merge") || gitStateExists(directory, name: "rebase-apply")
    }

    func historyOperationInProgress(_ directory: URL) throws -> Bool {
        if try rebaseInProgress(directory) { return true }
        for state in ["MERGE_HEAD", "CHERRY_PICK_HEAD", "REVERT_HEAD", "sequencer", "BISECT_START"] {
            if try gitStateExists(directory, name: state) { return true }
        }
        return false
    }

    private func shellQuoted(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private func sequenceEditor(commits: [String], count: Int) -> String {
        // Validate the entire generated todo list before changing any commands.
        // The only interpolated values are validated object IDs and a count.
        let expected = commits.joined(separator: " ")
        return """
        #!/bin/sh
        set -eu
        todo="$1"
        temp="$todo.gtree"
        awk -v expected='\(expected)' -v squashCount='\(count)' '
            BEGIN { total = split(expected, ids, " "); position = 0; failed = 0 }
            /^#/ || /^[[:space:]]*$/ { print; next }
            $1 == "pick" {
                ++position
                if (position > total || index(ids[position], $2) != 1) { failed = 1; exit 2 }
                if (position > 1 && position <= squashCount + 1) sub(/^pick[[:space:]]+/, "squash ")
                print; next
            }
            { failed = 1; exit 2 }
            END { if (failed || position != total) exit 2 }
        ' "$todo" > "$temp"
        mv "$temp" "$todo"
        touch "$(dirname "$0")/edited"
        """
    }
}
