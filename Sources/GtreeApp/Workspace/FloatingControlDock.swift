import SwiftUI

/// Shared compact surface for application controls, independent of panel content.
struct FloatingControlDock<Content: View>: View {
    @Environment(\.translucentWorkspace) private var translucent
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: 3) { content }
            .padding(4)
            .background(Theme.panelRaised.opacity(translucent ? 0.64 : 1),
                        in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(LinearGradient(colors: [Color.white.opacity(translucent ? 0.18 : 0.10), Theme.border.opacity(0.65)],
                                                 startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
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
                .background {
                    if active && enabled {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(LinearGradient(colors: [Theme.accent.opacity(0.18), Theme.accent.opacity(0.065)],
                                                 startPoint: .topLeading, endPoint: .bottomTrailing))
                            .overlay {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(Theme.accent.opacity(0.12), lineWidth: 1)
                            }
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(InteractiveStyle(radius: 12, animatedControl: true))
        .animation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.78), value: active)
        .accessibilityLabel(label)
        .accessibilityAddTraits(active ? .isSelected : [])
        .help(label)
    }
}
