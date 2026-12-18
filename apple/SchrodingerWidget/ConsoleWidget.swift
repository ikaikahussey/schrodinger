import SwiftUI
import WidgetKit
import AppIntents

// The widget's Console look: the items at the level shown as tiles that fill the widget edge to edge, each tile's
// area in proportion to the number of items under it (the app's tessellation, `Treemap`), on black, in the color
// scheme's colors, with the Console's condensed capitals. Tap a tile with items under it to open it inside the
// widget (back arrow to go out); tap one without to open it in the app; its corner check checks it off.

struct ConsoleWidgetView: View {
    let entry: OutlineEntry
    let size: CGSize
    let family: WidgetFamily

    private var compact: Bool { family == .systemSmall }
    /// Tiles on a page: enough to read, few enough that each has room for its title.
    private var tilesPerPage: Int {
        switch family {
        case .systemSmall: 4
        case .systemMedium: 6
        case .systemLarge: 10
        case .systemExtraLarge: 16
        default: 4
        }
    }
    private var headerHeight: CGFloat { compact ? 22 : 26 }
    /// The one gutter: between tiles, and between the header and the tiles. The tiles meet the widget's edges flush
    /// (the system's margin is the outer gutter). A tessellation keeps the app's hairline.
    private var gap: CGFloat { entry.snapshot?.tileShape == "tessellation" ? 2 : 6 }

    var body: some View {
        let m = OutlineModel(entry: entry, rowsPerPage: tilesPerPage, flat: true)
        VStack(alignment: .leading, spacing: gap) {
            WidgetHeader(model: m, compact: compact, console: true).frame(height: headerHeight)
            if entry.snapshot == nil {
                note("OPEN SCHRODINGER ONCE TO SHOW YOUR OUTLINE HERE")
            } else if m.rows.isEmpty {
                note("NOTHING HERE")
            } else {
                tiles(m, area: CGSize(width: size.width, height: max(0, size.height - headerHeight - gap)))
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.system(.caption, design: .default, weight: .heavy).width(.condensed)).foregroundStyle(consoleAccent(entry.snapshot ?? WidgetSnapshot()))
    }

    /// A tile's share of the widget. Bigger with more under it, but by the square root and from a floor, so an item
    /// with nothing under it still gets a tile big enough to read (the app's linear weights make those slivers here).
    static func weight(count: Int) -> Double { 2 + 1.5 * Double(max(0, count)).squareRoot() }

    private func tiles(_ m: OutlineModel, area: CGSize) -> some View {
        let rows = m.rows
        // Laid out half a gutter past each edge, then each tile is inset half a gutter: every gap between two tiles is
        // one gutter wide, and the outer tiles still meet the area's edges. Edges are rounded to whole points so
        // neighboring gaps do not differ by a fraction.
        let bounds = CGRect(x: -gap / 2, y: -gap / 2, width: area.width + gap, height: area.height + gap)
        let rects = Treemap.layout(rows.map { Self.weight(count: $0.item.childCount) }, in: bounds).map { r in
            let x = r.minX.rounded(), y = r.minY.rounded()
            return CGRect(x: x, y: y, width: r.maxX.rounded() - x, height: r.maxY.rounded() - y)
        }
        return ZStack(alignment: .topLeading) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { i, row in
                let r = rects[i].insetBy(dx: gap / 2, dy: gap / 2)
                ConsoleWidgetTile(row: row, model: m, size: r.size, compact: compact)
                    .frame(width: max(0, r.width), height: max(0, r.height))
                    .offset(x: r.minX, y: r.minY)
            }
        }
        .frame(width: area.width, height: area.height, alignment: .topLeading)
    }
}

/// One tile: the count of items under it, its title, its date; a check in the corner to check it off.
struct ConsoleWidgetTile: View {
    let row: WidgetSnapshot.Row
    let model: OutlineModel
    let size: CGSize
    let compact: Bool

    private var item: WidgetItem { row.item }
    private var shape: AnyShape {
        switch model.s.tileShape {
        case "rectangle", "tessellation": AnyShape(Rectangle())
        default: AnyShape(UnevenRoundedRectangle(topLeadingRadius: compact ? 12 : 16, bottomLeadingRadius: 3, bottomTrailingRadius: compact ? 12 : 16, topTrailingRadius: 3, style: .continuous))
        }
    }
    /// Room for a bigger title.
    private var big: Bool { size.width > 150 && size.height > 90 }

    var body: some View {
        let base = levelColor(row.level, in: model.s)
        let fill = base.opacity(item.isDone ? 0.4 : item.state == "none" ? 0.75 : 1)
        let ink = inkColor(on: base)
        ZStack(alignment: .topLeading) {
            shape.fill(fill).frame(width: size.width, height: size.height)
            // The tile itself: into its children inside the widget, or (nothing under it) open it in the app.
            if model.setup.view == .outline && item.childCount > 0 {
                Button(intent: ZoomWidgetIntent(setup: model.setup.key, target: item.id)) { label(ink) }.buttonStyle(.plain)
            } else if compact {
                label(ink)
            } else {
                Link(destination: WidgetLink.item(item.id)) { label(ink) }
            }
            // Check off, in the top right corner.
            if size.width > 44 && size.height > 34 {
                Button(intent: ToggleItemDoneIntent(itemID: item.id, done: !item.isDone)) {
                    Image(systemName: item.isDone ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: compact ? 11 : 13, weight: .bold))
                        .foregroundStyle(ink.opacity(item.isDone ? 1 : 0.7))
                        .frame(width: 26, height: 26)
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            }
        }
        // Exactly the tile's rectangle: what does not fit is cut off inside the tile, never laid over its neighbors.
        .frame(width: max(0, size.width), height: max(0, size.height), alignment: .topLeading)
        .clipShape(shape)
    }

    /// Lines of title that fit under the count (and the date, when shown).
    private var titleLines: Int {
        let lineHeight: CGFloat = big ? 20 : compact ? 13 : 15
        let used: CGFloat = (compact ? 10 : 14) + (showsCount ? (big ? 22 : 15) : 0) + (showsDue ? 14 : 0)
        return max(1, min(big ? 4 : 3, Int((size.height - used) / lineHeight)))
    }
    private var showsCount: Bool { size.height >= 46 }
    private var showsDue: Bool { item.due != nil && size.height >= 76 }

    private func label(_ ink: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if showsCount {
                Text(item.childCount > 0 ? String(format: "%02d", item.childCount) : "\u{00B7}\u{00B7}")
                    .font(.system(big ? .callout : .caption2, design: .default, weight: .heavy).width(.condensed).monospacedDigit())
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            Text((item.title.isEmpty ? "Untitled" : item.title).uppercased())
                .font(.system(big ? .headline : compact ? .caption2 : .caption, design: .default, weight: .heavy).width(.condensed))
                .strikethrough(item.isDone)
                .lineLimit(titleLines)
                .minimumScaleFactor(0.6)
                .multilineTextAlignment(.leading)
            if let due = item.due, showsDue {
                Text(due.formatted(.dateTime.month(.abbreviated).day()).uppercased())
                    .font(.system(.caption2, design: .default, weight: .bold).width(.condensed))
            }
        }
        .foregroundStyle(ink)
        .padding(.horizontal, compact ? 6 : 9).padding(.vertical, compact ? 5 : 7)
        .frame(width: max(0, size.width), height: max(0, size.height), alignment: .topLeading)
        .contentShape(Rectangle())
    }
}

/// The Console's accent: the first level color, or amber when the scheme has none.
func consoleAccent(_ s: WidgetSnapshot) -> Color {
    s.levelColors.first.map { _ in levelColor(0, in: s) } ?? Color(red: 1, green: 0.55, blue: 0.1)
}

/// Black or white text, whichever reads on the fill (as the app's tiles do).
func inkColor(on fill: Color) -> Color {
    if fill == Color.primary { return .black }   // a gray scheme's tiles are white on the Console's black
    let r = fill.resolve(in: EnvironmentValues())
    let luminance = 0.2126 * Double(r.linearRed) + 0.7152 * Double(r.linearGreen) + 0.0722 * Double(r.linearBlue)
    return luminance > 0.30 ? .black : .white
}
