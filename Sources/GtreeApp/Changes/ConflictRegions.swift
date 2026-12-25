import Foundation

enum ConflictRegions {
    static func ranges(in text: String, markerSize: Int) -> [NSRange] {
        let source = text as NSString
        var regions: [NSRange] = []
        var opening: Int?
        source.enumerateSubstrings(in: NSRange(location: 0, length: source.length), options: .byLines) { text, line, wholeLine, _ in
            guard let text, let marker = text.first, marker == "<" || marker == ">" else { return }
            let prefix = text.prefix { $0 == marker }
            guard prefix.count == markerSize,
                  prefix.endIndex == text.endIndex || text[prefix.endIndex].isWhitespace else { return }
            if let start = opening {
                let end = marker == ">" ? NSMaxRange(wholeLine) : line.location
                regions.append(NSRange(location: start, length: end - start))
            }
            opening = marker == "<" ? line.location : nil
        }
        if let opening { regions.append(NSRange(location: opening, length: source.length - opening)) }
        return regions
    }
}

struct ConflictRegionJump: Equatable {
    let id = UUID()
    let location: Int
}
