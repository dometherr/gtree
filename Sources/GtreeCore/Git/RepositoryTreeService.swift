import Darwin
import Foundation

extension GitService {
    /// List files and directories at a commit, independent of the checked-out worktree.
    public func repositoryTree(_ directory: URL, commit: String) throws -> [RepositoryTreeEntry] {
        try validateTreeObjectID(commit)
        let data = try runner.runData(directory, ["ls-tree", "-r", "-t", "-l", "-z", "--full-tree", commit])
        guard let output = String(data: data, encoding: .utf8) else {
            throw GitFailure(message: "This tree contains paths that cannot be represented as UTF-8.")
        }
        return try output.split(separator: "\0").map { record in
            guard let tab = record.firstIndex(of: "\t") else {
                throw GitFailure(message: "Could not read the Git tree entry.")
            }
            let fields = record[..<tab].split(separator: " ")
            guard fields.count == 4 else {
                throw GitFailure(message: "Could not read the Git tree metadata.")
            }
            let mode = String(fields[0])
            let kind: RepositoryTreeEntry.Kind
            switch fields[1] {
            case "tree": kind = .directory
            case "commit": kind = .submodule
            case "blob": kind = mode == "120000" ? .symbolicLink : .file
            default: throw GitFailure(message: "Unsupported Git tree entry.")
            }
            return RepositoryTreeEntry(path: String(record[record.index(after: tab)...]),
                objectID: String(fields[2]), mode: mode, kind: kind, size: Int(fields[3]))
        }
    }

    /// List index entries and non-ignored untracked files for the current checkout.
    public func workingTree(_ directory: URL, changes: [Change]) throws -> [RepositoryTreeEntry] {
        let data = try runner.runData(directory, ["ls-files", "-z", "-t", "--stage", "--cached", "--deleted", "--others", "--exclude-standard"])
        guard let output = String(data: data, encoding: .utf8) else {
            throw GitFailure(message: "This tree contains paths that cannot be represented as UTF-8.")
        }
        let missing = changes.filter { $0.worktree == "D" && !["DD", "UD"].contains($0.index + $0.worktree) }
        var deleted = Set(missing.map(\.path))
        var files: [String: RepositoryTreeEntry] = [:]
        var untracked: [RepositoryTreeEntry] = []
        for record in output.split(separator: "\0") {
            if record.hasPrefix("? ") {
                let name = String(decoding: record.utf8.dropFirst(2), as: UTF8.self)
                let nestedRepository = name.hasSuffix("/")
                untracked.append(RepositoryTreeEntry(path: nestedRepository ? String(name.dropLast()) : name,
                    objectID: "", mode: "", kind: nestedRepository ? .submodule : .file, size: nil))
                continue
            }
            guard let tab = record.firstIndex(of: "\t") else {
                throw GitFailure(message: "Could not read the Git index entry.")
            }
            let fields = record[..<tab].split(separator: " ")
            guard fields.count == 4 else { throw GitFailure(message: "Could not read the Git index metadata.") }
            let path = String(record[record.index(after: tab)...])
            if record.hasPrefix("S "), !skipWorktreeFileExists(directory, path: path) { continue }
            if record.hasPrefix("R ") {
                deleted.insert(path)
                continue
            }
            guard files[path] == nil || fields[3] == "2" else { continue }
            let mode = String(fields[1])
            let kind: RepositoryTreeEntry.Kind = mode == "160000" ? .submodule : mode == "120000" ? .symbolicLink : .file
            files[path] = RepositoryTreeEntry(path: path, objectID: String(fields[2]), mode: mode, kind: kind, size: nil)
        }
        for path in deleted { files.removeValue(forKey: path) }
        for entry in untracked { files[entry.path] = entry }
        var entries = files
        for file in files.values {
            var parent = file.parentPath
            while !parent.isEmpty && entries[parent]?.kind != .directory {
                let folder = RepositoryTreeEntry(path: parent, objectID: "", mode: "", kind: .directory, size: nil)
                entries[parent] = folder
                parent = folder.parentPath
            }
        }
        return Array(entries.values)
    }

    private func skipWorktreeFileExists(_ directory: URL, path: String) -> Bool {
        let unavailable = GitFailure(message: "This working file is unavailable for preview.")
        return (try? withWorktreeParent(directory, path: path, pathError: unavailable, rootError: unavailable) { parent, name in
            var info = stat()
            return fstatat(parent, name, &info, AT_SYMLINK_NOFOLLOW) == 0
        }) ?? false
    }

    /// Open a working file relative to the repository, without traversing symbolic links.
    public func workingFilePreview(_ directory: URL, entry: RepositoryTreeEntry) throws -> RepositoryFilePreview {
        let unavailable = GitFailure(message: "This working file is unavailable for preview.")
        if entry.kind == .submodule {
            guard !entry.objectID.isEmpty else { throw GitFailure(message: "Open the nested repository to browse its files.") }
            return .submodule(commit: entry.objectID)
        }
        guard entry.kind != .directory else { throw unavailable }
        return try withWorktreeParent(directory, path: entry.path, pathError: unavailable, rootError: unavailable) { parent, name in
            let descriptor = openat(parent, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
            if descriptor < 0 && errno == ELOOP {
                var link = [UInt8](repeating: 0, count: Int(PATH_MAX))
                let count = readlinkat(parent, name, &link, link.count)
                guard count >= 0, count < link.count else { throw unavailable }
                return filePreview(Data(link.prefix(count)))
            }
            guard descriptor >= 0 else { throw unavailable }
            let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
            defer { try? handle.close() }
            var info = stat()
            guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { throw unavailable }
            guard info.st_size <= filePreviewLimit else { return .tooLarge(bytes: Int(info.st_size)) }
            var data = Data()
            while data.count <= filePreviewLimit,
                  let chunk = try handle.read(upToCount: min(64_000, filePreviewLimit + 1 - data.count)), !chunk.isEmpty {
                data.append(chunk)
            }
            if data.count > filePreviewLimit { return .tooLarge(bytes: data.count) }
            return filePreview(data)
        }
    }

    func withWorktreeParent<T>(_ directory: URL, path: String, pathError: GitFailure, rootError: GitFailure,
                               missingParent: (() -> T)? = nil, use: (Int32, String) throws -> T) throws -> T {
        let components = path.components(separatedBy: "/")
        guard let name = components.last, components.allSatisfy({
            !$0.isEmpty && $0 != "." && $0 != ".." && $0.lowercased() != ".git" && !$0.contains("\0")
        }) else { throw pathError }
        let flags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
        let root = directory.resolvingSymlinksInPath()
        var parent = open(root.path, flags)
        guard parent >= 0 else { throw rootError }
        defer { _ = close(parent) }
        for component in components.dropLast() {
            let child = openat(parent, component, flags)
            if child < 0, errno == ENOENT, let missingParent { return missingParent() }
            guard child >= 0 else { throw pathError }
            _ = close(parent)
            parent = child
        }
        return try use(parent, name)
    }

    /// Read the object from the selected commit rather than accessing the working copy.
    public func repositoryFilePreview(_ directory: URL, entry: RepositoryTreeEntry) throws -> RepositoryFilePreview {
        try validateTreeObjectID(entry.objectID)
        switch entry.kind {
        case .directory: throw GitFailure(message: "Select a file to preview.")
        case .submodule: return .submodule(commit: entry.objectID)
        case .file, .symbolicLink: break
        }
        return try blobPreview(directory, object: entry.objectID)
    }

    func blobPreview(_ directory: URL, object: String) throws -> RepositoryFilePreview {
        let sizeOutput = try git(directory, ["cat-file", "-s", object])
        guard let size = Int(sizeOutput.trimmingCharacters(in: .whitespacesAndNewlines)), size >= 0 else {
            throw GitFailure(message: "Could not read the file size.")
        }
        // Bound previews before reading potentially large binary objects into memory.
        guard size <= filePreviewLimit else { return .tooLarge(bytes: size) }
        let data = try runner.runData(directory, ["cat-file", "blob", object], outputLimit: filePreviewLimit)
        return filePreview(data)
    }

    private func filePreview(_ data: Data) -> RepositoryFilePreview {
        if !data.contains(0), let text = String(data: data, encoding: .utf8) {
            return .text(text)
        }
        return .binary(data)
    }

    func textBlob(_ directory: URL, object: String) throws -> String {
        switch try blobPreview(directory, object: object) {
        case .text(let text): return text
        case .tooLarge: throw GitFailure(message: "This file is too large to preview.")
        default: throw GitFailure(message: "Binary file · no text preview.")
        }
    }

    private func validateTreeObjectID(_ id: String) throws {
        guard (id.count == 40 || id.count == 64), id.allSatisfy(\.isHexDigit) else {
            throw GitFailure(message: "Invalid Git object ID.")
        }
    }
}
