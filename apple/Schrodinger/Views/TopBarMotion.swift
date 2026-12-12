import SwiftUI

// How the top bar moves when it is hidden and brought back (see OutlineView's `topBarHidden`):
// - it follows a finger dragging it up, fading as it goes, and springs back if let go early;
// - hidden, it lifts off: up, squashed toward the top edge, blurred and faded; the grip grows out of the top edge;
// - brought back, it drops in the same way reversed, on a spring that overshoots a little and settles;
// - the grip stretches under a finger pulling it down, like something being drawn out.
// With Reduce Motion on, all of it is a plain fade.
// The pull is tracked in these small views, not in the outline, so a drag does not redraw the outline.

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

/// The bar leaving and arriving: lifted, squashed toward the top edge, blurred and faded.
struct TopBarTransition: Transition {
    func body(content: Content, phase: TransitionPhase) -> some View {
        content
            .scaleEffect(x: phase.isIdentity ? 1 : 0.96, y: phase.isIdentity ? 1 : 0.5, anchor: .top)
            .offset(y: phase.isIdentity ? 0 : -56)
            .blur(radius: phase.isIdentity ? 0 : 5)
            .opacity(phase.isIdentity ? 1 : 0)
    }
}

/// On the top bar: it follows a finger dragging it up, and a clear upward swipe dismisses it.
struct TopBarPull: ViewModifier {
    let onDismiss: () -> Void
    @GestureState(resetTransaction: TopBarMotion.release) private var pull: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .offset(y: reduceMotion ? 0 : TopBarMotion.offset(pull: pull))
            .opacity(TopBarMotion.opacity(pull: pull))
            .simultaneousGesture(
                DragGesture(minimumDistance: 12)
                    .updating($pull) { v, state, _ in
                        // Only a drag that is more up than sideways moves the bar (a sideways one is for its buttons).
                        state = abs(v.translation.height) > abs(v.translation.width) ? min(0, v.translation.height) : 0
                    }
                    .onEnded { v in
                        if OutlineView.isBarDismissSwipe(dx: v.translation.width, dy: v.translation.height) { onDismiss() }
                    }
            )
    }
}

/// The two-ridge grip of the top bar, always there: under the bar while it shows, and in its place, as a slim strip
/// at the top edge, once it is hidden. Tap it to hide the bar or bring it back (or press Option-Command-T); it can
/// also be pulled up to hide the bar and down to bring it back. The ridges stretch under the finger as they are
/// pulled.
struct TopBarGrip: View {
    /// The bar is hidden.
    var hidden = true
    let onToggle: () -> Void
    @GestureState(resetTransaction: TopBarMotion.release) private var pull: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let s = reduceMotion ? 0 : TopBarMotion.stretch(pull: pull)
        Button(action: onToggle) {
            RidgedGrip()
                .scaleEffect(x: 1 + s * 0.6, y: 1 + s * 1.6, anchor: hidden ? .top : .bottom)
                .offset(y: hidden ? s * 5 : -s * 5)
                // Hidden: the whole width of the top edge. Showing: a small pill under the bar.
                .frame(maxWidth: hidden ? .infinity : 120).frame(height: hidden ? 18 : 20)
                .background {
                    if hidden { Color.canvas } else { Capsule().fill(Color.canvas.opacity(0.92)).padding(.horizontal, 26).padding(.vertical, 1) }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .simultaneousGesture(
            DragGesture(minimumDistance: 6)
                .updating($pull) { v, state, _ in state = max(0, hidden ? v.translation.height : -v.translation.height) }
                .onEnded { v in
                    let far = hidden ? v.translation.height > 12 : v.translation.height < -12
                    if far { onToggle() }
                }
        )
        .keyboardShortcut("t", modifiers: [.command, .option])
        .help(hidden ? "Show the top bar (\u{2325}\u{2318}T)" : "Hide the top bar (\u{2325}\u{2318}T)")
        .accessibilityLabel(hidden ? "Show top bar" : "Hide top bar")
        .frame(maxWidth: .infinity)
    }
}

/// On the bottom bar's row (the calendar and review tabs, the corner buttons, the space between them): it follows a
/// finger dragging it down, and a clear downward swipe puts the bar away. The top bar's movement, turned over.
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
