import SwiftUI
import AppKit

private struct TranslucentWindowKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var translucentWorkspace: Bool {
        get { self[TranslucentWindowKey.self] }
        set { self[TranslucentWindowKey.self] = newValue }
    }
}

struct WorkspaceBackdrop: View {
    let translucent: Bool

    var body: some View {
        ZStack {
            if translucent {
                WindowMaterialView(enabled: true)
                Theme.window.opacity(0.40)
                LinearGradient(colors: [Color.white.opacity(0.035), .clear, Color.black.opacity(0.11)],
                    startPoint: .topLeading, endPoint: .bottomTrailing)
                RadialGradient(colors: [Theme.accent.opacity(0.045), .clear], center: .topLeading,
                    startRadius: 20, endRadius: 650)
            } else {
                Theme.window
                WindowMaterialView(enabled: false).opacity(0.001)
            }
        }.ignoresSafeArea().allowsHitTesting(false)
    }
}

private struct WindowMaterialView: NSViewRepresentable {
    let enabled: Bool

    func makeNSView(context: Context) -> MaterialView {
        let view = MaterialView()
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.state = enabled ? .active : .followsWindowActiveState
        view.appearance = NSAppearance(named: .darkAqua)
        view.enabled = enabled
        return view
    }

    func updateNSView(_ view: MaterialView, context: Context) {
        view.enabled = enabled
        view.configureWindow()
    }

    final class MaterialView: NSVisualEffectView {
        var enabled = true

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            configureWindow()
        }

        func configureWindow() {
            state = enabled ? .active : .followsWindowActiveState
            guard let window else { return }
            window.isOpaque = !enabled
            window.backgroundColor = enabled ? .clear : NSColor(srgbRed: 0.047, green: 0.051, blue: 0.063, alpha: 1)
            window.titlebarAppearsTransparent = enabled
            window.hasShadow = true
        }
    }
}
