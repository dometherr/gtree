import SwiftUI
import AppKit

/// Measured in the same workspace coordinates as the floating dock.
struct DockFrames: PreferenceKey, Equatable, Sendable {
    static let space = "controlDockWorkspace"
    static let defaultValue = Self()
    var title: CGRect?
    var path: CGRect?
    var cards: CGRect?
    var column: CGRect?
    var overview: CGRect?
    var compactOverview: Bool?

    /// Keep the last coherent sample while SwiftUI publishes preference updates from either layout.
    func updating(with next: Self) -> Self {
        guard let column = next.column, let overview = next.overview, let compact = next.compactOverview,
              !column.isEmpty, !overview.isEmpty, abs(column.minY - overview.minY) <= 1 else { return self }
        if !compact {
            let measuredFields = [next.title, next.path, next.cards]
            let header = overview.insetBy(dx: -1, dy: -1)
            guard measuredFields.allSatisfy({ frame in
                guard let frame else { return false }
                return !frame.isEmpty && header.contains(frame)
            }) else { return self }
        }
        return next
    }

    static func reduce(value: inout Self, nextValue: () -> Self) {
        let next = nextValue()
        value.title = next.title ?? value.title
        value.path = next.path ?? value.path
        value.cards = next.cards ?? value.cards
        value.column = next.column ?? value.column
        value.overview = next.overview ?? value.overview
        value.compactOverview = next.compactOverview ?? value.compactOverview
    }
}

extension DockFrames {
    init(_ frame: CGRect, for field: WritableKeyPath<Self, CGRect?>, compactOverview: Bool?) {
        self.init()
        self[keyPath: field] = frame
        self.compactOverview = compactOverview
    }
}

extension View {
    func measureDockFrame(_ field: WritableKeyPath<DockFrames, CGRect?>, compactOverview: Bool? = nil) -> some View {
        background {
            GeometryReader { geometry in
                Color.clear.preference(key: DockFrames.self,
                                       value: DockFrames(geometry.frame(in: .named(DockFrames.space)),
                                                         for: field, compactOverview: compactOverview))
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

/// Store the dock's center as a fraction of the available travel, so it
/// remains inside the workspace when the window is resized or reopened.
struct DockPlacement {
    private static let legacyDefaultX = 0.4692
    private static let legacyDefaultY = 0.0586

    struct Automatic {
        let center: CGPoint?
        let reservedHeight: CGFloat
    }

    static let rowSpacing: CGFloat = 9

    let workspace: CGSize
    let dock: CGSize
    private let margin: CGFloat = 8

    private var horizontalTravel: CGFloat { max(0, workspace.width - dock.width - 2 * margin) }
    private var verticalTravel: CGFloat { max(0, workspace.height - dock.height - 2 * margin) }

    func savedCenter(x: Double?, y: Double?) -> CGPoint? {
        guard let x, let y, x.isFinite, y.isFinite else { return nil }
        // Old versions wrote these fractions when resetting the dock.
        if x == Self.legacyDefaultX && y == Self.legacyDefaultY { return nil }
        return center(x: x, y: y)
    }

    func titleRowCenter(in frames: DockFrames) -> CGPoint? {
        guard frames.compactOverview != true, let title = frames.title, let cards = frames.cards, !title.isEmpty, !cards.isEmpty else { return nil }
        let band = CGRect(x: 0, y: title.midY - dock.height / 2, width: workspace.width, height: dock.height)
        guard band.minY >= margin, band.maxY <= workspace.height - margin else { return nil }
        let pathRight = frames.path.flatMap { band.intersects($0) ? $0.maxX : nil }
        let clearance: CGFloat = 12
        let left = max(title.maxX, pathRight ?? title.maxX) + clearance
        let right = min(cards.minX - clearance, workspace.width - margin)
        let minimumX = max(left, margin) + dock.width / 2
        let maximumX = right - dock.width / 2
        guard minimumX <= maximumX else { return nil }
        return CGPoint(x: min(max(workspace.width / 2, minimumX), maximumX), y: title.midY)
    }

    func automatic(in frames: DockFrames, overviewVisible: Bool) -> Automatic {
        if overviewVisible, let title = titleRowCenter(in: frames) {
            return Automatic(center: title, reservedHeight: 0)
        }

        let reservedHeight = overviewVisible ? dock.height + Self.rowSpacing : 0
        // The column and overview remain measurable across both states.
        guard let column = frames.column, !column.isEmpty else {
            return Automatic(center: nil, reservedHeight: reservedHeight)
        }

        let offset: CGFloat
        if overviewVisible {
            offset = (frames.overview?.height ?? 0) + Self.rowSpacing
        } else {
            // Float below the upper controls (including the History search)
            // when there is room. Keep the whole dock in shorter columns.
            let available = max(0, column.height - dock.height - Self.rowSpacing)
            offset = min(120, available)
        }
        let row = CGRect(x: column.minX, y: column.minY + offset, width: column.width, height: dock.height)
        return Automatic(center: fallbackCenter(in: row), reservedHeight: reservedHeight)
    }

    private func fallbackCenter(in frame: CGRect) -> CGPoint {
        let minimumX = frame.minX + dock.width / 2
        let maximumX = frame.maxX - dock.width / 2
        let x = minimumX <= maximumX ? min(max(workspace.width / 2, minimumX), maximumX) : frame.midX
        return clamped(CGPoint(x: x, y: frame.midY))
    }

    func center(x: Double, y: Double) -> CGPoint {
        CGPoint(x: workspace.width / 2 + (CGFloat(x.clampedUnit) - 0.5) * horizontalTravel,
                y: workspace.height / 2 + (CGFloat(y.clampedUnit) - 0.5) * verticalTravel)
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
    @Binding var positionX: Double?
    @Binding var positionY: Double?
    @Binding var dockSize: CGSize
    let defaultCenter: CGPoint?
    @State private var hoveringGrip = false
    @GestureState private var dragOffset = CGSize.zero
    @ViewBuilder let content: Content

    var body: some View {
        GeometryReader { geometry in
            let placement = DockPlacement(workspace: geometry.size, dock: dockSize)
            let dockOrigin = placement.savedCenter(x: positionX, y: positionY) ?? defaultCenter
            let origin = dockOrigin ?? placement.center(x: 0.5, y: 0)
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
            .position(center)
            .opacity(dockOrigin == nil ? 0 : 1)
            .allowsHitTesting(dockOrigin != nil)
            .accessibilityHidden(dockOrigin == nil)
        }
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
        .gesture(DragGesture(minimumDistance: 3, coordinateSpace: .named(DockFrames.space))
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
        .accessibilityElement(children: .ignore)
        .iconAction("Move control dock · Double-click to reset", accessibilityLabel: "Move control dock", managesCursor: false)
        .accessibilityHint("Double-click to reset the dock position")
        .accessibilityAction(named: Text("Move left")) { nudge(x: -0.1, y: 0, placement: placement, origin: origin) }
        .accessibilityAction(named: Text("Move right")) { nudge(x: 0.1, y: 0, placement: placement, origin: origin) }
        .accessibilityAction(named: Text("Move up")) { nudge(x: 0, y: -0.1, placement: placement, origin: origin) }
        .accessibilityAction(named: Text("Move down")) { nudge(x: 0, y: 0.1, placement: placement, origin: origin) }
        .accessibilityAction(named: Text("Reset position"), resetPosition)
    }

    private func resetPosition() {
        withAnimation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.78)) {
            positionX = nil
            positionY = nil
        }
    }

    private func nudge(x: Double, y: Double, placement: DockPlacement, origin: CGPoint) {
        let position = placement.fractions(at: origin)
        positionX = (Double(position.x) + x).clampedUnit
        positionY = (Double(position.y) + y).clampedUnit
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
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(LinearGradient(colors: [Theme.accent.opacity(0.18), Theme.accent.opacity(0.065)],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                        .opacity(active && enabled ? 1 : 0)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(InteractiveStyle(radius: 12, animatedControl: true))
        .animation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.78), value: active)
        .iconAction(label)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}
