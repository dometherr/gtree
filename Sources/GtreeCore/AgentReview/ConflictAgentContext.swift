import CryptoKit
import Foundation

extension ConflictSnapshot {
    public func suggestionInput() throws -> AgentReviewInput {
        let sides = [("Base", base), ("Current", current), ("Incoming", incoming), ("Working result", working)]
        let contextText = sides.map { (name, text) in
            String(name) + ":\n" + (text ?? "(file absent)") + "\n"
        }.joined(separator: "\n")
        let fingerprint = SHA256.hash(data: Data(contextText.utf8))
            .map { String(format: "%02x", $0) }.joined()
        let context = try AgentReviewContext(revision: "conflict-\(operation.head.prefix(12))-\(fingerprint)",
                                             files: [AgentReviewFile(path: path, content: contextText)])
        return try AgentReviewInput(purpose: .conflict, context: context, question:
            "Suggest a complete text result for this conflict. Explain your resolution in summary. Put only the replacement file contents in description, without Markdown fences. If the supplied versions are insufficient, explain the limitation and leave description null.")
    }
}

extension GitService {
    public func validateConflictSuggestion(_ directory: URL, snapshot: ConflictSnapshot, input: AgentReviewInput) throws {
        try Task.checkCancellation()
        guard let latest = try? conflictSnapshot(directory, path: snapshot.path), latest == snapshot,
              (try? latest.suggestionInput()) == input else {
            throw AgentReviewFailure.staleLocalSnapshot
        }
    }
}
