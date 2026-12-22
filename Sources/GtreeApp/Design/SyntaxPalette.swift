import AppKit
import GtreeCore

enum SyntaxPalette {
    static func color(_ kind: SourceSyntax.Kind) -> NSColor {
        switch kind {
        case .comment: NSColor(srgbRed: 0.57, green: 0.61, blue: 0.66, alpha: 1)
        case .string: NSColor(srgbRed: 0.45, green: 0.82, blue: 0.67, alpha: 1)
        case .keyword: NSColor(srgbRed: 0.76, green: 0.65, blue: 1.0, alpha: 1)
        case .number: NSColor(srgbRed: 0.97, green: 0.73, blue: 0.48, alpha: 1)
        case .type: NSColor(srgbRed: 0.49, green: 0.79, blue: 0.96, alpha: 1)
        case .function: NSColor(srgbRed: 0.96, green: 0.83, blue: 0.57, alpha: 1)
        case .property: NSColor(srgbRed: 0.57, green: 0.82, blue: 0.93, alpha: 1)
        case .heading: NSColor(srgbRed: 0.13, green: 0.90, blue: 0.63, alpha: 1)
        }
    }
}
