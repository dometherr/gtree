import Foundation

public enum RebaseAction: String, CaseIterable, Sendable {
    case pick, reword, edit, squash, fixup, drop

    public var combinesWithPrevious: Bool { self == .squash || self == .fixup }
}

public struct RebaseInstruction: Equatable, Identifiable, Sendable {
    public let id: String
    public let subject: String
    public let authorDate: Date?
    public var action: RebaseAction

    init(id: String, subject: String, authorDate: Date?, action: RebaseAction = .pick) {
        self.id = id
        self.subject = subject
        self.authorDate = authorDate
        self.action = action
    }
}

public struct InteractiveRebasePlan: Equatable, Sendable {
    public let repository: URL
    public let branch: String
    public let head: String
    public let base: String
    public let instructions: [RebaseInstruction]

    public func accepts(_ todo: [RebaseInstruction]) -> Bool {
        guard todo.count == instructions.count,
              Set(todo.map(\.id)) == Set(instructions.map(\.id)),
              let first = todo.first(where: { $0.action != .drop }) else { return false }
        return !first.action.combinesWithPrevious
    }
}

public enum InteractiveRebasePlanningError: LocalizedError, Equatable {
    case operationInProgress(GitOperationState.Kind)
    case unsupportedOperation
    case dirtyWorktree
    case detachedHead
    case unbornHead
    case checkoutChanged
    case invalidRange
    case nonLinearRange

    public var errorDescription: String? {
        switch self {
        case .operationInProgress(let kind):
            return "A \(kind.rawValue.lowercased()) is already in progress in this worktree."
        case .unsupportedOperation:
            return "Use Git in the terminal to finish the active operation before planning a rebase."
        case .dirtyWorktree:
            return "Commit or stash your changes before planning a rebase."
        case .detachedHead:
            return "Check out a local branch before planning a rebase."
        case .unbornHead:
            return "This branch has no commits yet. Rebase needs an earlier base and at least one newer commit."
        case .checkoutChanged:
            return "The checkout changed while preparing the rebase. Choose a base commit again."
        case .invalidRange:
            return "Choose an earlier commit on the checked-out branch with 1 to 200 newer commits."
        case .nonLinearRange:
            return "Choose a linear range on the checked-out branch without merge commits."
        }
    }
}

extension GitService {
    public func interactiveRebasePlan(_ directory: URL, base: String) throws -> InteractiveRebasePlan {
        try Task.checkCancellation()
        let root = try repository(directory)
        let gitDirectory = try worktreeGitDirectory(root)
        func checkOperation() throws {
            guard historyOperationInProgress(at: gitDirectory) else { return }
            if let operation = try operationState(root) {
                throw InteractiveRebasePlanningError.operationInProgress(operation.kind)
            }
            // Read the markers again in case the operation ended while reading its state.
            if historyOperationInProgress(at: gitDirectory) {
                throw InteractiveRebasePlanningError.unsupportedOperation
            }
        }

        try checkOperation()
        let result = Result { try readInteractiveRebaseRange(root, base: base) }
        try Task.checkCancellation()
        // An external rebase can start while Git is reading status or the range.
        try checkOperation()
        return try result.get()
    }

    private func readInteractiveRebaseRange(_ root: URL, base: String) throws -> InteractiveRebasePlan {
        guard (base.count == 40 || base.count == 64), base.utf8.allSatisfy({
            (48...57).contains($0) || (97...102).contains($0)
        }) else { throw InteractiveRebasePlanningError.invalidRange }
        let (branch, head) = try cleanRebaseCheckout(root)
        guard head != base else { throw InteractiveRebasePlanningError.invalidRange }
        let output: String
        do {
            output = try git(root, ["log", "--first-parent", "-n", "201", "-z", "--format=%H%x00%P%x00%aI%x00%s",
                                    "\(base)..\(head)", "--"], outputLimit: 1_000_000)
        } catch {
            // History can still display a commit that disappeared after an external ref update.
            let existing = try git(root, ["rev-parse", "--verify", "--quiet", "\(base)^{commit}"], accepted: [0, 1])
            if existing.isEmpty { throw InteractiveRebasePlanningError.invalidRange }
            throw error
        }
        let data = output.components(separatedBy: "\0")
        let fieldsPerCommit = 4
        guard data.count > 1, data.last == "", (data.count - 1).isMultiple(of: fieldsPerCommit),
              (data.count - 1) / fieldsPerCommit <= 200 else {
            throw InteractiveRebasePlanningError.invalidRange
        }
        let rows = stride(from: 0, to: data.count - 1, by: fieldsPerCommit)
        let lastRow = data.count - 1 - fieldsPerCommit
        guard data[lastRow + 1].split(separator: " ").contains(Substring(base)) else {
            throw InteractiveRebasePlanningError.invalidRange
        }
        guard rows.allSatisfy({ data[$0 + 1].split(separator: " ").count == 1 }) else {
            throw InteractiveRebasePlanningError.nonLinearRange
        }
        let instructions = rows.reversed().map { row in
            RebaseInstruction(id: data[row], subject: data[row + 3], authorDate: dateParser.date(from: data[row + 2]))
        }
        try Task.checkCancellation()
        let latest = try cleanRebaseCheckout(root)
        guard latest == (branch, head) else { throw InteractiveRebasePlanningError.checkoutChanged }
        return InteractiveRebasePlan(repository: root, branch: branch, head: head, base: base, instructions: instructions)
    }

    private func cleanRebaseCheckout(_ root: URL) throws -> (branch: String, head: String) {
        let output = try git(root, ["--no-optional-locks", "status", "--porcelain=v2", "--branch",
                                    "--no-ahead-behind", "-z", "--untracked-files=all"], outputLimit: 2_000_000)
        let records = output.split(separator: "\0")
        let headers = records.prefix(while: { $0.hasPrefix("# ") })
        let branchPrefix = "# branch.head "
        let headPrefix = "# branch.oid "
        guard let branchLine = headers.first(where: { $0.hasPrefix(branchPrefix) }),
              let headLine = headers.first(where: { $0.hasPrefix(headPrefix) }) else {
            throw GitFailure(message: "Could not read the current branch and tip. Refresh History and try again.")
        }
        var branch = String(branchLine.dropFirst(branchPrefix.count))
        if branch == "(detached)" {
            // Git also permits a literal local branch named (detached).
            branch = try git(root, ["symbolic-ref", "--quiet", "--short", "HEAD"], accepted: [0, 1])
                .trimmingCharacters(in: .newlines)
            guard !branch.isEmpty else { throw InteractiveRebasePlanningError.detachedHead }
        }
        let head = String(headLine.dropFirst(headPrefix.count))
        guard head != "(initial)" else { throw InteractiveRebasePlanningError.unbornHead }
        guard headers.endIndex == records.endIndex else {
            throw InteractiveRebasePlanningError.dirtyWorktree
        }
        return (branch, head)
    }

    func startInteractiveRebase(_ directory: URL, plan: InteractiveRebasePlan, todo: [RebaseInstruction]) throws -> GitResult {
        guard plan.accepts(todo), try interactiveRebasePlan(directory, base: plan.base) == plan else {
            throw GitFailure(message: "The commit list is invalid or outdated. Open a new rebase plan.")
        }
        let scratch = fm.temporaryDirectory.appendingPathComponent("gtree-rebase-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: scratch, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: scratch) }

        let expected = scratch.appendingPathComponent("expected")
        let replacement = scratch.appendingPathComponent("replacement")
        let editor = scratch.appendingPathComponent("sequence-editor")
        try (plan.instructions.map(\.id).joined(separator: "\n") + "\n").write(to: expected, atomically: true, encoding: .utf8)
        // The todo contains only admitted object IDs and enum cases. Commit
        // subjects and messages never become sequence-editor commands.
        try (todo.map { "\($0.action.rawValue) \($0.id)" }.joined(separator: "\n") + "\n")
            .write(to: replacement, atomically: true, encoding: .utf8)
        try Self.interactiveSequenceEditor.write(to: editor, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: editor.path)
        let args = ["-c", "core.abbrev=\(plan.head.count)", "-c", "rebase.abbreviateCommands=false",
                    "rebase", "--interactive", "--no-autosquash", "--no-rebase-merges", "--no-update-refs",
                    "--no-autostash", "--no-fork-point", "--reapply-cherry-picks", "--keep-empty", "--empty=keep", plan.base]
        do {
            let output = try git(directory, args, environment: [
                "GIT_SEQUENCE_EDITOR": "\"$GTREE_SEQUENCE_EDITOR\"", "GIT_EDITOR": "false",
                "GTREE_SEQUENCE_EDITOR": editor.path, "GTREE_EXPECTED": expected.path, "GTREE_TODO": replacement.path
            ], includeDiagnostics: true)
            return GitResult(command: "git rebase --interactive", output: output)
        } catch {
            guard let state = try? operationState(directory), state.kind == .rebase,
                  state.primaryMarker.trimmingCharacters(in: .newlines) == plan.head else { throw error }
            return GitResult(command: "git rebase --interactive", output: "Rebase paused. \(error.localizedDescription)")
        }
    }

    func resumeInteractiveRebase(_ directory: URL, state: GitOperationState, option: String, message: String?) throws -> GitResult {
        if let message {
            guard option == "--continue", state.messageEdit != nil,
                  !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  message.utf8.count <= 64_000, !message.contains("\0") else {
                throw GitFailure(message: "Enter a nonempty commit message to continue.")
            }
        }
        var environment = ["GIT_EDITOR": "false"]
        let scratch = fm.temporaryDirectory.appendingPathComponent("gtree-rebase-message-" + UUID().uuidString, isDirectory: true)
        defer { try? fm.removeItem(at: scratch) }
        if option == "--continue" {
            if case .reword = state.messageEdit, let message, let marker = state.amendMarker {
                guard marker.trimmingCharacters(in: .newlines) == state.head,
                      try git(directory, ["--no-optional-locks", "status", "--porcelain=v1", "-z", "--untracked-files=no"],
                              outputLimit: 2_000_000).isEmpty else {
                    throw GitFailure(message: "Refresh the rebase state and finish working edits before rewording this commit.")
                }
                _ = try git(directory, ["commit", "--amend", "--only", "--cleanup=verbatim", "-m", message])
            } else if message != nil || state.amendMarker == nil || state.isEditStop {
                // Git may open an editor for the stopped commit during continue.
                // Permit it once so the next reword or squash still pauses.
                try fm.createDirectory(at: scratch, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
                let flag = scratch.appendingPathComponent("ready")
                let editor = scratch.appendingPathComponent("message-editor")
                let content = scratch.appendingPathComponent("message")
                let expectedDone = scratch.appendingPathComponent("expected-done")
                let donePath = try git(directory, ["rev-parse", "--path-format=absolute", "--git-path", "rebase-merge/done"],
                                       outputLimit: 16_000)
                guard donePath.last == "\n", let done = state.completedTodo else {
                    throw GitFailure(message: "The rebase state changed. Refresh before continuing.")
                }
                try done.write(to: expectedDone, atomically: true, encoding: .utf8)
                try Data().write(to: flag, options: .withoutOverwriting)
                if let message { try message.write(to: content, atomically: true, encoding: .utf8) }
                try Self.rebaseMessageEditor.write(to: editor, atomically: true, encoding: .utf8)
                try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: editor.path)
                environment = ["GIT_EDITOR": "\"$GTREE_MESSAGE_EDITOR\"", "GTREE_MESSAGE_EDITOR": editor.path,
                               "GTREE_MESSAGE_READY": flag.path, "GTREE_MESSAGE_CONTENT": content.path,
                               "GTREE_REBASE_DONE": String(donePath.dropLast()), "GTREE_EXPECTED_DONE": expectedDone.path]
            }
        }
        let command = "git rebase \(option)"
        do {
            return GitResult(command: command, output: try git(directory, ["rebase", option],
                                                               environment: environment, includeDiagnostics: true))
        } catch {
            if option != "--abort", let next = try? operationState(directory), next != state,
               next.kind == .rebase, next.primaryMarker == state.primaryMarker {
                return GitResult(command: command, output: "Rebase paused. \(error.localizedDescription)")
            }
            throw error
        }
    }

    private static let rebaseMessageEditor = """
    #!/bin/sh
    set -eu
    [ -f "$GTREE_MESSAGE_READY" ]
    /usr/bin/cmp -s "$GTREE_EXPECTED_DONE" "$GTREE_REBASE_DONE"
    /bin/rm "$GTREE_MESSAGE_READY"
    if [ -f "$GTREE_MESSAGE_CONTENT" ]; then
        /bin/cat "$GTREE_MESSAGE_CONTENT" > "$1"
    fi
    """

    private static let interactiveSequenceEditor = """
    #!/bin/sh
    set -eu
    /usr/bin/awk '
        NR == FNR { expected[++total] = $1; next }
        /^[[:space:]]*($|#)/ { next }
        { if ($1 != "pick" || $2 != expected[++position]) failed = 1 }
        END { if (failed || position != total) exit 1 }
    ' "$GTREE_EXPECTED" "$1"
    /bin/cat "$GTREE_TODO" > "$1"
    """
}
