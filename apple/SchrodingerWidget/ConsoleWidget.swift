import SwiftUI
import WidgetKit
import AppIntents

// The widget's Console look, drawn as the app's Console is: the items at the level shown as tiles that fill the
// widget, bigger with more under them, each in a color of its own on the page's color (WidgetPage.swift), with the
// items under it drawn inside it in the arrangement they have when it is opened. Tap a tile with items under it to
// open it inside the widget (the path at the top leads out); tap one without to open it in the app; its circle checks
// it off.

/// The gap between tiles: the app's gutter, or for the Rectangle tile shape at the top level a hairline.
func consoleGap(_ s: WidgetSnapshot, onPage: Bool) -> CGFloat {
    !onPage && ["rectangle", "tessellation"].contains(s.tileShape ?? "") ? 2 : TileNest.gutter
}

struct ConsoleWidgetView: View {
    let entry: OutlineEntry
    let size: CGSize
    let family: WidgetFamily
    @Environment(\.colorScheme) private var scheme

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

    var body: some View {
        let m = OutlineModel(entry: entry, rowsPerPage: tilesPerPage, flat: true)
        let page = WidgetPage(s: m.s, dark: scheme == .dark, layers: m.layers)
        VStack(alignment: .leading, spacing: TileNest.gutter) {
            WidgetHeader(model: m, page: page, family: family, height: headerHeight).frame(height: headerHeight)
            if entry.snapshot == nil {
                ConsoleNote(text: "Open Schrodinger's Tasks once to show your outline here.", page: page)
            } else if m.rows.isEmpty {
                if let level = m.level { EmptyCursor(item: level, linked: !compact) } else { ConsoleNote(text: "Nothing here yet.", page: page) }
            } else {
                ConsoleTilesView(model: m, page: page,
                                 area: CGSize(width: size.width, height: max(0, size.height - headerHeight - TileNest.gutter)),
                                 family: family)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }
}

struct ConsoleNote: View {
    let text: String
    let page: WidgetPage
    var body: some View {
        Text(text).font(appFont(page.s, size: 12, relativeTo: .caption)).foregroundStyle(page.ink(on: page.color))
    }
}

/// An item with nothing to show under it: a new item's oval, as in the app, where the first item would go (a widget cannot
/// blink). Tap it to open the item in the app.
struct EmptyCursor: View {
    let item: UUID
    let linked: Bool
    var body: some View {
        let cursor = Capsule().fill(.primary.opacity(0.3)).overlay { Capsule().strokeBorder(.primary, lineWidth: 1) }.frame(width: 40, height: 16)
            .frame(width: 44, height: 44, alignment: .topLeading).contentShape(Rectangle())
        Group {
            if linked { Link(destination: WidgetLink.item(item)) { cursor } } else { cursor }
        }
        .padding(.top, 4)
        .accessibilityLabel("Nothing here yet")
    }
}

/// The level's items as tiles filling `area` edge to edge.
struct ConsoleTilesView: View {
    let model: OutlineModel
    let page: WidgetPage
    let area: CGSize
    let family: WidgetFamily
    /// See `ConsoleWidgetTile.opensInWidget`.
    var opensInWidget = true

    private var compact: Bool { family == .systemSmall }
    /// The size of every tile's title.
    private var titleSize: CGFloat { compact ? 12 : family == .systemMedium ? 13 : 15 }
    private var shape: TileNest.Radii {
        switch model.s.tileShape {
        case "rectangle", "tessellation": .zero
        default: compact ? TileNest.Radii(topLeading: 14, bottomLeading: 3, bottomTrailing: 14, topTrailing: 3)
                         : TileNest.Radii(topLeading: 18, bottomLeading: 4, bottomTrailing: 18, topTrailing: 4)
        }
    }

    var body: some View {
        let rows = model.rows
        let onPage = model.level != nil
        let gap = consoleGap(model.s, onPage: onPage)
        // `ConsoleDepth.place` leaves a gutter around the tiles; the widget's own margin is that gutter, so the place
        // they are laid in is one gutter bigger all around, and the outer tiles meet the area's edges. The shape is the
        // same at every level, so what is inside a tile is its page in miniature.
        let bounds = CGRect(origin: .zero, size: area).insetBy(dx: -gap, dy: -gap)
        let aspect = WidgetTree.aspect(width: area.width + TileNest.gutter, height: area.height + TileNest.gutter)
        let units = ConsoleDepth.arrange(rows.map { WidgetTree.weight(count: $0.item.childCount) }, aspect: aspect)
        ZStack(alignment: .topLeading) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { i, row in
                let r = Self.whole(ConsoleDepth.place(units[i], in: bounds, gutter: gap))
                ConsoleWidgetTile(item: row.item, model: model, page: page, size: r.size, compact: compact, titleSize: titleSize,
                                  radii: onPage ? ConsoleDepth.radii(units[i], page: shape) : shape,
                                  nest: model.tree.nest(under: row.id, showDone: model.setup.showDone, limit: model.rowsPerPage, aspect: aspect),
                                  nestAspect: aspect, opensInWidget: opensInWidget)
                    .frame(width: r.width, height: r.height)
                    .offset(x: r.minX, y: r.minY)
            }
        }
        .frame(width: area.width, height: area.height, alignment: .topLeading)
    }

    /// Edges on whole points, so neighboring gaps do not differ by a fraction.
    static func whole(_ r: CGRect) -> CGRect {
        let x = r.minX.rounded(), y = r.minY.rounded()
        return CGRect(x: x, y: y, width: max(0, r.maxX.rounded() - x), height: max(0, r.maxY.rounded() - y))
    }
}

/// One tile, drawn as the app's (`ConsoleTile`): its color at `TileNest.opacity`, the items under it inside it as
/// pieces of the same color; the title at the top, in the app's typeface, the same size on every tile; a small box for each open to-do under it; along the
/// bottom a to-do's check box (tap: check off), date, status marks, the number of items under it, attachments, links and
/// notes, and under that a hairline of how many of its items are done.
struct ConsoleWidgetTile: View {
    let item: WidgetItem
    let model: OutlineModel
    let page: WidgetPage
    let size: CGSize
    let compact: Bool
    let titleSize: CGFloat
    let radii: TileNest.Radii
    let nest: [TileNest.Item]
    let nestAspect: CGFloat
    /// Tapping a tile with items under it opens it inside the widget; off (the Console Clock, which always shows the
    /// top level), every tile opens its item in the app.
    var opensInWidget = true

    private var shape: UnevenRoundedRectangle { widgetShape(radii) }
    private var onPage: Bool { model.level != nil }
    private var hPad: CGFloat { compact ? 6 : titleSize < 15 ? 7 : 9 }
    private var vPad: CGFloat { titleSize < 15 ? 5 : 7 }
    private var circle: CGFloat { titleSize < 15 ? 11 : 12 }
    private static let rowHeight: CGFloat = 13
    /// Room for the bottom row under a line of title. A lower tile is one line: title, count, check box.
    private var showsRow: Bool { size.height >= vPad * 2 + titleSize * 1.38 + 1 + Self.rowHeight }
    /// Room for the open to-dos' boxes too, between the title's first line and the bottom row.
    private var showsPips: Bool { size.height >= vPad * 2 + titleSize * 1.38 + 1 + Self.rowHeight + Self.pipsHeight }
    private static let pipSide: CGFloat = 6, pipsHeight: CGFloat = 9
    private var checkable: Bool { item.isTodo && size.width > 44 && size.height >= 20 }

    var body: some View {
        let fill = tileColor(item, in: model.tree)
        // The ink is chosen for the color most of the tile shows: one layer over the page, or two where pieces sit. A
        // done piece of a page is an outline only.
        let hollow = onPage && item.isDone
        let ink = page.ink(on: page.laid(fill, layers: (hollow ? 0 : 1) + (nest.isEmpty ? 0 : 1), over: page.color))
        ZStack(alignment: .topLeading) {
            if hollow { shape.stroke(fill.opacity(TileNest.opacity), lineWidth: 3) } else { shape.fill(fill.opacity(TileNest.opacity)) }
            if !nest.isEmpty { WidgetNestView(items: nest, aspect: nestAspect, fill: fill, radii: radii) }
            // The tile itself: into its children inside the widget, or (nothing under it) open it in the app.
            if opensInWidget && model.setup.view == .outline && item.childCount > 0 {
                Button(intent: ZoomWidgetIntent(setup: model.setup.key, target: item.id)) { label(ink) }.buttonStyle(.plain)
            } else if compact {
                label(ink)
            } else {
                Link(destination: WidgetLink.item(item.id)) { label(ink) }
            }
            if checkable { check(ink) }
        }
        // Exactly the tile's rectangle: what does not fit is cut off inside the tile, never laid over its neighbors.
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .clipShape(shape)
    }

    /// Checks the item off: at the start of the bottom row, or at the end of a tile of one line.
    private func check(_ ink: Color) -> some View {
        Button(intent: ToggleItemDoneIntent(itemID: item.id, done: !item.isDone)) {
            Image(systemName: item.isDone ? "checkmark.square.fill" : "square")
                .font(.system(size: circle, weight: .bold))
                .foregroundStyle(ink.opacity(item.isDone ? 1 : 0.75))
                .frame(width: circle, height: Self.rowHeight)
                .padding(.horizontal, hPad).padding(.vertical, showsRow ? vPad : 0)
                .frame(minWidth: 28, minHeight: showsRow ? 28 : size.height, alignment: showsRow ? .bottomLeading : .trailing)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.isDone ? "Mark not done" : "Check off")
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: showsRow ? .bottomLeading : .trailing)
    }

    private var doneKids: Int { model.tree.children(of: item.id).filter(\.isDone).count }
    private var statusSymbol: String? {
        switch item.state {
        case "blocked": "exclamationmark.octagon"
        case "review": "eye"
        case "in_progress": "circle.lefthalf.filled"
        default: nil
        }
    }

    private func label(_ ink: Color) -> some View {
        let todos = showsPips ? model.tree.openTodos(under: item.id) : 0
        return Group {
            if showsRow {
                // At the top of every tile, whatever else is on it, so titles line up; as many lines as fit, then cut.
                // The bottom row has its own place, so nothing above can push it down.
                title.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(.bottom, Self.rowHeight + 1 + (todos > 0 ? Self.pipsHeight : 0))
                    .overlay(alignment: .bottom) {
                        VStack(spacing: Self.pipsHeight - Self.pipSide) {
                            TodoPips(count: todos, side: Self.pipSide)
                            bottomRow
                        }
                    }
            } else {
                HStack(spacing: 4) {
                    title.frame(maxWidth: .infinity, alignment: .leading)
                    Group {
                        if size.width >= 150 { dateAndMarks(due: true, marks: true) }
                        if size.width >= 90 { count }
                    }
                    .font(Self.rowFont)
                    .fixedSize()
                    if checkable { Color.clear.frame(width: circle, height: 1) }   // the box's place
                }
                .frame(maxHeight: .infinity)
            }
        }
        .foregroundStyle(ink)
        .padding(.horizontal, hPad).padding(.vertical, showsRow ? vPad : 0)
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .overlay(alignment: .bottom) {
            if showsRow && item.childCount > 0 && doneKids > 0 { progress(ink).padding(.horizontal, hPad).padding(.bottom, 2) }
        }
        .contentShape(Rectangle())
    }

    /// The title. A word wider than the tile is cut short, not broken over two lines.
    private var title: some View {
        let text = item.title.isEmpty ? "Untitled" : item.title
        return Text(showsRow ? WidgetTree.fitted(text, size: titleSize, width: size.width - hPad * 2) : text)
            .font(appFont(model.s, size: titleSize, relativeTo: titleSize < 13 ? .caption : titleSize < 15 ? .footnote : .subheadline))
            .strikethrough(item.isDone)
            .multilineTextAlignment(.leading)
            .lineLimit(showsRow ? nil : 1)
    }

    private static let rowFont = Font.system(.caption2, design: .default, weight: .bold).width(.condensed)

    /// As much as fits, whole: what matters less goes first (attachments, links and notes; then status; then the
    /// date), and the number of items under it last.
    private var bottomRow: some View {
        ViewThatFits(in: .horizontal) {
            row(due: true, marks: true, badges: true)
            row(due: true, marks: true, badges: false)
            row(due: true, marks: false, badges: false)
            row(due: false, marks: true, badges: false)
            row(due: false, marks: false, badges: false)
            Color.clear
        }
        .font(Self.rowFont)
        .frame(maxWidth: .infinity)
        .frame(height: Self.rowHeight)
    }

    private func row(due: Bool, marks: Bool, badges: Bool) -> some View {
        HStack(spacing: compact ? 4 : 6) {
            if checkable { Color.clear.frame(width: circle, height: 1) }   // the box's place
            dateAndMarks(due: due, marks: marks).fixedSize()
            Spacer(minLength: 0)
            Group {
                count
                if badges {
                    badge("paperclip", item.attachmentCount)
                    badge("link", item.linkCount ?? 0)
                    if item.hasNotes { Image(systemName: "text.alignleft") }
                }
            }
            .fixedSize()
        }
        .lineLimit(1)
    }

    @ViewBuilder private func dateAndMarks(due: Bool, marks: Bool) -> some View {
        if due, let date = item.due { Text(date.formatted(.dateTime.month(.abbreviated).day()).uppercased()) }
        if marks, let statusSymbol { Image(systemName: statusSymbol) }
        if marks && item.holder == "ai" { Image(systemName: "sparkles") }
    }

    /// The number of items under it.
    @ViewBuilder private var count: some View {
        if item.childCount > 0 {
            HStack(spacing: 1) { Image(systemName: "rectangle.stack"); Text("\(item.childCount)").monospacedDigit() }
        }
    }

    private func progress(_ ink: Color) -> some View {
        GeometryReader { g in
            Capsule().fill(ink.opacity(0.2)).overlay(alignment: .leading) {
                Capsule().fill(ink.opacity(0.8))
                    .frame(width: g.size.width * CGFloat(min(doneKids, item.childCount)) / CGFloat(max(item.childCount, 1)))
            }
        }
        .frame(height: 2)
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

func widgetShape(_ r: TileNest.Radii) -> UnevenRoundedRectangle {
    UnevenRoundedRectangle(topLeadingRadius: r.topLeading, bottomLeadingRadius: r.bottomLeading,
                           bottomTrailingRadius: r.bottomTrailing, topTrailingRadius: r.topTrailing, style: .continuous)
}

/// The nest's pieces, as the app draws them (`TileNestView`): each in the tile's color at the tile's opacity, done
/// ones as an outline.
struct WidgetNestView: View {
    let items: [TileNest.Item]
    let aspect: CGFloat
    let fill: Color
    let radii: TileNest.Radii

    var body: some View {
        Canvas { ctx, size in
            let color = fill.opacity(TileNest.opacity)
            // Pieces too small to read as tiles are left out: on a widget they are specks.
            for b in TileNest.boxes(items, aspect: aspect, in: CGRect(origin: .zero, size: size), radii: radii, minSide: 8) {
                let path = widgetShape(b.radii).path(in: b.rect)
                if b.done { ctx.stroke(path, with: .color(color), lineWidth: 1.5) } else { ctx.fill(path, with: .color(color)) }
            }
        }
        .allowsHitTesting(false)
    }
}
