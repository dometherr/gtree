@MainActor
struct BranchFileHistory {
    @MainActor
    struct Location {
        let path: String
        var anchor: String?
        let readingPosition = MarkdownReadingPosition()
    }

    private static let limit = 50
    private(set) var current: Location?
    private var back: [Location] = []
    private var forward: [Location] = []

    var canGoBack: Bool { !back.isEmpty }
    var canGoForward: Bool { !forward.isEmpty }

    mutating func open(_ path: String, anchor: String?) {
        if current?.path == path {
            if let anchor {
                current?.anchor = anchor
                current?.readingPosition.offset = nil
            }
            return
        }
        if let current {
            back.append(current)
            if back.count > Self.limit { back.removeFirst() }
        }
        current = Location(path: path, anchor: anchor)
        forward.removeAll()
    }

    mutating func goBack() {
        guard let destination = back.popLast() else { return }
        if let current { forward.append(current) }
        current = destination
    }

    mutating func goForward() {
        guard let destination = forward.popLast() else { return }
        if let current { back.append(current) }
        current = destination
    }

    mutating func retainFiles(_ paths: Set<String>) {
        back.removeAll { !paths.contains($0.path) }
        forward.removeAll { !paths.contains($0.path) }
        if let current, !paths.contains(current.path) { self.current = nil }
    }
}
