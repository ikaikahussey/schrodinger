import SwiftUI

// Moving into and out of a Console tile (geometry: Shared/ConsoleDepth.swift). Two levels are on screen during a
// zoom: the outer one, scaled up so that the tile being entered grows to fill the page, and the inner one, scaled
// down so that it starts exactly over that tile. They move as one, and the inner one takes over on the way: titles
// come in on what were plain pieces, and a level more shows inside each. Zooming out is the same, run backwards.

/// What each level on screen does in the zoom that is running. A plain reference (not observed): the transition reads
/// it when it runs, so the level being removed gets the current zoom, not the one it was drawn with.
@MainActor final class ConsoleCamera {
    struct Move: Equatable {
        /// This level is the inner one (the page of the item zoomed into, or out of).
        var inner: Bool
        /// The inner level's page, in its own place, and where it sits on the outer level.
        var near: CGRect
        var far: CGRect
    }
    private var moves: [UUID?: Move] = [:]

    func move(for level: UUID?) -> Move? { moves[level] }

    /// A zoom between `outer` and `inner` (either way). No frames: the levels only cross-fade.
    func set(outer: UUID?, inner: UUID?, near: CGRect, far: CGRect?) {
        guard let far, far.width > 0, far.height > 0, near.width > 0, near.height > 0 else { fade(outer, inner); return }
        moves[outer] = Move(inner: false, near: near, far: far)
        moves[inner] = Move(inner: true, near: near, far: far)
    }
    func fade(_ a: UUID?, _ b: UUID?) {
        moves[a] = nil
        moves[b] = nil
    }
}

struct ConsoleZoomTransition: Transition {
    let camera: ConsoleCamera
    let level: UUID?

    func body(content: Content, phase: TransitionPhase) -> some View {
        content.modifier(ConsoleZoomEffect(away: phase.isIdentity ? 0 : 1, move: camera.move(for: level)))
    }
}

/// One level, `away` of the way from its own place (0) to the other end of the zoom (1).
struct ConsoleZoomEffect: ViewModifier, Animatable {
    var away: CGFloat
    var move: ConsoleCamera.Move?

    nonisolated var animatableData: CGFloat {
        get { away }
        set { away = newValue }
    }

    func body(content: Content) -> some View {
        let p = Self.placement(away: away, move: move)
        content
            .scaleEffect(x: p.scale.width, y: p.scale.height, anchor: .topLeading)
            .offset(p.offset)
            .opacity(p.opacity)
            .allowsHitTesting(away == 0)
    }

    struct Placement: Equatable {
        var scale = CGSize(width: 1, height: 1)
        var offset = CGSize.zero
        var opacity: Double = 1
    }

    /// The scale and offset that put this level where the zoom is now, and how much of it shows.
    nonisolated static func placement(away: CGFloat, move: ConsoleCamera.Move?) -> Placement {
        guard let m = move else { return Placement(opacity: Double(1 - away)) }
        let u = m.inner ? 1 - away : away   // 0: the outer level in place; 1: the inner level in place
        let now = ConsoleDepth.frame(far: m.far, near: m.near, at: u)
        let own = m.inner ? m.near : m.far
        let sx = now.width / own.width, sy = now.height / own.height
        // The inner level is on top; the outer one stays solid behind it until it has taken over.
        let shows = m.inner ? ConsoleDepth.ease(u, from: 0.05, to: 0.55) : 1 - ConsoleDepth.ease(u, from: 0.5, to: 0.95)
        return Placement(scale: CGSize(width: sx, height: sy),
                         offset: CGSize(width: now.minX - own.minX * sx, height: now.minY - own.minY * sy),
                         opacity: Double(shows))
    }
}

/// An item's page: its pieces where `ConsoleDepth.arrange` puts them, the same as in the miniature inside its tile.
struct ConsolePageLayout: Layout {
    var units: [CGRect]
    var height: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        CGSize(width: proposal.width ?? 360, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (v, unit) in zip(subviews, units) {
            let r = ConsoleDepth.place(unit, in: bounds, gutter: ConsoleDepth.gutter)
            v.place(at: r.origin, proposal: ProposedViewSize(r.size))
        }
    }
}

/// Two fingers on the grid: spread on a tile to move into it, pinch to move out. Reports the direction and where the
/// fingers started, in the grid.
struct ConsolePinch: ViewModifier {
    let pinched: (_ spread: Bool, _ at: CGPoint) -> Void

    func body(content: Content) -> some View {
        #if os(iOS)
        content.gesture(ConsolePinchGesture { scale, at in report(scale, at) })
        #else
        content.simultaneousGesture(MagnifyGesture().onEnded { v in report(v.magnification, v.startLocation) })
        #endif
    }

    private func report(_ scale: CGFloat, _ at: CGPoint) {
        if scale > 1.25 { pinched(true, at) } else if scale < 0.8 { pinched(false, at) }
    }
}

#if os(iOS)
/// A two-finger pinch that also says where it started. Runs alongside the page's own scrolling.
struct ConsolePinchGesture: UIGestureRecognizerRepresentable {
    var onEnded: (CGFloat, CGPoint) -> Void

    func makeUIGestureRecognizer(context: Context) -> UIPinchGestureRecognizer {
        let g = UIPinchGestureRecognizer()
        g.delegate = context.coordinator
        g.cancelsTouchesInView = false
        return g
    }

    func handleUIGestureRecognizerAction(_ g: UIPinchGestureRecognizer, context: Context) {
        switch g.state {
        case .began: context.coordinator.start = context.converter.localLocation
        case .ended: onEnded(g.scale, context.coordinator.start)
        default: break
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var start: CGPoint = .zero
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }
}
#endif
