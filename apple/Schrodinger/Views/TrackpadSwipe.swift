import SwiftUI
#if os(macOS)
import AppKit
#endif

/// A two-finger trackpad swipe on the Mac, read from the scroll events of one gesture: a long, level swipe left
/// (by the fingers, whatever the natural-scrolling setting) goes up one level, as the swipe left does on iPhone/iPad.
/// Fires at most once per gesture; the momentum after the fingers lift is ignored.
struct TrackpadSwipeTracker: Equatable {
    enum Phase { case began, changed, ended }
    /// How far the fingers must travel to the left, in points of scroll.
    static let distance: CGFloat = 90
    private(set) var dx: CGFloat = 0
    private(set) var dy: CGFloat = 0
    private(set) var fired = false

    /// Feeds one scroll event. `dx`/`dy` are the fingers' movement (left and up negative). True: go up a level now.
    mutating func feed(_ phase: Phase, dx: CGFloat, dy: CGFloat) -> Bool {
        switch phase {
        case .began:
            self = TrackpadSwipeTracker()
            self.dx = dx; self.dy = dy
        case .changed:
            self.dx += dx; self.dy += dy
        case .ended:
            self = TrackpadSwipeTracker()
            return false
        }
        guard !fired, Self.isUp(dx: self.dx, dy: self.dy) else { return false }
        fired = true
        return true
    }

    /// Far enough left and mostly level.
    static func isUp(dx: CGFloat, dy: CGFloat) -> Bool {
        let left = -dx
        return left > distance && abs(dy) < left * 0.5
    }
}

#if os(macOS)
/// Watches the window's scroll events for `TrackpadSwipeTracker`'s swipe. The events still reach the views under
/// the pointer (scrolling is not taken over); only trackpad gestures (precise deltas, with phases) count.
struct TrackpadSwipeUp: ViewModifier {
    let enabled: Bool
    let up: () -> Void

    func body(content: Content) -> some View {
        content.background(TrackpadSwipeMonitor(enabled: enabled, up: up).frame(width: 0, height: 0).accessibilityHidden(true))
    }
}

private struct TrackpadSwipeMonitor: NSViewRepresentable {
    let enabled: Bool
    let up: () -> Void

    func makeNSView(context: Context) -> MonitorView { MonitorView() }
    func updateNSView(_ v: MonitorView, context: Context) { v.enabled = enabled; v.up = up }
    static func dismantleNSView(_ v: MonitorView, coordinator: ()) { v.stop() }

    final class MonitorView: NSView {
        var enabled = false
        var up: () -> Void = {}
        private var tracker = TrackpadSwipeTracker()
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] e in
                // Local monitors run on the main thread.
                MainActor.assumeIsolated { self?.handle(e) }
                return e
            }
        }
        func stop() { if let m = monitor { NSEvent.removeMonitor(m); monitor = nil } }

        private func handle(_ e: NSEvent) {
            guard e.window === window, e.hasPreciseScrollingDeltas, e.momentumPhase.isEmpty else { return }
            let phase: TrackpadSwipeTracker.Phase
            if e.phase.contains(.began) { phase = .began }
            else if e.phase.contains(.changed) { phase = .changed }
            else if e.phase.contains(.ended) || e.phase.contains(.cancelled) { phase = .ended }
            else { return }
            // With natural scrolling the deltas follow the fingers; without it they are turned over.
            let s: CGFloat = e.isDirectionInvertedFromDevice ? 1 : -1
            if tracker.feed(phase, dx: e.scrollingDeltaX * s, dy: e.scrollingDeltaY * s), enabled { up() }
        }
    }
}
#endif
