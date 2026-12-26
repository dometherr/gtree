import GtreeCore

struct BranchGraphScope {
    enum Source: String, CaseIterable {
        case local = "Local"
        case remote = "Remote"
    }

    struct Pair: Hashable {
        let topic: Ref
        let base: Ref
    }

    let branches: [Ref]
    let source: Source
    let current: Ref?
    let topic: Ref?
    let base: Ref?
    let pair: Pair?
    let focusedPair: Pair?
    let tips: [String]

    init(repository: Repository, topicID: String?, baseID: String?, source: Source, focus: Bool) {
        let local = repository.refs.filter { $0.kind == "local" }
        let remote = repository.refs.filter {
            $0.kind == "remote" && !$0.name.split(separator: "/").dropFirst().elementsEqual(["HEAD"])
        }
        self.source = source
        branches = (source == .local ? local : remote).sorted { $0.name < $1.name }
        let current = local.first { $0.name == repository.branch }
        self.current = current
        if let baseID {
            base = branches.first { $0.id == baseID }
        } else if source == .local {
            base = branches.first { $0.name == "main" }
        } else {
            base = branches.first { $0.name == current?.upstream }
                ?? branches.first { $0.name.split(separator: "/").dropFirst().elementsEqual(["main"]) }
                ?? branches.first
        }
        if let topicID {
            topic = branches.first { $0.id == topicID }
        } else {
            topic = source == .local && current?.id != base?.id ? current : nil
        }
        if let topic, let base, topic.id != base.id {
            pair = Pair(topic: topic, base: base)
        } else {
            pair = nil
        }
        focusedPair = focus ? pair : nil
        let start = focusedPair.map { [$0.topic.commit, $0.base.commit] }
            ?? branches.map(\.commit)
        tips = Set(start).sorted()
    }
}
