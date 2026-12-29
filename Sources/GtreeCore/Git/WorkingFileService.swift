import Darwin
import Foundation

public enum WorkingFileAction: Equatable, Sendable {
    case discard, remove, stash
}

public struct WorkingFilePlan: Equatable, Sendable {
    let repository: URL
    let action: WorkingFileAction
    let change: Change
    let head: String?
    let index: Data
    let workingFile: WorkingFileIdentity?
}

public struct DiscardAllPlan: Equatable, Sendable {
    let repository: URL
    let branch: String
    let head: String?
    let changes: [Change]
    let files: [WorkingFilePlan]

    public var untrackedCount: Int { files.filter { $0.action == .remove }.count }
    public var trackedCount: Int { files.count - untrackedCount }
}

struct WorkingFileIdentity: Equatable, Sendable {
    struct Inode: Hashable, Sendable {
        let device: dev_t
        let number: ino_t
    }

    let inode: Inode
    let linkCount: Int
    let mode: mode_t
    let size: off_t
    let modifiedSeconds: Int
    let modifiedNanoseconds: Int
    let changedSeconds: Int
    let changedNanoseconds: Int

    init(_ info: stat) {
        inode = Inode(device: info.st_dev, number: info.st_ino)
        linkCount = Int(info.st_nlink)
        mode = info.st_mode
        size = info.st_size
        modifiedSeconds = info.st_mtimespec.tv_sec
        modifiedNanoseconds = info.st_mtimespec.tv_nsec
        changedSeconds = info.st_ctimespec.tv_sec
        changedNanoseconds = info.st_ctimespec.tv_nsec
    }

    func matchesRemoval(of expected: Self, knownUnlinks: Int) -> Bool {
        if self == expected { return true }
        // Unlinking a sibling updates ctime and link count on the shared inode.
        let removedLinks = expected.linkCount - linkCount
        return removedLinks > 0 && removedLinks <= knownUnlinks
            && inode == expected.inode && mode == expected.mode && size == expected.size
            && modifiedSeconds == expected.modifiedSeconds && modifiedNanoseconds == expected.modifiedNanoseconds
    }
}

extension GitService {
    public func prepareWorkingFile(_ directory: URL, change: Change, action: WorkingFileAction) throws -> WorkingFilePlan {
        let changes = try status(directory)
        guard changes.contains(change), !change.isUnmerged else { throw staleWorkingFile }
        let path = change.path
        let workingFile = try workingFileIdentity(directory, path: path)
        let index = try runner.runData(directory, ["ls-files", "--stage", "-z", "--", path],
                                       literalPaths: true, outputLimit: 32_000)
        let head = try? git(directory, ["rev-parse", "--verify", "HEAD"]).trimmingCharacters(in: .newlines)
        let regularIndexEntry = index.starts(with: "100".utf8) || index.starts(with: "120000 ".utf8)
        guard index.isEmpty || regularIndexEntry && index.filter({ $0 == 0 }).count == 1 else {
            throw unavailableWorkingFile
        }

        switch action {
        case .discard:
            guard change.isUnstaged, ["M", "T", "D"].contains(change.worktree), regularIndexEntry else {
                throw unavailableWorkingFile
            }
        case .remove:
            guard workingFile != nil else { throw unavailableWorkingFile }
        case .stash:
            guard head != nil else { throw GitFailure(message: "Make an initial commit before stashing changes.") }
            guard try operationState(directory) == nil, !changes.contains(where: \.isUnmerged) else {
                throw GitFailure(message: "Finish the current Git operation before stashing changes.")
            }
            guard change.original == nil else {
                throw GitFailure(message: "Use Stash All to include both paths of a rename or copy.")
            }
            guard !changes.contains(where: { $0.path != path && $0.isStaged }) else {
                throw GitFailure(message: "Git can include other staged files in this stash. Unstage them or use Stash All.")
            }
        }
        return WorkingFilePlan(repository: directory, action: action, change: change, head: head,
                               index: index, workingFile: workingFile)
    }

    func performWorkingFile(_ directory: URL, plan: WorkingFilePlan) throws -> GitResult {
        guard plan.repository == directory,
              try prepareWorkingFile(directory, change: plan.change, action: plan.action) == plan else {
            throw staleWorkingFile
        }
        let path = plan.change.path
        switch plan.action {
        case .discard:
            let output = try git(directory, ["restore", "--worktree", "--", path], literalPaths: true, includeDiagnostics: true)
            return GitResult(command: "Discard unstaged changes in \(path)", output: output)
        case .remove:
            try removeWorkingFile(directory, path: path, expected: plan.workingFile)
            return GitResult(command: "Remove working file \(path)", output: "Removed from the working tree.")
        case .stash:
            let output = try git(directory, ["stash", "push", "--include-untracked", "-m", "Stash \(path)", "--", path],
                                 literalPaths: true, includeDiagnostics: true)
            return GitResult(command: "Stash changes in \(path)", output: output)
        }
    }

    public func prepareDiscardAll(_ directory: URL, expected: [Change]) throws -> DiscardAllPlan {
        let changes = try status(directory)
        let unstaged = changes.filter(\.isUnstaged)
        guard !unstaged.isEmpty, unstaged == expected else { throw staleWorkingFile }
        guard !changes.contains(where: \.isUnmerged), try operationState(directory) == nil else {
            throw GitFailure(message: "Finish the current Git operation before discarding all changes.")
        }
        let branch = try git(directory, ["symbolic-ref", "-q", "HEAD"], accepted: [0, 1])
        let head = try? git(directory, ["rev-parse", "--verify", "HEAD"]).trimmingCharacters(in: .newlines)
        let index = try runner.runData(directory, ["ls-files", "--stage", "-z"])
        let selected = Set(unstaged.map(\.path))
        var indexEntries: [String: Data] = [:]
        for row in index.split(separator: 0) {
            guard let separator = row.firstIndex(of: 9),
                  let path = String(data: row[row.index(after: separator)...], encoding: .utf8),
                  selected.contains(path) else { continue }
            indexEntries[path] = row
        }
        let files: [WorkingFilePlan] = try unstaged.map { change in
            let path = change.path
            let entry = indexEntries[path] ?? Data()
            let identity = try workingFileIdentity(directory, path: path)
            let action: WorkingFileAction
            if change.index == "?", entry.isEmpty, identity != nil {
                action = .remove
            } else if ["M", "T", "D"].contains(change.worktree),
                      entry.starts(with: "100".utf8) || entry.starts(with: "120000 ".utf8) {
                action = .discard
            } else {
                throw GitFailure(message: "Discard All cannot safely handle \(path). Resolve that file separately and retry.")
            }
            return WorkingFilePlan(repository: directory, action: action, change: change, head: head,
                                   index: entry, workingFile: identity)
        }
        return DiscardAllPlan(repository: directory, branch: branch, head: head, changes: unstaged, files: files)
    }

    func discardAll(_ directory: URL, plan: DiscardAllPlan) throws -> GitResult {
        guard plan.repository == directory, try prepareDiscardAll(directory, expected: plan.changes) == plan else {
            throw staleWorkingFile
        }
        let tracked = plan.files.filter { $0.action == .discard }
        let untracked = plan.files.filter { $0.action == .remove }
        do {
            if !tracked.isEmpty {
                // A NUL-delimited pathspec file handles arbitrary filenames without process argument limits.
                let temporary = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                try fm.createDirectory(at: temporary, withIntermediateDirectories: false,
                                       attributes: [.posixPermissions: 0o700])
                defer { try? fm.removeItem(at: temporary) }
                let list = temporary.appendingPathComponent("paths")
                var paths = Data()
                for file in tracked {
                    paths.append(contentsOf: file.change.path.utf8)
                    paths.append(0)
                }
                try paths.write(to: list)
                _ = try git(directory, ["restore", "--worktree", "--pathspec-from-file", list.path, "--pathspec-file-nul"],
                            literalPaths: true, includeDiagnostics: true)
            }
            var knownUnlinks: [WorkingFileIdentity.Inode: Int] = [:]
            for file in tracked {
                if let inode = file.workingFile?.inode { knownUnlinks[inode, default: 0] += 1 }
            }
            for file in untracked {
                guard let expected = file.workingFile else { throw staleWorkingFile }
                try removeWorkingFile(directory, path: file.change.path, expected: expected,
                                      knownUnlinks: knownUnlinks[expected.inode, default: 0])
                knownUnlinks[expected.inode, default: 0] += 1
            }
        } catch {
            throw GitFailure(message: "Discard All stopped. Some paths may already have been discarded. Review Changes before retrying. \(error.localizedDescription)")
        }
        return GitResult(command: "Discarded all unstaged changes",
                         output: "Restored \(tracked.count) tracked paths and removed \(untracked.count) untracked files.")
    }

    private func workingFileIdentity(_ directory: URL, path: String) throws -> WorkingFileIdentity? {
        try withWorktreeParent(directory, path: path, pathError: unavailableWorkingFile,
                              rootError: unavailableWorkingFile, missingParent: { nil }, use: workingFileIdentity)
    }

    private func removeWorkingFile(_ directory: URL, path: String, expected: WorkingFileIdentity?, knownUnlinks: Int = 0) throws {
        try withWorktreeParent(directory, path: path, pathError: staleWorkingFile, rootError: staleWorkingFile) { parent, name in
            guard let expected, let current = try workingFileIdentity(parent, name),
                  current.matchesRemoval(of: expected, knownUnlinks: knownUnlinks) else { throw staleWorkingFile }
            guard unlinkat(parent, name, 0) == 0 else { throw unavailableWorkingFile }
        }
    }

    private func workingFileIdentity(_ parent: Int32, _ name: String) throws -> WorkingFileIdentity? {
        var info = stat()
        if fstatat(parent, name, &info, AT_SYMLINK_NOFOLLOW) != 0 {
            if errno == ENOENT { return nil }
            throw unavailableWorkingFile
        }
        let type = info.st_mode & S_IFMT
        guard type == S_IFREG || type == S_IFLNK else { throw unavailableWorkingFile }
        return WorkingFileIdentity(info)
    }

    private var unavailableWorkingFile: GitFailure {
        GitFailure(message: "This action requires a single regular file or symbolic link in the working tree.")
    }

    private var staleWorkingFile: GitFailure {
        GitFailure(message: "The file or Git state changed. Refresh Changes and try again.")
    }
}
