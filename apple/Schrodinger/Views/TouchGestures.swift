#if os(iOS)
import SwiftUI
import UIKit

// UIKit gesture recognizers for the outline on iPhone/iPad.
//
// SwiftUI DragGestures attached to a ScrollView or to its rows (even with .simultaneousGesture) stop the
// ScrollView from scrolling on iOS 18 and later. These recognizers only claim the touches they are for and
// always allow the scroll view's own pan to run alongside them, so vertical swipes keep scrolling the list.

/// A sideways pan: begins only when the finger moves mostly horizontally, so vertical swipes stay with the list.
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
    var onChanged: (CGSize) -> Void
    var onEnded: (CGSize, CGFloat) -> Void

    func makeUIGestureRecognizer(context: Context) -> UIScreenEdgePanGestureRecognizer {
        let g = UIScreenEdgePanGestureRecognizer()
        g.edges = .left
        g.delegate = context.coordinator
        g.cancelsTouchesInView = false
        return g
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
/// pointer (an iPad's trackpad or mouse) always drags; a finger only when `touch` is true (the Move switch is on).
/// While it runs the page doesn't scroll under it. `first`: the drags of the views around it wait for this one.
/// Reports the movement since it began, and on end whether it was cancelled.
struct TilePanGesture: UIGestureRecognizerRepresentable {
    var touch: Bool
    var first = false
    var onBegan: () -> Void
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
        case .began: onBegan(); onChanged(CGSize(width: t.x, height: t.y))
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
#endif
