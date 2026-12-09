import SwiftUI

// The Console theme's outline: the items at the current level as a grid of tiles, not a list. Tap a tile to zoom
// into its item; the item then sits at the top as its own row (to read, edit, hand to the AI) and the items under it
// are the tiles. Back out with the path in the top bar, a swipe right or a pinch, as anywhere.
// An item being typed in or open shows as a full row above the tiles, so it can be edited; a new item does too.
// Searching, filtering, History and xylophone mode show the outline as a list (they show matches at every level).
// A tile's size follows the number of items under it (TileMosaic, below).

/// One item as a tile: the number of items under it at the top, its title below, and its due date when it has one.
/// Colored like the outline's marks (strength by status, darkness by holder); done items are struck through.
struct ConsoleTile: View {
    let title: String
    let count: Int
    let done: Bool
    let ai: Bool
    let due: Date?
    let fill: Color
    /// How many cells across the tile covers (see `TileMosaic`): a bigger tile has a bigger title.
    var span = 1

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
            .font(.system(span >= 2 ? .title3 : .caption, design: .default, weight: .heavy).width(.condensed))
            Spacer(minLength: 0)
            Text(title.isEmpty ? "Untitled" : title)
                .font(Appearance.shared.font.font(span >= 3 ? .title : span == 2 ? .title3 : .headline, weight: .bold))
                .strikethrough(done)
                .lineLimit(span >= 2 ? 4 : 2)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            if let due {
                Text(due.formatted(.dateTime.month(.abbreviated).day()).uppercased())
                    .font(.system(.caption2, design: .default, weight: .bold).width(.condensed))
            }
        }
        .foregroundStyle(ink)
        .padding(.horizontal, 12).padding(.vertical, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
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

// MARK: - Sizing tiles by what is under them

/// How big each tile is, and where it goes. A tile is a square of `span` × `span` grid cells: 1 for an item with
/// nothing under it, up to 3 for the item with the most under it at this level; between, by the square root of the
/// count, so a tile's area grows with the number of items under it. Tiles are placed in order, each in the first
/// free spot it fits (top to bottom, left to right), so smaller tiles fill the gaps beside bigger ones.
enum TileMosaic {
    /// The largest a tile gets, in cells across (never more than the grid has).
    static let maxSpan = 3

    /// A tile's span for an item with `count` items under it, when the most any item here has is `maxCount`.
    static func span(count: Int, maxCount: Int, columns: Int) -> Int {
        let cap = max(1, min(maxSpan, columns))
        guard count > 0, maxCount > 0, cap > 1 else { return 1 }
        let share = (Double(count) / Double(maxCount)).squareRoot()
        return min(cap, max(1, 1 + Int((Double(cap - 1) * share).rounded())))
    }

    /// Where each tile goes (column, row of its top-left cell), for tiles of these spans in this many columns.
    static func place(spans: [Int], columns: Int) -> [(column: Int, row: Int)] {
        let cols = max(1, columns)
        var taken: [[Bool]] = []
        func free(_ c: Int, _ r: Int, _ s: Int) -> Bool {
            guard c + s <= cols else { return false }
            for y in r..<(r + s) where y < taken.count { for x in c..<(c + s) where taken[y][x] { return false } }
            return true
        }
        var out: [(column: Int, row: Int)] = []
        for raw in spans {
            let s = min(max(1, raw), cols)
            var r = 0
            search: while true {
                for c in 0..<cols where free(c, r, s) {
                    while taken.count < r + s { taken.append(Array(repeating: false, count: cols)) }
                    for y in r..<(r + s) { for x in c..<(c + s) { taken[y][x] = true } }
                    out.append((c, r))
                    break search
                }
                r += 1
            }
        }
        return out
    }

    /// How many columns fit in `width`, for cells at least `minCell` wide.
    static func columns(width: CGFloat, minCell: CGFloat, spacing: CGFloat) -> Int {
        max(1, Int((width + spacing) / (minCell + spacing)))
    }
}

/// A tile's span, read by `MosaicLayout`.
struct TileSpanKey: LayoutValueKey { static let defaultValue = 1 }

/// Lays tiles out as `TileMosaic` says: square cells across the width, each tile covering span × span of them.
struct MosaicLayout: Layout {
    var minCell: CGFloat = 140
    var rowHeight: CGFloat = 96
    var spacing: CGFloat = 8

    private func grid(_ width: CGFloat, _ subviews: Subviews) -> (cell: CGFloat, places: [(column: Int, row: Int)], spans: [Int], cols: Int) {
        let cols = TileMosaic.columns(width: width, minCell: minCell, spacing: spacing)
        let cell = (width - spacing * CGFloat(cols - 1)) / CGFloat(cols)
        let spans = subviews.map { min($0[TileSpanKey.self], cols) }
        return (cell, TileMosaic.place(spans: spans, columns: cols), spans, cols)
    }
    private func rows(_ places: [(column: Int, row: Int)], _ spans: [Int]) -> Int {
        zip(places, spans).map { place, span in place.row + span }.max() ?? 0
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? (minCell * 3 + spacing * 2)
        let g = grid(width, subviews)
        let n = rows(g.places, g.spans)
        return CGSize(width: width, height: n == 0 ? 0 : CGFloat(n) * rowHeight + CGFloat(n - 1) * spacing)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let g = grid(bounds.width, subviews)
        for (i, v) in subviews.enumerated() {
            let p = g.places[i], s = CGFloat(g.spans[i])
            let x = bounds.minX + CGFloat(p.column) * (g.cell + spacing)
            let y = bounds.minY + CGFloat(p.row) * (rowHeight + spacing)
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(width: s * g.cell + (s - 1) * spacing, height: s * rowHeight + (s - 1) * spacing))
        }
    }
}

// MARK: - Back swipe

/// The outline's back swipe, on the whole page: a swipe right (quick, or in the grid slow and long) goes back one
/// level. Reports the drag as it goes (for the arrow, `arrow`, drawn at the left edge) and whether it counted when it
/// ends. On the Mac, ⌘[ goes back too.
struct BackSwipe: ViewModifier {
    let allowSlow: Bool
    let canGoBack: Bool
    let changed: (CGSize) -> Void
    let ended: (Bool) -> Void
    let back: () -> Void
    let arrow: AnyView

    func body(content: Content) -> some View {
        content
            #if os(iOS)
            .gesture(HorizontalPanGesture(onChanged: changed, onEnded: { t, vx in
                ended(OutlineView.isBackSwipe(dx: t.width, dy: t.height, vx: vx, allowSlow: allowSlow))
            }))
            #else
            .simultaneousGesture(DragGesture(minimumDistance: 20)
                .onChanged { v in changed(v.translation) }
                .onEnded { v in ended(isBack(v)) })
            .background { shortcut }
            #endif
            .overlay(alignment: .leading) { arrow }
    }

    #if os(macOS)
    /// A quick swipe (by where the drag was heading), or a slow long one where those count.
    private func isBack(_ v: DragGesture.Value) -> Bool {
        if OutlineView.isBackSwipe(v) { return true }
        let t: CGSize = v.translation
        return OutlineView.isBackSwipe(dx: t.width, dy: t.height, vx: 0, allowSlow: allowSlow)
    }
    /// ⌘[ : back one level, as in other Mac apps.
    private var shortcut: some View {
        Button("Back", action: back)
            .keyboardShortcut("[", modifiers: .command)
            .disabled(!canGoBack)
            .opacity(0)
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
    }
    #endif
}
