import SwiftUI

/// Where the outline has been zoomed, for Back and Forward (on the Mac: the arrow buttons in the window's toolbar,
/// ⌘← and ⌘→, ⌘[ and ⌘]). Each zoom records where it came from; Back returns there and Forward undoes the Back.
/// A new zoom after going back drops what was ahead, as in a browser. nil is the whole outline. Items deleted since
/// are skipped.
struct ZoomHistory: Equatable {
    private(set) var back: [UUID?] = []
    private(set) var forward: [UUID?] = []
    /// The most places remembered.
    static let limit = 100

    var canGoBack: Bool { !back.isEmpty }
    var canGoForward: Bool { !forward.isEmpty }

    /// A zoom from `from` to `to` (not by Back or Forward).
    mutating func visit(from: UUID?, to: UUID?) {
        guard from != to else { return }
        back.append(from)
        if back.count > Self.limit { back.removeFirst(back.count - Self.limit) }
        forward.removeAll()
    }

    /// Where Back goes from `current`, skipping items that no longer exist. `.none`: nowhere to go.
    mutating func goBack(from current: UUID?, exists: (UUID) -> Bool) -> UUID?? {
        while let place = back.popLast() {
            if place == nil || exists(place!) { forward.append(current); return .some(place) }
        }
        return .none
    }

    /// Where Forward goes from `current`, skipping items that no longer exist. `.none`: nowhere to go.
    mutating func goForward(from current: UUID?, exists: (UUID) -> Bool) -> UUID?? {
        while let place = forward.popLast() {
            if place == nil || exists(place!) { back.append(current); return .some(place) }
        }
        return .none
    }
}

#if os(macOS)
/// The Mac window's Back and Forward: arrow buttons at the left of the toolbar, and ⌘← / ⌘→ (also ⌘[ / ⌘]).
/// The keys are off while text is being typed, where ⌘← and ⌘→ move to the start and end of the line.
struct HistoryNavigation: ViewModifier {
    let canGoBack: Bool
    let canGoForward: Bool
    let typing: Bool
    let back: () -> Void
    let forward: () -> Void

    func body(content: Content) -> some View {
        content
            .toolbar {
                ToolbarItemGroup(placement: .navigation) {
                    Button(action: back) { Label("Back", systemImage: "chevron.left") }
                        .disabled(!canGoBack)
                        .help("Back (\u{2318}\u{2190})")
                    Button(action: forward) { Label("Forward", systemImage: "chevron.right") }
                        .disabled(!canGoForward)
                        .help("Forward (\u{2318}\u{2192})")
                }
            }
            .background { keys }
    }

    private var keys: some View {
        ZStack {
            key("Back", .leftArrow, back, enabled: canGoBack)
            key("Back", "[", back, enabled: canGoBack)
            key("Forward", .rightArrow, forward, enabled: canGoForward)
            key("Forward", "]", forward, enabled: canGoForward)
        }
        .opacity(0)
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)
    }

    private func key(_ title: String, _ k: KeyEquivalent, _ action: @escaping () -> Void, enabled: Bool) -> some View {
        Button(title, action: action)
            .keyboardShortcut(k, modifiers: .command)
            .disabled(!enabled || typing)
    }
}
#endif
