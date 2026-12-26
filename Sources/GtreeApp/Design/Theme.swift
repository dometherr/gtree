import SwiftUI
import GtreeCore
import AppKit

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 255) / 255, green: Double((hex >> 8) & 255) / 255, blue: Double(hex & 255) / 255)
    }
}

enum Theme {
    static let window = Color(hex: 0x0C0D10)
    static let canvas = Color(hex: 0x111216)
    static let panel = Color(hex: 0x15171C)
    static let panelRaised = Color(hex: 0x1C1E24)
    static let document = Color(hex: 0x17191E)
    static let documentGutter = Color(hex: 0x121419)
    static let soft = Color(hex: 0x23262D)
    static let border = Color(hex: 0x2A2D35)
    static let text = Color(hex: 0xF1F2F5)
    static let secondary = Color(hex: 0xA2A6B1)
    static let muted = Color(hex: 0x9196A3)
    static let accent = Color(hex: 0x22E6A0)
    static let amber = Color(hex: 0xEAB765)
    static let red = Color(hex: 0xF47E88)
    static let violet = Color(hex: 0xA18BFF)
    static let diffAdded = Color(hex: 0x18D68D)
    static let diffRemoved = Color(hex: 0xEF5264)
    static let diffBackgroundOpacity = 0.16
}

struct SoftButton: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var active = false
    var compact = false
    var minimumHeight: CGFloat? = nil
    var activeTint = Theme.accent
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: compact ? 11 : 12, weight: .medium))
            .foregroundStyle(active ? activeTint : Theme.secondary)
            .padding(.horizontal, compact ? 8 : 11)
            .padding(.vertical, compact ? 6 : 8)
            .frame(minHeight: minimumHeight)
            .background(configuration.isPressed ? Theme.soft : active ? activeTint.opacity(0.08) : Theme.panelRaised, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(active ? activeTint.opacity(0.28) : Theme.border, lineWidth: 1))
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.13), value: configuration.isPressed)
            .modifier(HoverLift(radius: 8, strong: active))
    }
}

struct AccentButton: ButtonStyle {
    @Environment(\.isEnabled) var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var compact = false
    var minimumHeight: CGFloat? = nil
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: compact ? 11 : 13, weight: .semibold))
            .foregroundStyle(enabled ? Color(hex: 0x09241A) : Theme.muted)
            .padding(.vertical, compact ? 6 : 10)
            .padding(.horizontal, 13)
            .frame(minHeight: minimumHeight)
            .background(enabled ? Theme.accent.opacity(configuration.isPressed ? 0.76 : 1) : Theme.soft, in: RoundedRectangle(cornerRadius: 8))
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: configuration.isPressed)
            .modifier(HoverLift(radius: 8, strong: enabled))
    }
}

struct GlyphButton: View {
    var symbol: String
    var label: String
    var size: CGFloat = 30
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 13, weight: .medium))
                .foregroundStyle(Theme.secondary).frame(width: size, height: size)
                .contentShape(Rectangle())
        }
        .buttonStyle(InteractiveStyle(radius: 10, animatedControl: true))
        .iconAction(label)
    }
}

struct CountBadge: View {
    let value: Int
    var accent = false
    var body: some View {
        Text("\(value)")
            .font(.system(size: 10, weight: .semibold, design: .monospaced))
            .foregroundStyle(accent ? Theme.accent : Theme.secondary)
            .padding(.horizontal, 6).padding(.vertical, 3)
            .background(accent ? Theme.accent.opacity(0.08) : Theme.soft, in: RoundedRectangle(cornerRadius: 5))
    }
}

struct EmeraldDot: View {
    var body: some View {
        Circle().fill(Theme.accent).frame(width: 6, height: 6)
            .shadow(color: Theme.accent.opacity(0.35), radius: 5)
    }
}

struct SectionTitle: View {
    let text: String
    var body: some View {
        Text(text.uppercased()).font(.system(size: 10, weight: .semibold)).tracking(1.5).foregroundStyle(Theme.muted)
    }
}

struct Panel<Content: View>: View {
    @Environment(\.translucentWorkspace) private var translucent
    var translucentOpacity: Double = 0.54
    @ViewBuilder let content: Content
    var body: some View {
        content.clipShape(RoundedRectangle(cornerRadius: 13))
            .background {
                RoundedRectangle(cornerRadius: 13).fill(Theme.panel.opacity(translucent ? translucentOpacity : 1))
                if translucent {
                    RoundedRectangle(cornerRadius: 13).fill(LinearGradient(colors: [Color.white.opacity(0.035), .clear], startPoint: .topLeading, endPoint: .bottomTrailing))
                }
            }
            .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(
                LinearGradient(colors: [Color.white.opacity(translucent ? 0.13 : 0.075), Theme.border.opacity(0.75)],
                    startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
                .allowsHitTesting(false))
            .shadow(color: .black.opacity(translucent ? 0.17 : 0.06), radius: 9, y: 4)
    }
}

/// A slightly denser surface for source and rendered documents, using the
/// same rounded edges and subtle rim as the workspace panels.
struct DocumentSurface: ViewModifier {
    @Environment(\.translucentWorkspace) private var translucent

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        content
            .clipShape(shape)
            .background(Theme.document.opacity(translucent ? 0.64 : 1), in: shape)
            .overlay {
                shape.strokeBorder(
                    LinearGradient(colors: [Color.white.opacity(translucent ? 0.14 : 0.07), Theme.border.opacity(0.55)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
                    .allowsHitTesting(false)
            }
    }
}

extension View {
    func documentSurface() -> some View { modifier(DocumentSurface()) }
}

struct InteractiveStyle: ButtonStyle {
    var radius: CGFloat = 7
    var highlight = true
    var animatedControl = false
    func makeBody(configuration: Configuration) -> some View {
        HoverTarget(pressed: configuration.isPressed, radius: radius, highlight: highlight, animatedControl: animatedControl) {
            configuration.label
        }
    }
}

private struct HoverTarget<Content: View>: View {
    @Environment(\.isEnabled) private var enabled
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let pressed: Bool
    let radius: CGFloat
    let highlight: Bool
    let animatedControl: Bool
    @ViewBuilder var content: Content
    var body: some View {
        content
            .contentShape(Rectangle())
            .overlay {
                RoundedRectangle(cornerRadius: radius)
                    .fill(Color.white.opacity(enabled && highlight ? (pressed ? 0.09 : hovering ? 0.045 : 0) : 0))
                    .allowsHitTesting(false)
            }
            .opacity(pressed ? 0.82 : 1)
            .scaleEffect(controlScale)
            .shadow(color: enabled && animatedControl && hovering ? Theme.accent.opacity(0.13) : .clear,
                    radius: 7, y: 2)
            .animation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.72), value: hovering)
            .animation(reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.70), value: pressed)
            .onHover { hovering = $0 }
            .pointerTarget()
    }

    private var controlScale: CGFloat {
        guard animatedControl, enabled, !reduceMotion else { return 1 }
        if pressed { return 0.92 }
        return hovering ? 1.055 : 1
    }
}

struct PointerTarget: ViewModifier {
    @Environment(\.isEnabled) private var enabled
    @State private var hovering = false
    func body(content: Content) -> some View {
        content.onContinuousHover { phase in
            switch phase {
            case .active:
                hovering = true
                (enabled ? NSCursor.pointingHand : NSCursor.arrow).set()
            case .ended:
                if hovering { NSCursor.arrow.set() }
                hovering = false
            }
        }
        .onChange(of: enabled) { _, isEnabled in
            if hovering { (isEnabled ? NSCursor.pointingHand : NSCursor.arrow).set() }
        }
        .onDisappear { if hovering { NSCursor.arrow.set() } }
    }
}

extension View {
    func pointerTarget() -> some View { modifier(PointerTarget()) }
}

private struct HoverLift: ViewModifier {
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false
    let radius: CGFloat
    let strong: Bool

    func body(content: Content) -> some View {
        content
            .overlay {
                RoundedRectangle(cornerRadius: radius)
                    .fill(Color.white.opacity(enabled && hovered ? 0.065 : 0))
                    .allowsHitTesting(false)
            }
            .shadow(color: enabled && hovered && strong ? Theme.accent.opacity(0.20) : .clear, radius: 7)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: hovered)
            .onHover { hovered = $0 }
            .pointerTarget()
    }
}

/// Use the system's interactive glass for a prominent toolbar control on Tahoe,
/// while preserving a legible charcoal control on older systems.
struct GlassToolbarButtonStyle: ButtonStyle {
    @Environment(\.translucentWorkspace) private var translucent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        if #available(macOS 26.0, *), translucent {
            configuration.label
                .foregroundStyle(Theme.text)
                .padding(.horizontal, 13).padding(.vertical, 9)
                .glassEffect(.regular.interactive(!reduceMotion), in: .rect(cornerRadius: 11))
                .pointerTarget()
        } else {
            configuration.label
                .foregroundStyle(Theme.secondary)
                .padding(.horizontal, 11).padding(.vertical, 8)
                .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 8))
                .modifier(HoverLift(radius: 8, strong: false))
        }
    }
}
