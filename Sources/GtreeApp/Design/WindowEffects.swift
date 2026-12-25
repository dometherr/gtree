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
    var opaqueFill = Theme.window
    var translucentTitlebar: Bool? = true
    var tintOpacity = 0.40
    var showsGradients = true

    var body: some View {
        ZStack {
            if translucent {
                WindowMaterialView(enabled: true, translucentTitlebar: translucentTitlebar)
                Theme.window.opacity(tintOpacity)
                if showsGradients {
                    LinearGradient(colors: [Color.white.opacity(0.035), .clear, Color.black.opacity(0.11)],
                        startPoint: .topLeading, endPoint: .bottomTrailing)
                    RadialGradient(colors: [Theme.accent.opacity(0.045), .clear], center: .topLeading,
                        startRadius: 20, endRadius: 650)
                }
            } else {
                opaqueFill
                WindowMaterialView(enabled: false, translucentTitlebar: translucentTitlebar).opacity(0.001)
            }
        }.ignoresSafeArea().allowsHitTesting(false)
    }
}

private struct WindowMaterialView: NSViewRepresentable {
    let enabled: Bool
    let translucentTitlebar: Bool?

    func makeNSView(context: Context) -> MaterialView {
        let view = MaterialView()
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.state = enabled ? .active : .followsWindowActiveState
        view.appearance = NSAppearance(named: .darkAqua)
        view.enabled = enabled
        view.translucentTitlebar = translucentTitlebar
        return view
    }

    func updateNSView(_ view: MaterialView, context: Context) {
        view.enabled = enabled
        view.translucentTitlebar = translucentTitlebar
        view.configureWindow()
    }

    final class MaterialView: NSVisualEffectView {
        var enabled = true
        var translucentTitlebar: Bool? = true

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            configureWindow()
        }

        func configureWindow() {
            let desiredState: NSVisualEffectView.State = enabled ? .active : .followsWindowActiveState
            if state != desiredState { state = desiredState }
            guard let window else { return }
            let background: NSColor = enabled ? .clear : NSColor(srgbRed: 0.047, green: 0.051, blue: 0.063, alpha: 1)
            if window.isOpaque != !enabled { window.isOpaque = !enabled }
            if window.backgroundColor != background { window.backgroundColor = background }
            if let translucentTitlebar, window.titlebarAppearsTransparent != (enabled && translucentTitlebar) {
                window.titlebarAppearsTransparent = enabled && translucentTitlebar
            }
            if !window.hasShadow { window.hasShadow = true }
        }
    }
}
