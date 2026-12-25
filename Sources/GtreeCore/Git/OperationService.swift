import Darwin
import Foundation

public struct GitOperationState: Equatable, Sendable {
    public enum Kind: String, Sendable { case merge = "Merge", rebase = "Rebase" }
    public enum MessageEdit: Equatable, Sendable { case reword(String), squash(String) }
    public let kind: Kind
    public let head: String
    public let originalBranch: String
    public let incoming: String?
    public let step: Int?
    public let total: Int?
    public let canManage: Bool
    public internal(set) var paths: [String]
    public let messageEdit: MessageEdit?
    public let isEditStop: Bool
    let repository: URL
    let primaryMarker: String
    let todo: String?
    let completedTodo: String?
    let amendMarker: String?

    public func isSameOperation(as other: Self) -> Bool {
        var comparison = self
        comparison.paths = other.paths
        return comparison == other
    }
}

public enum GitOperationAction: String, Sendable {
    case proceed = "Continue", skip = "Skip", abort = "Abort"
}

public struct ConflictSnapshot: Equatable, Sendable {
    public let operation: GitOperationState
    public let path: String
    public let base: String?
    public let current: String?
    public let incoming: String?
    public let working: String?
    public let markerSize: Int
    let stages: Data
    let workingMode: mode_t?
}

public enum ConflictResolutionOutcome: Sendable {
    case resolved
    case savedButUnstaged(ConflictSnapshot, reason: String)
    case savedNeedsReview(reason: String)
}

extension GitService {
    public func operationState(_ directory: URL) throws -> GitOperationState? {
        let gitDirectory = try worktreeGitDirectory(directory)
        func state(_ name: String, limit: Int = 8_000) throws -> String? {
            try readGitStatePath(gitDirectory.appendingPathComponent(name).path, limit: limit)
        }
        let merge = try state("MERGE_HEAD")
        let rebase = try state("rebase-merge/head-name")
        let applyRebase = try state("rebase-apply/head-name")
        let headName = rebase ?? applyRebase
        guard merge != nil || headName != nil else { return nil }

        let kind: GitOperationState.Kind = headName == nil ? .merge : .rebase
        let head = try git(directory, ["rev-parse", "--verify", "HEAD"]).trimmingCharacters(in: .newlines)
        let branch = try headName ?? git(directory, ["symbolic-ref", "-q", "--short", "HEAD"], accepted: [0, 1])
        let originalBranch = branch.trimmingCharacters(in: .newlines).replacingOccurrences(of: "refs/heads/", with: "", options: .anchored)
        let pathList = try runner.runData(directory, ["ls-files", "--unmerged", "-z"],
                                          outputLimit: 2_000_000)
        guard let records = String(data: pathList, encoding: .utf8) else {
            throw GitFailure(message: "An unresolved path cannot be represented as UTF-8.")
        }
        var paths: [String] = []
        for record in records.split(separator: "\0") {
            guard let tab = record.firstIndex(of: "\t") else { throw conflictIOFailure }
            let path = String(record[record.index(after: tab)...])
            if paths.last != path { paths.append(path) }
        }
        let incoming = try merge ?? state("REBASE_HEAD") ?? (rebase == nil ? nil : state("rebase-merge/stopped-sha"))
        let step = try rebase == nil ? nil : state("rebase-merge/msgnum").flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        let total = try rebase == nil ? nil : state("rebase-merge/end").flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        let marker = try merge ?? state(rebase != nil ? "rebase-merge/orig-head" : "rebase-apply/orig-head")
        let todo = try rebase == nil ? nil : state("rebase-merge/git-rebase-todo", limit: 256_000)
        let done = try rebase == nil ? nil : state("rebase-merge/done", limit: 256_000)
        let lastAction = done?.split(separator: "\n").last?.split(whereSeparator: \.isWhitespace).first.map(String.init)
        let amend = try rebase == nil ? nil : state("rebase-merge/amend")
        let messageEdit: GitOperationState.MessageEdit?
        if ["reword", "r"].contains(lastAction ?? "") {
            let original = try state("rebase-merge/message", limit: 64_000)
            messageEdit = .reword(try original ?? git(directory, ["show", "--no-notes", "--no-show-signature", "--pretty=format:%B",
                                                                 "--no-patch", head, "--"], outputLimit: 64_000))
        } else if ["squash", "s", "fixup", "f"].contains(lastAction ?? ""),
                  let combined = try state("rebase-merge/message-squash", limit: 64_000) {
            messageEdit = .squash(combined)
        } else {
            messageEdit = nil
        }
        let supportedTodo = todo?.split(separator: "\n").allSatisfy { row in
            guard let command = row.split(whereSeparator: \.isWhitespace).first, !command.hasPrefix("#") else { return true }
            return ["pick", "p", "reword", "r", "edit", "e", "squash", "s", "fixup", "f", "drop", "d", "noop"].contains(command)
        } ?? false
        return GitOperationState(kind: kind, head: head, originalBranch: originalBranch,
                                 incoming: incoming?.trimmingCharacters(in: .newlines),
                                 step: step, total: total, canManage: kind == .merge || supportedTodo,
                                 paths: paths, messageEdit: messageEdit,
                                 isEditStop: amend != nil && ["edit", "e"].contains(lastAction ?? ""),
                                 repository: directory.standardizedFileURL,
                                 primaryMarker: marker ?? "", todo: todo, completedTodo: done, amendMarker: amend)
    }

    func finishOperation(_ directory: URL, state: GitOperationState, action: GitOperationAction, message: String?) throws -> GitResult {
        guard state.canManage, try operationState(directory) == state else {
            throw GitFailure(message: "The Git operation changed. Refresh and review the current state.")
        }
        let command = state.kind == .merge ? "merge" : "rebase"
        let option: String
        switch action {
        case .proceed:
            guard state.paths.isEmpty else { throw GitFailure(message: "Resolve and stage every conflict before continuing.") }
            guard state.messageEdit == nil || message != nil else { throw GitFailure(message: "Review the commit message before continuing.") }
            option = "--continue"
        case .skip:
            guard state.kind == .rebase else { throw GitFailure(message: "Only a rebase can skip a commit.") }
            option = "--skip"
        case .abort:
            option = "--abort"
        }
        if state.kind == .rebase {
            return try resumeInteractiveRebase(directory, state: state, option: option, message: message)
        }
        let output = try git(directory, [command, option], environment: ["GIT_EDITOR": "true"], includeDiagnostics: true)
        return GitResult(command: "git \(command) \(option)", output: output)
    }

    public func conflictSnapshot(_ directory: URL, path: String) throws -> ConflictSnapshot {
        guard let operation = try operationState(directory), operation.canManage, operation.paths.contains(path) else {
            throw GitFailure(message: "This path is no longer part of a supported Git operation.")
        }
        let index = try conflictIndex(directory, path: path)
        var texts: [Int: String] = [:]
        var modes: Set<Substring> = []
        for record in index.split(separator: 0) {
            guard let tab = record.firstIndex(of: 9) else { throw unsupportedConflict }
            let fields = String(decoding: record[..<tab], as: UTF8.self).split(separator: " ")
            let indexedPath = String(decoding: record[record.index(after: tab)...], as: UTF8.self)
            guard fields.count == 3, indexedPath.utf8.elementsEqual(path.utf8),
                  ["100644", "100755"].contains(fields[0]),
                  let stage = Int(fields[2]), (1...3).contains(stage),
                  (fields[1].count == 40 || fields[1].count == 64),
                  fields[1].utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { throw unsupportedConflict }
            let data = try runner.runData(directory, ["--no-replace-objects", "--no-lazy-fetch", "cat-file", "blob", String(fields[1])],
                                          outputLimit: filePreviewLimit)
            modes.insert(fields[0])
            texts[stage] = try conflictText(data)
        }
        guard modes.count == 1,
              (texts[2] != nil && texts[3] != nil) ||
              (texts[1] != nil && (texts[2] != nil || texts[3] != nil)) else { throw unsupportedConflict }
        let working = try withConflictParent(directory, path: path) { parent, name in
            try readConflictFile(parent, name: name)
        }
        guard let latest = try operationState(directory), latest.isSameOperation(as: operation),
              try conflictIndex(directory, path: path) == index else {
            throw GitFailure(message: "The conflict changed. Reopen the resolver.")
        }
        return ConflictSnapshot(operation: latest, path: path, base: texts[1], current: texts[2],
                                incoming: texts[3], working: working?.text,
                                markerSize: try conflictMarkerSize(directory, path: path),
                                stages: index, workingMode: working?.mode)
    }

    public func resolveConflict(_ directory: URL, snapshot: ConflictSnapshot, text: String?) throws -> ConflictResolutionOutcome {
        if let text {
            guard text.utf8.count <= filePreviewLimit, !text.contains("\0") else { throw unsupportedConflict }
            let markerSize = try conflictMarkerSize(directory, path: snapshot.path)
            let minimum = min(7, markerSize)
            let hasMarkers = text.split(whereSeparator: \.isNewline).contains { line in
                guard let marker = line.first, "<|>".contains(marker) else { return false }
                let run = line.prefix { $0 == marker }
                return run.count >= minimum && (run.endIndex == line.endIndex || line[run.endIndex].isWhitespace)
            }
            guard !hasMarkers else {
                throw GitFailure(message: "Remove the conflict markers from the result before resolving.")
            }
        } else if snapshot.base == nil || (snapshot.current != nil && snapshot.incoming != nil) {
            throw GitFailure(message: "This conflict does not have a version that removes the file.")
        }
        let gitDirectory = try worktreeGitDirectory(directory)
        guard !fm.fileExists(atPath: gitDirectory.appendingPathComponent("index.lock").path) else {
            throw GitFailure(message: "Git is using the index. Wait for the other Git operation, then try again.")
        }
        try saveConflict(directory, snapshot: snapshot, text: text)
        let saved = ConflictSnapshot(operation: snapshot.operation, path: snapshot.path, base: snapshot.base,
                                     current: snapshot.current, incoming: snapshot.incoming, working: text,
                                     markerSize: snapshot.markerSize,
                                     stages: snapshot.stages,
                                     workingMode: text == nil ? nil : snapshot.workingMode ?? conflictMode(snapshot.stages))
        do {
            try stageConflict(directory, snapshot: saved)
            guard try conflictIndex(directory, path: saved.path).isEmpty else {
                throw GitFailure(message: "The file is still unresolved in the index.")
            }
            return .resolved
        } catch {
            let reason = error.localizedDescription
            if let latest = try? conflictSnapshot(directory, path: snapshot.path),
               latest.operation.isSameOperation(as: saved.operation), latest.stages == saved.stages,
               sameWorkingFile(latest.working, mode: latest.workingMode, as: saved) {
                return .savedButUnstaged(latest, reason: reason)
            }
            return .savedNeedsReview(reason: reason)
        }
    }

    func saveConflict(_ directory: URL, snapshot: ConflictSnapshot, text: String?) throws {
        if let text {
            guard text.utf8.count <= filePreviewLimit, !text.contains("\0") else { throw unsupportedConflict }
        }
        try validateConflict(directory, snapshot: snapshot)
        try withConflictParent(directory, path: snapshot.path) { parent, name in
            let existing = try readConflictFile(parent, name: name)
            guard sameWorkingFile(existing?.text, mode: existing?.mode, as: snapshot) else {
                throw GitFailure(message: "The working file changed. Reopen the resolver.")
            }
            if sameWorkingFile(text, mode: existing?.mode, as: snapshot) { return }
            if let text {
                let temporary = ".gtree-resolve-" + UUID().uuidString
                let mode = existing?.mode ?? conflictMode(snapshot.stages)
                let fd = openat(parent, temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
                guard fd >= 0 else { throw conflictIOFailure }
                defer { _ = unlinkat(parent, temporary, 0) }
                let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
                try handle.write(contentsOf: Data(text.utf8))
                guard fchmod(fd, mode) == 0 else { throw conflictIOFailure }
                try handle.close()
                let latest = try readConflictFile(parent, name: name)
                guard sameWorkingFile(latest?.text, mode: latest?.mode, as: snapshot) else {
                    throw GitFailure(message: "The working file changed. Reopen the resolver.")
                }
                guard renameat(parent, temporary, parent, name) == 0 else { throw conflictIOFailure }
            } else if existing != nil {
                guard unlinkat(parent, name, 0) == 0 else { throw conflictIOFailure }
            }
        }
    }

    func stageConflict(_ directory: URL, snapshot: ConflictSnapshot) throws {
        try validateConflict(directory, snapshot: snapshot)
        let current = try withConflictParent(directory, path: snapshot.path) { parent, name in
            try readConflictFile(parent, name: name)
        }
        guard sameWorkingFile(current?.text, mode: current?.mode, as: snapshot) else {
            throw GitFailure(message: "The working file changed. Reopen the resolver.")
        }
        _ = try git(directory, ["add", "--", snapshot.path], literalPaths: true)
    }

    private func validateConflict(_ directory: URL, snapshot: ConflictSnapshot) throws {
        guard let current = try operationState(directory), current.isSameOperation(as: snapshot.operation),
              try conflictIndex(directory, path: snapshot.path) == snapshot.stages else {
            throw GitFailure(message: "The conflict changed. Reopen the resolver.")
        }
    }

    private func sameWorkingFile(_ text: String?, mode: mode_t?, as snapshot: ConflictSnapshot) -> Bool {
        mode == snapshot.workingMode && text.map { Data($0.utf8) } == snapshot.working.map { Data($0.utf8) }
    }

    private func conflictIndex(_ directory: URL, path: String) throws -> Data {
        try runner.runData(directory, ["ls-files", "--unmerged", "-z", "--", path], literalPaths: true, outputLimit: 32_000)
    }

    private func conflictMarkerSize(_ directory: URL, path: String) throws -> Int {
        let output = try git(directory, ["check-attr", "-z", "conflict-marker-size", "--", path],
                             literalPaths: true, outputLimit: 16_000)
        let size = output.split(separator: "\0").last.flatMap { Int($0) } ?? 7
        return size > 0 ? size : 7
    }

    private func readGitStatePath(_ path: String, limit: Int = 8_000) throws -> String? {
        let file = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        if file < 0 && errno == ENOENT { return nil }
        guard file >= 0 else { throw conflictIOFailure }
        return try readConflictDescriptor(file, limit: limit).text
    }

    private func conflictMode(_ stages: Data) -> mode_t {
        stages.starts(with: "100755 ".utf8) ? 0o755 : 0o644
    }

    private func conflictText(_ data: Data) throws -> String {
        guard !data.contains(0), let text = String(data: data, encoding: .utf8) else { throw unsupportedConflict }
        return text
    }

    func boundedWorkingText(_ directory: URL, path: String, limit: Int) throws -> String? {
        try withConflictParent(directory, path: path) { parent, name in
            try readConflictFile(parent, name: name, limit: limit)?.text
        }
    }

    private func readConflictFile(_ parent: Int32, name: String, limit: Int? = nil) throws -> (text: String, mode: mode_t)? {
        let file = openat(parent, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        if file < 0 && errno == ENOENT { return nil }
        guard file >= 0 else { throw unsupportedConflict }
        return try readConflictDescriptor(file, limit: limit ?? filePreviewLimit)
    }

    private func readConflictDescriptor(_ file: Int32, limit: Int) throws -> (text: String, mode: mode_t) {
        let handle = FileHandle(fileDescriptor: file, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(file, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size <= limit else { throw unsupportedConflict }
        var data = Data()
        while data.count <= limit, let chunk = try handle.read(upToCount: min(64_000, limit + 1 - data.count)), !chunk.isEmpty {
            data.append(chunk)
        }
        guard data.count <= limit else { throw unsupportedConflict }
        return (try conflictText(data), info.st_mode & 0o777)
    }

    private var unsupportedConflict: GitFailure {
        GitFailure(message: "This conflict cannot be resolved as a text file in Gtree. Resolve it with Git, then refresh.")
    }

    private var conflictIOFailure: GitFailure {
        GitFailure(message: "The conflict or its Git state could not be accessed safely.")
    }

    private func withConflictParent<T>(_ directory: URL, path: String, use: (Int32, String) throws -> T) throws -> T {
        let components = path.components(separatedBy: "/")
        guard let name = components.last, components.allSatisfy({
            !$0.isEmpty && $0 != "." && $0 != ".." && $0.lowercased() != ".git" && !$0.contains("\0")
        }) else { throw unsupportedConflict }
        let flags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
        let root = directory.resolvingSymlinksInPath()
        var parent = open(root.path, flags)
        guard parent >= 0 else { throw conflictIOFailure }
        defer { _ = close(parent) }
        for component in components.dropLast() {
            let child = openat(parent, component, flags)
            guard child >= 0 else { throw unsupportedConflict }
            _ = close(parent)
            parent = child
        }
        return try use(parent, name)
    }
}
