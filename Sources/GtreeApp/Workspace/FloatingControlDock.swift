import SwiftUI
import AppKit

/// Store the dock's center as a fraction of the available travel, so it
/// remains inside the workspace when the window is resized or reopened.
struct DockPlacement {
    static let defaultX = 0.4692
    static let defaultY = 0.0586

    let workspace: CGSize
    let dock: CGSize
    private let margin: CGFloat = 8

    private var horizontalTravel: CGFloat { max(0, workspace.width - dock.width - 2 * margin) }
    private var verticalTravel: CGFloat { max(0, workspace.height - dock.height - 2 * margin) }

    func center(x: Double, y: Double) -> CGPoint {
        CGPoint(x: workspace.width / 2 + (CGFloat(x.clampedUnit) - 0.5) * horizontalTravel,
                y: workspace.height / 2 + (CGFloat(y.clampedUnit) - 0.5) * verticalTravel)
    }

    func frame(x: Double, y: Double) -> CGRect {
        let point = center(x: x, y: y)
        return CGRect(x: point.x - dock.width / 2, y: point.y - dock.height / 2,
                      width: dock.width, height: dock.height)
    }

    /// Leave only the clearance needed when the dock covers a panel header.
    static func headerClearance(header: CGRect, dock: CGRect) -> CGFloat {
        guard !header.isEmpty, !dock.isEmpty else { return 0 }
        let clearance = dock.insetBy(dx: -8, dy: -8)
        guard header.intersects(clearance) else { return 0 }
        return max(0, clearance.maxY - header.minY)
    }

    func fractions(at point: CGPoint) -> CGPoint {
        CGPoint(x: fraction(point.x, midpoint: workspace.width / 2, travel: horizontalTravel),
                y: fraction(point.y, midpoint: workspace.height / 2, travel: verticalTravel))
    }

    func clamped(_ point: CGPoint) -> CGPoint {
        let fractions = fractions(at: point)
        return center(x: Double(fractions.x), y: Double(fractions.y))
    }

    private func fraction(_ coordinate: CGFloat, midpoint: CGFloat, travel: CGFloat) -> CGFloat {
        guard travel > 0 else { return 0.5 }
        return min(1, max(0, (coordinate - midpoint) / travel + 0.5))
    }
}

private extension Double {
    var clampedUnit: Double { isFinite ? min(1, max(0, self)) : 0.5 }
}

/// A single in-window floating palette. Only the grip initiates a drag, so
/// clicking a Git action can never be confused with repositioning the dock.
struct FloatingControlDock<Content: View>: View {
    @Environment(\.translucentWorkspace) private var translucent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("controlDockX") private var positionX = DockPlacement.defaultX
    @AppStorage("controlDockY") private var positionY = DockPlacement.defaultY
    @State private var dockSize = CGSize(width: 454, height: 46)
    @State private var hoveringGrip = false
    @GestureState private var dragOffset = CGSize.zero
    var onPositionChange: (CGRect) -> Void = { _ in }
    @ViewBuilder let content: Content

    var body: some View {
        GeometryReader { geometry in
            let placement = DockPlacement(workspace: geometry.size, dock: dockSize)
            let origin = placement.center(x: positionX, y: positionY)
            let workspaceOrigin = geometry.frame(in: .named("workspaceDockLayout")).origin
            let settledFrame = placement.frame(x: positionX, y: positionY)
                .offsetBy(dx: workspaceOrigin.x, dy: workspaceOrigin.y)
            let center = placement.clamped(CGPoint(x: origin.x + dragOffset.width, y: origin.y + dragOffset.height))
            let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
            HStack(spacing: 3) {
                grip(placement: placement, origin: origin)
                Rectangle().fill(Theme.muted.opacity(0.2)).frame(width: 1, height: 20).padding(.horizontal, 3)
                content
            }
            .padding(7)
            .background {
                if translucent { shape.fill(.ultraThinMaterial).opacity(0.10) }
                shape.fill(Theme.panelRaised.opacity(translucent ? 0.30 : 1))
            }
            .shadow(color: .black.opacity(translucent ? 0.14 : 0.26), radius: 8, y: 3)
            .fixedSize()
            .onGeometryChange(for: CGSize.self) { $0.size } action: { dockSize = $0 }
            .onChange(of: settledFrame, initial: true) { _, frame in onPositionChange(frame) }
            .position(center)
        }
        .coordinateSpace(name: "controlDockWorkspace")
    }

    private func grip(placement: DockPlacement, origin: CGPoint) -> some View {
        VStack(spacing: 3) {
            ForEach(0..<3) { _ in
                HStack(spacing: 3) {
                    Circle().frame(width: 3, height: 3)
                    Circle().frame(width: 3, height: 3)
                }
            }
        }
        .foregroundStyle(hoveringGrip || dragOffset != .zero ? Theme.accent : Theme.muted)
        .frame(width: 24, height: 32)
        .contentShape(Rectangle())
        .onHover { inside in
            hoveringGrip = inside
            (inside ? NSCursor.openHand : NSCursor.arrow).set()
        }
        .onDisappear { if hoveringGrip { NSCursor.arrow.set() } }
        .gesture(DragGesture(minimumDistance: 3, coordinateSpace: .named("controlDockWorkspace"))
            .updating($dragOffset) { value, state, transaction in
                transaction.animation = nil
                state = value.translation
            }
            .onChanged { _ in NSCursor.closedHand.set() }
            .onEnded { value in
                let position = placement.fractions(at: CGPoint(x: origin.x + value.translation.width,
                                                               y: origin.y + value.translation.height))
                positionX = Double(position.x)
                positionY = Double(position.y)
                (hoveringGrip ? NSCursor.openHand : NSCursor.arrow).set()
            })
        .simultaneousGesture(TapGesture(count: 2).onEnded { resetPosition() })
        .contextMenu { Button("Reset dock position", action: resetPosition) }
        .help("Drag to move · double-click to reset")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Move control dock")
        .accessibilityHint("Double-click to reset the dock position")
        .accessibilityAction(named: Text("Move left")) { nudge(x: -0.1, y: 0) }
        .accessibilityAction(named: Text("Move right")) { nudge(x: 0.1, y: 0) }
        .accessibilityAction(named: Text("Move up")) { nudge(x: 0, y: -0.1) }
        .accessibilityAction(named: Text("Move down")) { nudge(x: 0, y: 0.1) }
        .accessibilityAction(named: Text("Reset position"), resetPosition)
    }

    private func resetPosition() {
        withAnimation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.78)) {
            positionX = DockPlacement.defaultX
            positionY = DockPlacement.defaultY
        }
    }

    private func nudge(x: Double, y: Double) {
        positionX = (positionX + x).clampedUnit
        positionY = (positionY + y).clampedUnit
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
