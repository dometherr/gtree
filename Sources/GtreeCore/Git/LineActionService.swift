import Foundation

extension GitService {
    public func performLineAction(_ directory: URL, change: Change, staged: Bool, expectedDiff: String, selection: Set<Int>, action: LineAction) throws -> GitResult {
        guard (action == .unstage) == staged else {
            throw GitFailure(message: "The requested line action does not match this diff.")
        }
        let currentDiff = try fileDiff(directory, change, staged: staged)
        guard currentDiff == expectedDiff else {
            throw GitFailure(message: "The diff changed since it was opened. Refresh before applying lines.")
        }
        let document = UnifiedDiff(currentDiff)
        guard document.supportsLineActions, change.supportsLineActions else {
            throw GitFailure(message: "Line actions require a regular text file. Resolve conflicts and renames at file level first.")
        }
        guard let header = document.fileHeader, let old = document.oldHeader, let new = document.newHeader else {
            throw GitFailure(message: "The patch has no file headers.")
        }
        let sourceHeader = action.reversesDiff ? new : old
        let destinationHeader = action.reversesDiff ? old : new
        let sourceAbsent = sourceHeader == "/dev/null"
        let allChanges = Set(document.lines.filter(\.isChange).map(\.id))
        let destinationAbsent = destinationHeader == "/dev/null" && selection == allChanges
        let source: String
        if sourceAbsent { source = "" }
        else if action.appliesToIndex { source = try textBlob(directory, object: ":\(change.path)") }
        else { source = try fileContents(directory, path: change.path, staged: false) }
        let result = try document.applying(selection: selection, to: source, reverse: action.reversesDiff)
        guard source != result || sourceAbsent != destinationAbsent else {
            throw GitFailure(message: "The selected lines do not produce a change.")
        }

        // Generate a context-rich patch between temporary versions of the file. Git then
        // validates and applies it atomically to the index or worktree, preserving the other side.
        let scratch = fm.temporaryDirectory.appendingPathComponent("gtree-line-" + UUID().uuidString)
        try fm.createDirectory(at: scratch, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: scratch) }
        let before = scratch.appendingPathComponent("before"), after = scratch.appendingPathComponent("after")
        if !sourceAbsent { try Data(source.utf8).write(to: before) }
        if !destinationAbsent { try Data(result.utf8).write(to: after) }
        if document.mode == "100755" {
            for url in [before, after] where fm.fileExists(atPath: url.path) {
                try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
            }
        }
        let generated = try git(scratch, ["diff", "--no-index", "--no-ext-diff", "--no-textconv", "--no-renames", "--src-prefix=a/", "--dst-prefix=b/", "--unified=2000001", "--", sourceAbsent ? "/dev/null" : "before", destinationAbsent ? "/dev/null" : "after"], accepted: [0, 1])
        func pathHeader(_ original: String, side: String) -> String {
            if original.hasPrefix("\"") { return "\"" + side + "/" + original.dropFirst(3) }
            return side + "/" + original.dropFirst(2)
        }
        // Original Git headers preserve path quoting (spaces, tabs and unusual characters).
        let existing = old == "/dev/null" ? new : old
        let oldPath = old == "/dev/null" ? pathHeader(existing, side: "a") : old
        let newPath = new == "/dev/null" ? pathHeader(existing, side: "b") : new
        var inHunk = false
        let patch = generated.components(separatedBy: "\n").compactMap { line -> String? in
            if line.hasPrefix("@@ ") { inHunk = true }
            guard !inHunk else { return line }
            if line.hasPrefix("diff --git ") { return header }
            if line.hasPrefix("index ") { return nil }
            if line.hasPrefix("--- ") { return "--- " + (sourceAbsent ? "/dev/null" : oldPath) }
            if line.hasPrefix("+++ ") { return "+++ " + (destinationAbsent ? "/dev/null" : newPath) }
            return line
        }.joined(separator: "\n")
        let patchURL = scratch.appendingPathComponent("selection.patch")
        try Data(patch.utf8).write(to: patchURL)
        var arguments = ["apply", "--whitespace=nowarn"]
        if action.appliesToIndex { arguments.append("--cached") }
        _ = try git(directory, arguments + ["--check", patchURL.path])
        let output = try git(directory, arguments + [patchURL.path])
        return GitResult(command: "git apply" + (action.appliesToIndex ? " --cached" : "") + " (\(action.rawValue) \(selection.count) selected lines in \(change.path))", output: output)
    }

}
