import SwiftUI

/// Shared compact surface for application controls, independent of panel content.
struct FloatingControlDock<Content: View>: View {
    @Environment(\.translucentWorkspace) private var translucent
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: 3) { content }
            .padding(4)
            .background(Theme.panelRaised.opacity(translucent ? 0.76 : 1),
                        in: RoundedRectangle(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(Color.white.opacity(translucent ? 0.13 : 0.08), lineWidth: 1)
                    .allowsHitTesting(false)
            }
            .shadow(color: .black.opacity(0.20), radius: 7, y: 3)
            .fixedSize()
    }
}

struct DockIconButton: View {
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let symbol: String
    let label: String
    var active = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(active && enabled ? Theme.accent : Theme.secondary)
                .opacity(enabled ? 1 : 0.45)
                .frame(width: 32, height: 32)
                .background(active && enabled ? Theme.accent.opacity(0.10) : .clear,
                            in: RoundedRectangle(cornerRadius: 8))
                .contentShape(Rectangle())
        }
        .buttonStyle(InteractiveStyle(radius: 8))
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: active)
        .accessibilityLabel(label)
        .accessibilityAddTraits(active ? .isSelected : [])
        .help(label)
    }
}
