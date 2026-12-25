public enum ConflictMarkers {
    public static func contains(in text: String, markerSize: Int) -> Bool {
        let size = markerSize > 0 ? markerSize : 7
        let minimum = min(7, size)
        var start = text.startIndex
        while start != text.endIndex {
            let end = text[start...].firstIndex(where: \.isNewline) ?? text.endIndex
            let line = text[start..<end]
            if let marker = line.first, "<=|>".contains(marker) {
                let prefix = line.prefix { $0 == marker }
                let suffix = line[prefix.endIndex...]
                if marker == "=" {
                    if (prefix.count == size || prefix.count == 7) && suffix.allSatisfy(\.isWhitespace) {
                        return true
                    }
                } else if prefix.count >= minimum && (suffix.isEmpty || suffix.first?.isWhitespace == true) {
                    return true
                }
            }
            start = end == text.endIndex ? end : text.index(after: end)
        }
        return false
    }
}
