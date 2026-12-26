import GtreeCore

struct BranchGraphScope {
    struct Pair: Hashable {
        let topic: Ref
        let base: Ref
    }

    let branches: [Ref]
    let hasRemoteBranches: Bool
    let includesRemoteBranches: Bool
    let current: Ref?
    let topic: Ref?
    let base: Ref?
    let pair: Pair?
    let focusedPair: Pair?
    let tips: [String]

    init(repository: Repository, topicID: String?, baseID: String?, includeRemote: Bool, focus: Bool) {
        let local = repository.refs.filter { $0.kind == "local" }
        let remote = repository.refs.filter {
            $0.kind == "remote" && !$0.name.split(separator: "/").dropFirst().elementsEqual(["HEAD"])
        }
        hasRemoteBranches = !remote.isEmpty
        includesRemoteBranches = includeRemote && hasRemoteBranches
        branches = includesRemoteBranches ? local + remote : local
        current = local.first { $0.name == repository.branch }
        if let baseID {
            base = branches.first { $0.id == baseID }
        } else {
            base = local.first { $0.name == "main" }
        }
        if let topicID {
            topic = branches.first { $0.id == topicID }
        } else {
            topic = current?.id == base?.id ? nil : current
        }
        if let topic, let base, topic.id != base.id {
            pair = Pair(topic: topic, base: base)
        } else {
            pair = nil
        }
        focusedPair = focus ? pair : nil
        let start = focusedPair.map { [$0.topic.commit, $0.base.commit] }
            ?? (branches.map(\.commit) + [repository.headCommit].compactMap { $0 })
        tips = Set(start).sorted()
    }
}
