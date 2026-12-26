#if os(iOS)
import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

// UIKit gesture recognizers for the outline on iPhone/iPad.
//
// SwiftUI DragGestures attached to a ScrollView or to its rows (even with .simultaneousGesture) stop the
// ScrollView from scrolling on iOS 18 and later. These recognizers only claim the touches they are for and
// always allow the scroll view's own pan to run alongside them, so vertical swipes keep scrolling the list.

/// A sideways pan: begins only when the finger moves mostly horizontally, so vertical swipes stay with the list.
/// Waits for the left-edge swipe (LeftEdgePanGesture) to rule itself out, so going up a level never also indents a row.
/// Reports translation while moving, and translation + horizontal velocity (points/s) when it ends.
struct HorizontalPanGesture: UIGestureRecognizerRepresentable {
    var onChanged: (CGSize) -> Void
    var onEnded: (CGSize, CGFloat) -> Void

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let g = UIPanGestureRecognizer()
        g.maximumNumberOfTouches = 1   // two fingers are a pinch (zoom), never an indent pull
        g.delegate = context.coordinator
        g.cancelsTouchesInView = false
        return g
    }

    func handleUIGestureRecognizerAction(_ g: UIPanGestureRecognizer, context: Context) {
        let t = g.translation(in: nil)
        switch g.state {
        case .changed: onChanged(CGSize(width: t.x, height: t.y))
        case .ended: onEnded(CGSize(width: t.x, height: t.y), g.velocity(in: nil).x)
        case .cancelled, .failed: onEnded(.zero, 0)
        default: break
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard let pan = g as? UIPanGestureRecognizer else { return true }
            let v = pan.velocity(in: pan.view)
            return abs(v.x) > abs(v.y) * 1.2
        }
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRequireFailureOf other: UIGestureRecognizer) -> Bool {
            other.name == LeftEdgePanGesture.name
        }
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }
}

/// Press and hold, then move: lifts an item and drags it. Moving before the hold completes fails the recognizer,
/// so that touch scrolls the list instead. Reports the finger's movement since the hold began (window coordinates).
struct HoldDragGesture: UIGestureRecognizerRepresentable {
    var minimumDuration: Double = 0.25
    var onBegan: () -> Void
    var onChanged: (CGSize) -> Void
    /// Runs on release and on cancel, so a lifted item is always put down.
    var onEnded: () -> Void

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let g = UILongPressGestureRecognizer()
        g.minimumPressDuration = minimumDuration
        g.allowableMovement = 10
        g.delegate = context.coordinator
        g.cancelsTouchesInView = false
        return g
    }

    func updateUIGestureRecognizer(_ g: UILongPressGestureRecognizer, context: Context) {
        g.minimumPressDuration = minimumDuration
    }

    func handleUIGestureRecognizerAction(_ g: UILongPressGestureRecognizer, context: Context) {
        let p = g.location(in: nil)
        switch g.state {
        case .began:
            context.coordinator.start = p
            onBegan()
        case .changed:
            let s = context.coordinator.start
            onChanged(CGSize(width: p.x - s.x, height: p.y - s.y))
        case .ended, .cancelled, .failed:
            onEnded()
        default: break
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var start: CGPoint = .zero
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }
}

/// A two-finger pinch. Reports the final scale when the fingers lift: above 1 = spread apart, below 1 = pinched in.
/// Runs alongside the list's own scrolling.
struct PinchGesture: UIGestureRecognizerRepresentable {
    var onEnded: (CGFloat) -> Void

    func makeUIGestureRecognizer(context: Context) -> UIPinchGestureRecognizer {
        let g = UIPinchGestureRecognizer()
        g.delegate = context.coordinator
        g.cancelsTouchesInView = false
        return g
    }

    func handleUIGestureRecognizerAction(_ g: UIPinchGestureRecognizer, context: Context) {
        if g.state == .ended { onEnded(g.scale) }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }
}
/// A swipe in from the left edge of the screen (the system's edge pan). Reports translation while moving, and
/// translation + horizontal velocity (points/s) when it ends; a cancelled one ends with zero.
struct LeftEdgePanGesture: UIGestureRecognizerRepresentable {
    static let name = "schrodinger.leftEdge"
    var enabled = true
    var onChanged: (CGSize) -> Void
    var onEnded: (CGSize, CGFloat) -> Void

    func makeUIGestureRecognizer(context: Context) -> UIScreenEdgePanGestureRecognizer {
        let g = UIScreenEdgePanGestureRecognizer()
        g.name = Self.name
        g.edges = .left
        g.isEnabled = enabled
        g.delegate = context.coordinator
        g.cancelsTouchesInView = false
        return g
    }

    func updateUIGestureRecognizer(_ g: UIScreenEdgePanGestureRecognizer, context: Context) {
        g.isEnabled = enabled
    }

    func handleUIGestureRecognizerAction(_ g: UIScreenEdgePanGestureRecognizer, context: Context) {
        let t = g.translation(in: nil)
        switch g.state {
        case .changed: onChanged(CGSize(width: t.x, height: t.y))
        case .ended: onEnded(CGSize(width: t.x, height: t.y), g.velocity(in: nil).x)
        case .cancelled, .failed: onEnded(.zero, 0)
        default: break
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }
}

/// A drag on a Console tile or its resize handle that starts as soon as the touch moves (no press and hold). A
/// pointer (an iPad's trackpad or mouse) always drags; a finger only when `touch` is true.
/// While it runs the page doesn't scroll under it. `first`: the drags of the views around it wait for this one.
/// Reports where on the view it began, the movement since, and on end whether it was cancelled.
struct TilePanGesture: UIGestureRecognizerRepresentable {
    var touch: Bool
    var first = false
    var onBegan: (CGPoint) -> Void
    var onChanged: (CGSize) -> Void
    var onEnded: (Bool) -> Void

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let g = UIPanGestureRecognizer()
        g.maximumNumberOfTouches = 1
        g.delegate = context.coordinator
        g.cancelsTouchesInView = true   // a drag is not also a tap on the tile
        update(g, context.coordinator)
        return g
    }

    func updateUIGestureRecognizer(_ g: UIPanGestureRecognizer, context: Context) { update(g, context.coordinator) }

    private func update(_ g: UIPanGestureRecognizer, _ c: Coordinator) {
        c.first = first
        let types: [UITouch.TouchType] = touch ? [.direct, .indirectPointer, .pencil] : [.indirectPointer]
        g.allowedTouchTypes = types.map { NSNumber(value: $0.rawValue) }
    }

    func handleUIGestureRecognizerAction(_ g: UIPanGestureRecognizer, context: Context) {
        let t = g.translation(in: nil)
        switch g.state {
        case .began:
            let p = context.converter.localLocation
            onBegan(CGPoint(x: p.x - t.x, y: p.y - t.y)); onChanged(CGSize(width: t.x, height: t.y))
        case .changed: onChanged(CGSize(width: t.x, height: t.y))
        case .ended: onEnded(false)
        case .cancelled, .failed: onEnded(true)
        default: break
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var first = false
        /// The page's scrolling waits for this drag (it never starts while a tile is being dragged); so does the
        /// tile's own drag, for the resize handle's.
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            if other.view is UIScrollView && other is UIPanGestureRecognizer { return true }
            return first && other is UIPanGestureRecognizer
        }
        /// The page's sideways swipe (up a level) still sees the touch; the outline ignores it while a tile moves.
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            !(other.view is UIScrollView) && !(other.delegate is TilePanGesture.Coordinator)
        }
    }
}

/// A finger's drag on a Console tile: press and hold a moment, then move. A quick swipe (moving before the hold)
/// scrolls the page; holding still a while longer opens the tile's menu instead. The tile's menu (and its lift
/// preview) waits for this to fail, so moving after the hold always drags rather than being taken by the menu.
/// Reports where on the tile the finger came down and the movement since, so the tile stays under it; on end, whether
/// it was cancelled.
struct TileHoldGesture: UIGestureRecognizerRepresentable {
    var onBegan: (CGPoint) -> Void
    var onChanged: (CGSize) -> Void
    var onEnded: (Bool) -> Void

    func makeUIGestureRecognizer(context: Context) -> HoldDragRecognizer {
        let g = HoldDragRecognizer()
        g.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue), NSNumber(value: UITouch.TouchType.pencil.rawValue)]
        g.delegate = context.coordinator
        g.cancelsTouchesInView = true      // a drag is not also a tap on the tile
        return g
    }

    func handleUIGestureRecognizerAction(_ g: HoldDragRecognizer, context: Context) {
        switch g.state {
        case .began:
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            let p = context.converter.localLocation
            onBegan(CGPoint(x: p.x - g.translation.width, y: p.y - g.translation.height)); onChanged(g.translation)
        case .changed: onChanged(g.translation)
        case .ended: onEnded(false)
        case .cancelled: onEnded(true)
        default: break
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        /// The page's scrolling and the tile's menu (a press of its own) wait for this to fail: a quick swipe fails
        /// it at once, holding still fails it at `HoldDragRecognizer.menuAfter`.
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            if other.delegate is TilePanGesture.Coordinator || other.delegate is Coordinator { return false }
            if other.view is UIScrollView && other is UIPanGestureRecognizer { return true }
            if other is UILongPressGestureRecognizer { return true }
            let name = String(describing: type(of: other))
            return name.contains("ContextMenu") || name.contains("Preview") || name.contains("LongPress")
        }
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            !(other.view is UIScrollView) && !(other.delegate is TilePanGesture.Coordinator) && !(other.delegate is Coordinator)
        }
    }
}

/// Press and hold `hold`, then move `slop`: begins. Moving more than `swipe` before the hold, lifting the finger,
/// or holding still until `menuAfter` without moving: fails (so the scroll, the tap or the menu goes ahead).
final class HoldDragRecognizer: UIGestureRecognizer {
    static let hold: TimeInterval = 0.2
    static let menuAfter: TimeInterval = 0.6
    static let slop: CGFloat = 5
    static let swipe: CGFloat = 10

    private var start = CGPoint.zero
    private var armed = false
    private var timers: [Timer] = []
    /// The movement since the finger came down.
    private(set) var translation = CGSize.zero

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard touches.count == 1, let t = touches.first, state == .possible, timers.isEmpty else {
            if state == .possible { state = .failed }
            return
        }
        start = t.location(in: nil)
        armed = false
        timers = [
            Timer.scheduledTimer(withTimeInterval: Self.hold, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { if self?.state == .possible { self?.armed = true } }
            },
            Timer.scheduledTimer(withTimeInterval: Self.menuAfter, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { if self?.state == .possible { self?.state = .failed } }
            },
        ]
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let t = touches.first else { return }
        let p = t.location(in: nil)
        translation = CGSize(width: p.x - start.x, height: p.y - start.y)
        let d = hypot(translation.width, translation.height)
        switch state {
        case .possible:
            if !armed { if d > Self.swipe { state = .failed } }
            else if d >= Self.slop { stopTimers(); state = .began }
        case .began, .changed:
            state = .changed
        default: break
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        state = (state == .began || state == .changed) ? .ended : .failed
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        state = (state == .began || state == .changed) ? .cancelled : .failed
    }

    override func reset() {
        super.reset()
        stopTimers()
        armed = false
        translation = .zero
    }

    private func stopTimers() {
        timers.forEach { $0.invalidate() }
        timers = []
    }
}
#endif
