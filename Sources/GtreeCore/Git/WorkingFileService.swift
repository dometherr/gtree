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

struct WorkingFileIdentity: Equatable, Sendable {
    let device: dev_t
    let inode: ino_t
    let mode: mode_t
    let size: off_t
    let modifiedSeconds: Int
    let modifiedNanoseconds: Int
    let changedSeconds: Int
    let changedNanoseconds: Int

    init(_ info: stat) {
        device = info.st_dev
        inode = info.st_ino
        mode = info.st_mode
        size = info.st_size
        modifiedSeconds = info.st_mtimespec.tv_sec
        modifiedNanoseconds = info.st_mtimespec.tv_nsec
        changedSeconds = info.st_ctimespec.tv_sec
        changedNanoseconds = info.st_ctimespec.tv_nsec
    }
}

extension GitService {
    public func prepareWorkingFile(_ directory: URL, change: Change, action: WorkingFileAction) throws -> WorkingFilePlan {
        let changes = try status(directory)
        guard changes.contains(change), !change.isUnmerged else { throw staleWorkingFile }
        let path = change.path
        let workingFile = try withWorktreeParent(directory, path: path, pathError: unavailableWorkingFile,
                rootError: unavailableWorkingFile, missingParent: { nil }, use: workingFileIdentity)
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
            try withWorktreeParent(directory, path: path, pathError: staleWorkingFile, rootError: staleWorkingFile) { parent, name in
                guard let current = try workingFileIdentity(parent, name), current == plan.workingFile else { throw staleWorkingFile }
                guard unlinkat(parent, name, 0) == 0 else { throw unavailableWorkingFile }
            }
            return GitResult(command: "Remove working file \(path)", output: "Removed from the working tree.")
        case .stash:
            let output = try git(directory, ["stash", "push", "--include-untracked", "-m", "Stash \(path)", "--", path],
                                 literalPaths: true, includeDiagnostics: true)
            return GitResult(command: "Stash changes in \(path)", output: output)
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
