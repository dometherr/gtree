import GtreeCore

struct BranchComparisonSelection: Equatable {
    var sourceID: String?
    var targetID: String?

    static func branches(in repository: Repository) -> [Ref] {
        let remoteHeads = Set(repository.remotes.map { "refs/remotes/\($0)/HEAD" })
        return repository.refs.filter { $0.kind == "local" || ($0.kind == "remote" && !remoteHeads.contains($0.id)) }
    }

    mutating func selectSource(_ id: String) {
        sourceID = id
        if targetID == id { targetID = nil }
    }

    mutating func selectTarget(_ id: String) {
        targetID = id
        if sourceID == id { sourceID = nil }
    }

    func resolved(in branches: [Ref], checkedOutBranch: String) -> Self {
        let source = branches.first { $0.id == sourceID }
        let checkedOut = branches.first { $0.kind == "local" && $0.name == checkedOutBranch }
        let targets = branches.filter { $0.id != source?.id }
        let target = targets.first { $0.id == targetID }
            ?? targets.first { $0.id == "refs/heads/main" }
            ?? targets.first { $0.id == "refs/heads/master" }
            ?? targets.first { $0.id == "refs/remotes/origin/main" }
            ?? targets.first { $0.id != checkedOut?.id }
            ?? targets.first

        let sources = branches.filter { $0.id != target?.id }
        let defaultSource = sources.first { $0.id == checkedOut?.id && $0.name != "main" }
            ?? (sources.count == 1 ? sources.first : nil)
        return Self(sourceID: (source ?? defaultSource)?.id, targetID: target?.id)
    }
}
