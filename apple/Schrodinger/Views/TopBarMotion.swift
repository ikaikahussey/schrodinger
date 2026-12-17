import SwiftUI

// How the bar along the bottom moves when it is put away and brought back (see OutlineView's `bottomBarHidden`):
// - it follows a finger dragging it down, fading as it goes, and springs back if let go early;
// - put away, it leaves on a quick spring; brought back, it comes in on a spring that overshoots a little and settles;
// - the grip stretches under a finger pulling it, like something being drawn out.
// With Reduce Motion on, all of it is a plain fade.
// The pull is tracked in these small views, not in the outline, so a drag does not redraw the outline.
// (The nav used to be split between a bar at the top and this one; it is now one nav, in this bar's right corner.)

/// The numbers behind the movement. Pure, so they can be tested.
enum TopBarMotion {
    /// How far the bar lifts for a finger that has moved `pull` points (negative = up). It never moves down, and
    /// trails the finger a little past the first stretch.
    static func offset(pull: CGFloat) -> CGFloat {
        let up = min(0, pull)
        return up > -40 ? up : -40 + (up + 40) * 0.5
    }
    /// The bar fades as it is dragged up: to 0.35 by 100 points, never less.
    static func opacity(pull: CGFloat) -> Double {
        1 - 0.65 * Double(min(1, max(0, -pull) / 100))
    }
    /// How far the grip is stretched, 0 to 1, for a finger that has pulled it down `pull` points.
    static func stretch(pull: CGFloat) -> CGFloat { min(1, max(0, pull) / 48) }

    /// The spring for hiding (quick, no bounce) and for bringing the bar back (it overshoots and settles).
    static func animation(hiding: Bool, reduceMotion: Bool) -> Animation {
        if reduceMotion { return .easeOut(duration: 0.15) }
        return hiding ? .smooth(duration: 0.32) : .bouncy(duration: 0.5, extraBounce: 0.24)
    }
    /// What a let-go bar or grip springs back on.
    static var release: Transaction { Transaction(animation: .bouncy(duration: 0.42, extraBounce: 0.22)) }
}

/// On the bottom bar's row of tabs: it follows a finger dragging it down, and a clear downward swipe puts the bar away.
struct BottomBarPull: ViewModifier {
    var enabled = true
    let onDismiss: () -> Void
    @GestureState(resetTransaction: TopBarMotion.release) private var pull: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .offset(y: reduceMotion ? 0 : -TopBarMotion.offset(pull: -pull))
            .opacity(TopBarMotion.opacity(pull: -pull))
            .simultaneousGesture(
                DragGesture(minimumDistance: 12)
                    .updating($pull) { v, state, _ in
                        // Only a drag that is more down than sideways moves the row.
                        state = abs(v.translation.height) > abs(v.translation.width) ? max(0, v.translation.height) : 0
                    }
                    .onEnded { v in
                        if OutlineView.isBottomBarDismissSwipe(dx: v.translation.width, dy: v.translation.height) { onDismiss() }
                    },
                isEnabled: enabled
            )
    }
}

/// The two-ridge grip of the bottom bar, always there and always its top edge: a strip the whole width of the screen,
/// over the bar's row while the bar shows, and in the bar's place, at the bottom edge, once it is put away. Tap it to
/// put the bar away or bring it back (or press Option-Command-B); it can also be pulled down to put the bar away and
/// up to bring it back. The ridges stretch under the finger as they are pulled. The strip is solid and takes every
/// touch on it, so a finger reaching for it never lands on the outline behind (where a held drag moves an item).
struct BottomBarGrip: View {
    /// The row is put away.
    var hidden = true
    let onToggle: () -> Void
    @GestureState(resetTransaction: TopBarMotion.release) private var pull: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// How tall the strip is: slim once the bar is put away, a comfortable target while it shows.
    nonisolated static func height(hidden: Bool) -> CGFloat { hidden ? 18 : 28 }

    var body: some View {
        let s = reduceMotion ? 0 : TopBarMotion.stretch(pull: pull)
        Button(action: onToggle) {
            RidgedGrip()
                .scaleEffect(x: 1 + s * 0.6, y: 1 + s * 1.6, anchor: hidden ? .bottom : .top)
                .offset(y: hidden ? -s * 5 : s * 5)
                // The whole width, put away or showing: slim at the bottom edge, taller (an easy target) as the
                // top of the bar, with a hairline where the bar begins.
                .frame(maxWidth: .infinity).frame(height: BottomBarGrip.height(hidden: hidden))
                .background(Color.canvas)
                .overlay(alignment: .top) { Rectangle().fill(Color.ink.opacity(hidden ? 0 : 0.12)).frame(height: 1) }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .simultaneousGesture(
            DragGesture(minimumDistance: 6)
                .updating($pull) { v, state, _ in state = max(0, hidden ? -v.translation.height : v.translation.height) }
                .onEnded { v in
                    let far = hidden ? v.translation.height < -12 : v.translation.height > 12
                    if far { onToggle() }
                }
        )
        .keyboardShortcut("b", modifiers: [.command, .option])
        .help(hidden ? "Show the bottom bar (\u{2325}\u{2318}B)" : "Hide the bottom bar (\u{2325}\u{2318}B)")
        .accessibilityLabel(hidden ? "Show bottom bar" : "Hide bottom bar")
        .frame(maxWidth: .infinity)
    }
}
