import Foundation

extension GitService {
    func deleteLocalTag(_ directory: URL, reference: Ref) throws -> GitResult {
        guard reference.kind == "tag", reference.id == "refs/tags/" + reference.name,
              !reference.name.isEmpty else {
            throw GitFailure(message: "Select a local tag to delete.")
        }
        try validateCommit(reference.objectID)
        _ = try git(directory, ["check-ref-format", reference.id])
        if (try? git(directory, ["symbolic-ref", "--quiet", reference.id])) != nil {
            throw GitFailure(message: "This tag is a symbolic reference and cannot be deleted here.")
        }

        // Git compares the exact ref object under its ref lock, including annotated tag objects.
        do {
            _ = try git(directory, ["update-ref", "--no-deref", "-d", reference.id, reference.objectID])
        } catch {
            let current = try? git(directory, ["show-ref", "--verify", "--hash", reference.id])
                .trimmingCharacters(in: .newlines)
            guard current == reference.objectID else {
                throw GitFailure(message: "The tag changed or no longer exists. Refresh and review it again.")
            }
            throw error
        }
        return GitResult(command: "Delete local tag \(reference.name)", output: "Local tag deleted.")
    }
}
