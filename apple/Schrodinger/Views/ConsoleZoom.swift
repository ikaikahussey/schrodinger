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

/// A level in rows: its pieces where `ConsoleDepth.page` puts them, the same as in the miniature inside an item's tile.
struct ConsolePageLayout: Layout {
    var units: [CGRect]
    var height: CGFloat
    var gutter: CGFloat = ConsoleDepth.gutter

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        CGSize(width: proposal.width ?? 360, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (v, unit) in zip(subviews, units) {
            let r = ConsoleDepth.place(unit, in: bounds, gutter: gutter)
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

// MARK: - The path

/// The path in the header of the grid: the whole outline (the app's icon), then each item above the one on screen.
/// Tap one to move up to it, or drop a tile on it. The item on screen is not a step: its card sits under the path.
/// (Moving down is tapping a tile.)
struct ConsolePath: View {
    struct Step: Identifiable, Equatable {
        let id: UUID
        let title: String
        var done = false
        var color = Color.ink
    }
    let steps: [Step]
    /// The page's left margin, which the logo's block runs through to the edge of the screen.
    var margin: CGFloat = 0
    let go: (UUID?) -> Void
    /// The step a dragged tile would go to if let go now: ringed, a little bigger.
    var target: PathDrop? = nil
    /// Reports where each step is, in `space`.
    var placed: (PathDrop, CGRect) -> Void = { _, _ in }
    /// The coordinate space of the path and the grid under it.
    nonisolated static let space = "consoleGrid"

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            logo
            WrapLayout(spacing: 6) {
                ForEach(steps) { step in
                    let name = step.title.isEmpty ? "Untitled" : step.title
                    crumb(id: step.id, fill: step.color, label: name) {
                        HStack(spacing: 5) {
                            Image(systemName: "chevron.right").font(.system(size: 9, weight: .heavy)).opacity(0.6)
                            Text(name).strikethrough(step.done).lineLimit(1).truncationMode(.tail)
                        }
                    }
                }
            }
            .padding(.top, (Self.logoHeight - Self.stepHeight) / 2)   // the first line is level with the logo
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Path")
    }

    private static let logoHeight: CGFloat = 44
    private static let stepHeight: CGFloat = 34
    /// How far the logo's block is drawn past the left of the page: beyond the edge of the screen, whatever safe area
    /// there is, and also while the block shrinks a little under a finger.
    private static let bleed: CGFloat = 200

    /// The whole outline: the cat on a block of color like the nav's (`navBlock`), the other way around. Its left side
    /// runs off the screen and its right corners are rounded.
    private var logo: some View {
        let shape = UnevenRoundedRectangle(bottomTrailingRadius: TileNest.tileRadius, topTrailingRadius: TileNest.tileRadius)
        return Button { go(nil) } label: {
            CatLogo().frame(width: 26, height: 26)
                .padding(.leading, margin).padding(.trailing, 14)
                .frame(height: Self.logoHeight)
                .background {
                    shape.fill(Color.canvas).overlay { shape.fill(Color.ink.opacity(0.1)) }
                        .padding(.leading, -Self.bleed)
                }
                .onPageColor()
                .contentShape(Rectangle())
        }
        .buttonStyle(ConsoleTileButtonStyle())
        .help("Up to Whole outline")
        .accessibilityLabel("Whole outline")
        .accessibilityHint("Moves up to it")
        .overlay {
            if target == .top {
                shape.strokeBorder(Color.ink, lineWidth: 3).padding(.leading, -Self.bleed).allowsHitTesting(false)
            }
        }
        .scaleEffect(target == .top ? 1.12 : 1, anchor: .leading)
        .animation(TileMotion.lift, value: target == .top)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { placed(.top, $0) }
    }

    /// One step, tinted in its item's color.
    private func crumb<Label: View>(id: UUID, fill: Color, label: String, @ViewBuilder content: () -> Label) -> some View {
        let spot = PathDrop.item(id)
        let shape = Capsule()
        return Button { go(id) } label: {
            content()
                .font(PanelPalette.label(.subheadline))
                .foregroundStyle(Color.ink)
                .padding(.horizontal, 12)
                .frame(minWidth: 40, minHeight: Self.stepHeight)
                // On the page color, whatever the screen's color is behind the path.
                .background { shape.fill(fill.opacity(0.4)).background(Color.canvas, in: shape) }
                .onPageColor()
                .contentShape(shape)
        }
        .buttonStyle(ConsoleTileButtonStyle())
        .help("Up to " + label)
        .accessibilityLabel(label)
        .accessibilityHint("Moves up to it")
        .overlay { if target == spot { shape.strokeBorder(Color.ink, lineWidth: 3).allowsHitTesting(false) } }
        .scaleEffect(target == spot ? 1.12 : 1)
        .animation(TileMotion.lift, value: target == spot)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { placed(spot, $0) }
    }
}

/// Views side by side, going on to a new line when the width runs out. (Not a sideways scroll: a sideways swipe on
/// the page goes up a level.)
struct WrapLayout: Layout {
    var spacing: CGFloat = 6

    /// Where views of these sizes go in `width`, and the size they take together.
    static func arrange(_ sizes: [CGSize], width: CGFloat, spacing: CGFloat) -> (origins: [CGPoint], size: CGSize) {
        var origins: [CGPoint] = []
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        for s in sizes {
            if x > 0 && x + s.width > width { x = 0; y += line + spacing; line = 0 }
            origins.append(CGPoint(x: x, y: y))
            widest = max(widest, x + s.width)
            x += s.width + spacing
            line = max(line, s.height)
        }
        return (origins, CGSize(width: widest, height: y + line))
    }

    /// Each view at its own size, but never wider than a line.
    private func measure(_ subviews: Subviews, width: CGFloat) -> [CGSize] {
        subviews.map {
            let s = $0.sizeThatFits(.unspecified)
            return s.width > width ? $0.sizeThatFits(ProposedViewSize(width: width, height: nil)) : s
        }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        return Self.arrange(measure(subviews, width: width), width: width, spacing: spacing).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let sizes = measure(subviews, width: bounds.width)
        let origins = Self.arrange(sizes, width: bounds.width, spacing: spacing).origins
        for (i, v) in subviews.enumerated() {
            v.place(at: CGPoint(x: bounds.minX + origins[i].x, y: bounds.minY + origins[i].y), proposal: ProposedViewSize(sizes[i]))
        }
    }
}
