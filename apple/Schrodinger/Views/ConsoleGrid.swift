import SwiftUI

// The Console theme's outline: the items at the current level as a grid of tiles, not a list. Tap a tile to zoom
// into its item; the item then sits at the top as its own row (to read, edit, hand to the AI) and the items under it
// are the tiles. Back out with the path in the top bar, a swipe right or a pinch, as anywhere.
// An item being typed in or open shows as a full row above the tiles, so it can be edited; a new item does too.
// Searching, filtering, History and xylophone mode show the outline as a list (they show matches at every level).

/// One item as a tile: the number of items under it at the top, its title below, and its due date when it has one.
/// Colored like the outline's marks (strength by status, darkness by holder); done items are struck through.
struct ConsoleTile: View {
    let title: String
    let count: Int
    let done: Bool
    let ai: Bool
    let due: Date?
    let fill: Color

    /// The count as the tile shows it: two digits, or a pair of dots for an item with nothing under it.
    static func countLabel(_ count: Int) -> String { count > 0 ? String(format: "%02d", count) : "\u{00B7}\u{00B7}" }
    /// The tile's shape: two corners rounded deep, two nearly square.
    static var shape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(topLeadingRadius: 22, bottomLeadingRadius: 4, bottomTrailingRadius: 22, topTrailingRadius: 4, style: .continuous)
    }

    var body: some View {
        let ink = PanelPalette.text(on: fill)
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 6) {
                Text(Self.countLabel(count)).monospacedDigit()
                Spacer(minLength: 0)
                if ai { Image(systemName: "sparkles").accessibilityHidden(true) }
                if done { Image(systemName: "checkmark").accessibilityHidden(true) }
            }
            .font(.system(.caption, design: .default, weight: .heavy).width(.condensed))
            Spacer(minLength: 0)
            Text(title.isEmpty ? "Untitled" : title)
                .font(Appearance.shared.font.font(.headline, weight: .bold))
                .strikethrough(done)
                .lineLimit(3)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            if let due {
                Text(due.formatted(.dateTime.month(.abbreviated).day()).uppercased())
                    .font(.system(.caption2, design: .default, weight: .bold).width(.condensed))
            }
        }
        .foregroundStyle(ink)
        .padding(.horizontal, 12).padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: 96, alignment: .topLeading)
        .background(fill, in: Self.shape)
        .contentShape(Self.shape)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(count > 0 ? "Opens it and shows the items under it" : "Opens it")
    }

    private var accessibilityText: String {
        var parts = [title.isEmpty ? "Untitled" : title]
        if count > 0 { parts.append("\(count) \(count == 1 ? "item" : "items") under it") }
        if done { parts.append("done") }
        if ai { parts.append("with the AI") }
        if let due { parts.append("due " + due.formatted(date: .abbreviated, time: .omitted)) }
        return parts.joined(separator: ", ")
    }
}

/// Pressing a tile: it dims and shrinks a little.
struct ConsoleTileButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.7 : 1)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
