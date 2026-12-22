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
