import SwiftUI
import WidgetKit
import AppIntents

// The widget's Console look: the items at the level shown as tiles that fill the widget edge to edge, each tile's
// area in proportion to the number of items under it (the app's tessellation, `Treemap`), on the palette's page color, in the color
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
        default:
            // Newer sizes (iOS 27's full-page extra-large portrait): scale with the area.
            max(4, min(28, Int((size.width * size.height) / 9_000)))
        }
    }
    private var headerHeight: CGFloat { compact ? 22 : 26 }
    /// The one gutter: between tiles, and between the header and the tiles. The tiles meet the widget's edges flush
    /// (the system's margin is the outer gutter). Rectangles keep the app's hairline.
    private var gap: CGFloat { ["rectangle", "tessellation"].contains(entry.snapshot?.tileShape ?? "") ? 2 : TileNest.gutter }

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
        ConsoleTilesView(model: m, area: area, gap: gap, compact: compact)
    }
}

/// The level's items as tiles filling `area` edge to edge, each tile's area by the items under it (`Treemap`).
struct ConsoleTilesView: View {
    let model: OutlineModel
    let area: CGSize
    let gap: CGFloat
    let compact: Bool
    /// See `ConsoleWidgetTile.opensInWidget`.
    var opensInWidget = true

    var body: some View {
        let rows = model.rows
        // Laid out half a gutter past each edge, then each tile is inset half a gutter: every gap between two tiles is
        // one gutter wide, and the outer tiles still meet the area's edges. Edges are rounded to whole points so
        // neighboring gaps do not differ by a fraction.
        let bounds = CGRect(x: -gap / 2, y: -gap / 2, width: area.width + gap, height: area.height + gap)
        let rects = Treemap.layout(rows.map { ConsoleWidgetView.weight(count: $0.item.childCount) }, in: bounds).map { r in
            let x = r.minX.rounded(), y = r.minY.rounded()
            return CGRect(x: x, y: y, width: r.maxX.rounded() - x, height: r.maxY.rounded() - y)
        }
        return ZStack(alignment: .topLeading) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { i, row in
                let r = rects[i].insetBy(dx: gap / 2, dy: gap / 2)
                ConsoleWidgetTile(row: row, model: model, size: r.size, compact: compact, index: i, opensInWidget: opensInWidget)
                    .frame(width: max(0, r.width), height: max(0, r.height))
                    .offset(x: r.minX, y: r.minY)
            }
        }
        .frame(width: area.width, height: area.height, alignment: .topLeading)
    }
}

/// One tile, drawn as the app's Console tiles are: the tile in its level's color at `TileNest.opacity`, the items under
/// it (and theirs) laid inside it as pieces of the same translucent color, one gutter apart; status marks at the top,
/// the title, and along the bottom its date, the number of items under it (stack of cards), attachments, links and
/// notes, with a hairline of how many of its items are done. Its top-right circle checks it off.
struct ConsoleWidgetTile: View {
    let row: WidgetSnapshot.Row
    let model: OutlineModel
    let size: CGSize
    let compact: Bool
    /// Its place among the tiles on the page (the widget's own Colors give each a different color).
    var index = 0
    /// Tapping a tile with items under it opens it inside the widget; off (the Console Clock, which always shows the
    /// top level), every tile opens its item in the app.
    var opensInWidget = true

    private var item: WidgetItem { row.item }
    private var radii: TileNest.Radii {
        switch model.s.tileShape {
        case "rectangle", "tessellation": .zero
        default: compact ? TileNest.Radii(topLeading: 14, bottomLeading: 3, bottomTrailing: 14, topTrailing: 3)
                         : TileNest.Radii(topLeading: 18, bottomLeading: 4, bottomTrailing: 18, topTrailing: 4)
        }
    }
    private var shape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(topLeadingRadius: radii.topLeading, bottomLeadingRadius: radii.bottomLeading,
                               bottomTrailingRadius: radii.bottomTrailing, topTrailingRadius: radii.topTrailing, style: .continuous)
    }
    /// Room for a bigger title.
    private var big: Bool { size.width > 150 && size.height > 90 }
    /// The items under it, two levels, as the nest's pieces.
    private var nest: [TileNest.Item] { Self.nest(under: item.id, in: model.s, levels: TileNest.maxDepth) }

    static func nest(under id: UUID, in s: WidgetSnapshot, levels: Int) -> [TileNest.Item] {
        guard levels > 0 else { return [] }
        return s.children(of: id).prefix(TileNest.maxPerLevel).map { c in
            TileNest.Item(weight: Treemap.weight(count: c.childCount), done: c.isDone,
                          children: nest(under: c.id, in: s, levels: levels - 1))
        }
    }

    var body: some View {
        let fill = model.color(for: row, at: index)
        let pieces = nest
        // Ink for the color most of the tile shows: one layer over the page, or two where the pieces sit.
        let ink = inkColor(on: consoleComposite(fill, layers: pieces.isEmpty ? 1 : 2, over: model.s.canvas))
        ZStack(alignment: .topLeading) {
            shape.fill(fill.opacity(TileNest.opacity))
            if !pieces.isEmpty { WidgetNestView(items: pieces, fill: fill, radii: radii) }
            // The tile itself: into its children inside the widget, or (nothing under it) open it in the app.
            if opensInWidget && model.setup.view == .outline && item.childCount > 0 {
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
                        .foregroundStyle(ink.opacity(item.isDone ? 1 : 0.75))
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

    private var doneKids: Int { model.s.children(of: item.id).filter(\.isDone).count }
    private var statusSymbol: String? {
        guard !item.isDone else { return nil }
        switch item.state {
        case "blocked": return "exclamationmark.octagon"
        case "review": return "eye"
        case "in_progress": return "circle.lefthalf.filled"
        default: return item.holder == "ai" ? "sparkles" : nil
        }
    }
    private var hasInfo: Bool { item.due != nil || item.childCount > 0 || item.attachmentCount > 0 || (item.linkCount ?? 0) > 0 || item.hasNotes }
    private var showsInfo: Bool { hasInfo && size.height >= 46 }
    private var showsMarks: Bool { statusSymbol != nil && size.height >= 60 }
    private var showsProgress: Bool { item.childCount > 0 && doneKids > 0 && size.height >= 56 }
    /// Lines of title that fit beside the marks, the info row and the progress line.
    private var titleLines: Int {
        let lineHeight: CGFloat = big ? 20 : compact ? 13 : 15
        let used: CGFloat = (compact ? 10 : 14) + (showsMarks ? 16 : 0) + (showsInfo ? 15 : 0) + (showsProgress ? 6 : 0)
        return max(1, min(big ? 4 : 3, Int((size.height - used) / lineHeight)))
    }

    private func label(_ ink: Color) -> some View {
        let infoFont = Font.system(compact || !big ? .caption2 : .caption, design: .default, weight: .bold).width(.condensed)
        return VStack(alignment: .leading, spacing: 2) {
            if showsMarks, let sym = statusSymbol {
                Image(systemName: sym).font(.system(.caption, design: .default, weight: .heavy))
            }
            Spacer(minLength: 0)
            Text((item.title.isEmpty ? "Untitled" : item.title).uppercased())
                .font(.system(big ? .headline : compact ? .caption2 : .caption, design: .default, weight: .heavy).width(.condensed))
                .strikethrough(item.isDone)
                .lineLimit(titleLines)
                .minimumScaleFactor(0.6)
                .multilineTextAlignment(.leading)
            if showsInfo {
                HStack(spacing: compact ? 4 : 6) {
                    if let due = item.due, size.width >= 90 {
                        Text(due.formatted(.dateTime.month(.abbreviated).day()).uppercased())
                    }
                    Spacer(minLength: 0)
                    if item.childCount > 0 {
                        HStack(spacing: 1) { Image(systemName: "rectangle.stack"); Text("\(item.childCount)").monospacedDigit() }
                    }
                    badge("paperclip", item.attachmentCount)
                    if size.width >= 80 { badge("link", item.linkCount ?? 0) }
                    if item.hasNotes && size.width >= 70 { Image(systemName: "text.alignleft") }
                }
                .font(infoFont)
                .lineLimit(1)
            }
            if showsProgress {
                GeometryReader { g in
                    Capsule().fill(ink.opacity(0.2)).overlay(alignment: .leading) {
                        Capsule().fill(ink.opacity(0.8))
                            .frame(width: g.size.width * CGFloat(min(doneKids, item.childCount)) / CGFloat(max(item.childCount, 1)))
                    }
                }
                .frame(height: 2)
            }
        }
        .foregroundStyle(ink)
        .padding(.horizontal, compact ? 6 : 9).padding(.vertical, compact ? 5 : 7)
        .frame(width: max(0, size.width), height: max(0, size.height), alignment: .topLeading)
        .contentShape(Rectangle())
    }

    @ViewBuilder private func badge(_ symbol: String, _ n: Int) -> some View {
        if n > 0 {
            HStack(spacing: 1) {
                Image(systemName: symbol)
                if n > 1 { Text("\(n)").monospacedDigit() }
            }
        }
    }
}

/// The nest's pieces, as the app draws them (`TileNestView`): each in the tile's color at the tile's opacity, done
/// ones as an outline.
struct WidgetNestView: View {
    let items: [TileNest.Item]
    let fill: Color
    let radii: TileNest.Radii

    var body: some View {
        Canvas { ctx, size in
            let color = fill.opacity(TileNest.opacity)
            for b in TileNest.boxes(items, in: CGRect(origin: .zero, size: size), radii: radii) {
                let r = b.radii
                let path = UnevenRoundedRectangle(topLeadingRadius: r.topLeading, bottomLeadingRadius: r.bottomLeading,
                                                  bottomTrailingRadius: r.bottomTrailing, topTrailingRadius: r.topTrailing,
                                                  style: .continuous).path(in: b.rect)
                if b.done { ctx.stroke(path, with: .color(color), lineWidth: 1.5) } else { ctx.fill(path, with: .color(color)) }
            }
        }
        .allowsHitTesting(false)
    }
}

/// The color `layers` of `fill` at the nest's opacity make over the palette's page (hex; nil: the Console's black).
func consoleComposite(_ fill: Color, layers: Int, over canvas: String?) -> Color {
    var env = EnvironmentValues()
    env.colorScheme = .dark
    let r = fill.resolve(in: env)
    let a = 1 - pow(1 - TileNest.opacity * Double(r.opacity), Double(max(1, layers)))
    let page = ColorSuite.rgb(canvas ?? "000000")
    func over(_ c: Float, _ p: Double) -> Double { Double(c) * a + p * (1 - a) }
    return Color(red: over(r.red, page[0]), green: over(r.green, page[1]), blue: over(r.blue, page[2]))
}

/// The Console's accent: the first level color, or amber when the scheme has none.
func consoleAccent(_ s: WidgetSnapshot) -> Color {
    s.levelColors.first.map { _ in levelColor(0, in: s) } ?? Color(red: 1, green: 0.55, blue: 0.1)
}

/// Black or white text, whichever reads on the fill (as the app's tiles do).
func inkColor(on fill: Color) -> Color {
    var env = EnvironmentValues()
    env.colorScheme = .dark   // without a palette the Console is always dark: a gray scheme's "text color" is white
    let r = fill.resolve(in: env)
    let luminance = 0.2126 * Double(r.linearRed) + 0.7152 * Double(r.linearGreen) + 0.0722 * Double(r.linearBlue)
    return luminance > 0.30 ? .black : .white
}
