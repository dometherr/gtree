import Foundation

public struct TerminalLocation: Equatable, Sendable {
    public let directory: URL
    public let branch: String
    public let selectedReference: String?
    public let usesSelectedBranch: Bool
}

extension GitService {
    /// Resolve an existing checkout for the selected local branch, or use the
    /// active repository checkout. This never changes a branch or creates a worktree.
    public func terminalLocation(_ directory: URL, selected: Ref?) throws -> TerminalLocation {
        if let selected, selected.kind == "local" {
            let output = try git(directory, ["worktree", "list", "--porcelain", "-z"])
            for record in output.components(separatedBy: "\0\0") {
                let fields = record.components(separatedBy: "\0")
                guard fields.contains("branch \(selected.id)"),
                      let path = fields.first(where: { $0.hasPrefix("worktree ") }).map({ String($0.dropFirst(9)) }) else { continue }
                let candidate = URL(fileURLWithPath: path, isDirectory: true)
                var isDirectory: ObjCBool = false
                if fm.fileExists(atPath: candidate.path, isDirectory: &isDirectory), isDirectory.boolValue {
                    // Confirm the worktree has not changed since the listing.
                    let actual = try? git(candidate, ["symbolic-ref", "HEAD"]).trimmingCharacters(in: .newlines)
                    if actual == selected.id {
                        return TerminalLocation(directory: candidate, branch: selected.name,
                            selectedReference: selected.name, usesSelectedBranch: true)
                    }
                }
            }
        }
        let branch = (try? git(directory, ["symbolic-ref", "--short", "HEAD"]).trimmingCharacters(in: .newlines)) ?? "Detached HEAD"
        return TerminalLocation(directory: directory, branch: branch, selectedReference: selected?.name, usesSelectedBranch: selected == nil)
    }
}
