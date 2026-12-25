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
                ConsoleNote(text: "Open Schrodinger once to show your outline here.", page: page)
            } else if m.rows.isEmpty {
                if let level = m.level { EmptyCursor(item: level, linked: !compact) } else { ConsoleNote(text: "Nothing here yet.", page: page) }
            } else {
                ConsoleTilesView(model: m, page: page,
                                 area: CGSize(width: size.width, height: max(0, size.height - headerHeight - TileNest.gutter)),
                                 compact: compact)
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

/// An item with nothing to show under it: the app's block cursor, where the first item would go (a widget cannot
/// blink). Tap it to open the item in the app.
struct EmptyCursor: View {
    let item: UUID
    let linked: Bool
    var body: some View {
        let cursor = Rectangle().fill(.primary).frame(width: 12, height: 22)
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
    let compact: Bool
    /// See `ConsoleWidgetTile.opensInWidget`.
    var opensInWidget = true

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
        // they are laid in is one gutter bigger all around, and the outer tiles meet the area's edges.
        let bounds = CGRect(origin: .zero, size: area).insetBy(dx: -gap, dy: -gap)
        let aspect = Self.aspect(area)
        let units = ConsoleDepth.arrange(rows.map { WidgetTree.weight(count: $0.item.childCount) }, aspect: aspect)
        ZStack(alignment: .topLeading) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { i, row in
                let r = Self.whole(ConsoleDepth.place(units[i], in: bounds, gutter: gap))
                ConsoleWidgetTile(item: row.item, model: model, page: page, size: r.size, compact: compact,
                                  radii: onPage ? ConsoleDepth.radii(units[i], page: shape) : shape,
                                  nest: model.tree.nest(under: row.id, showDone: model.setup.showDone, limit: model.rowsPerPage, aspect: aspect),
                                  nestAspect: aspect, opensInWidget: opensInWidget)
                    .frame(width: r.width, height: r.height)
                    .offset(x: r.minX, y: r.minY)
            }
        }
        .frame(width: area.width, height: area.height, alignment: .topLeading)
    }

    /// The shape of the place tiles are laid in, the same at every level, so what is inside a tile is its page in
    /// miniature.
    static func aspect(_ area: CGSize) -> CGFloat {
        (area.width + TileNest.gutter) / max(1, area.height + TileNest.gutter)
    }
    /// Edges on whole points, so neighboring gaps do not differ by a fraction.
    static func whole(_ r: CGRect) -> CGRect {
        let x = r.minX.rounded(), y = r.minY.rounded()
        return CGRect(x: x, y: y, width: max(0, r.maxX.rounded() - x), height: max(0, r.maxY.rounded() - y))
    }
}

/// One tile, drawn as the app's (`ConsoleTile`): its color at `TileNest.opacity`, the items under it inside it as
/// pieces of the same color; the title at the top, in the app's typeface, the same size on every tile; along the
/// bottom its circle (tap: check off), date, status marks, the number of items under it, attachments, links and
/// notes, and under that a hairline of how many of its items are done.
struct ConsoleWidgetTile: View {
    let item: WidgetItem
    let model: OutlineModel
    let page: WidgetPage
    let size: CGSize
    let compact: Bool
    let radii: TileNest.Radii
    let nest: [TileNest.Item]
    let nestAspect: CGFloat
    /// Tapping a tile with items under it opens it inside the widget; off (the Console Clock, which always shows the
    /// top level), every tile opens its item in the app.
    var opensInWidget = true

    private var shape: UnevenRoundedRectangle { widgetShape(radii) }
    private var onPage: Bool { model.level != nil }
    private var hPad: CGFloat { compact ? 6 : 9 }
    private var vPad: CGFloat { compact ? 5 : 7 }
    /// Room for the bottom row under a line of title.
    private var showsRow: Bool { size.height >= 44 }
    private var checkable: Bool { size.width > 44 && size.height >= 24 }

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

    /// Checks the item off: at the start of the bottom row, or beside the title on a tile too low for the row.
    private func check(_ ink: Color) -> some View {
        Button(intent: ToggleItemDoneIntent(itemID: item.id, done: !item.isDone)) {
            Image(systemName: item.isDone ? "checkmark.circle.fill" : "circle")
                .font(.system(size: compact ? 11 : 12, weight: .bold))
                .foregroundStyle(ink.opacity(item.isDone ? 1 : 0.75))
                .padding(.horizontal, hPad).padding(.vertical, vPad)
                .frame(minWidth: 28, minHeight: 28, alignment: showsRow ? .bottomLeading : .topTrailing)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.isDone ? "Mark not done" : "Check off")
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: showsRow ? .bottomLeading : .topTrailing)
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
        VStack(alignment: .leading, spacing: 2) {
            // At the top of every tile, whatever else is on it, so titles line up; as many lines as fit, then cut.
            Text(item.title.isEmpty ? "Untitled" : item.title)
                .font(appFont(model.s, size: compact ? 12 : 15, relativeTo: compact ? .caption : .subheadline))
                .strikethrough(item.isDone)
                .multilineTextAlignment(.leading)
                .padding(.trailing, checkable && !showsRow ? 16 : 0)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            if showsRow { bottomRow }
        }
        .foregroundStyle(ink)
        .padding(.horizontal, hPad).padding(.vertical, vPad)
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .overlay(alignment: .bottom) {
            if showsRow && item.childCount > 0 && doneKids > 0 { progress(ink).padding(.horizontal, hPad).padding(.bottom, 2) }
        }
        .contentShape(Rectangle())
    }

    private var bottomRow: some View {
        HStack(spacing: compact ? 4 : 6) {
            if checkable { Color.clear.frame(width: compact ? 11 : 12, height: 1) }   // the circle's place
            if let due = item.due, size.width >= 90 { Text(due.formatted(.dateTime.month(.abbreviated).day()).uppercased()) }
            if let statusSymbol { Image(systemName: statusSymbol) }
            if item.holder == "ai" { Image(systemName: "sparkles") }
            Spacer(minLength: 0)
            if item.childCount > 0 {
                HStack(spacing: 1) { Image(systemName: "rectangle.stack"); Text("\(item.childCount)").monospacedDigit() }
            }
            if size.width >= 80 {
                badge("paperclip", item.attachmentCount)
                badge("link", item.linkCount ?? 0)
                if item.hasNotes { Image(systemName: "text.alignleft") }
            }
        }
        .font(.system(.caption2, design: .default, weight: .bold).width(.condensed))
        .lineLimit(1)
        .frame(height: 14)
        .layoutPriority(1)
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
            for b in TileNest.boxes(items, aspect: aspect, in: CGRect(origin: .zero, size: size), radii: radii) {
                let path = widgetShape(b.radii).path(in: b.rect)
                if b.done { ctx.stroke(path, with: .color(color), lineWidth: 1.5) } else { ctx.fill(path, with: .color(color)) }
            }
        }
        .allowsHitTesting(false)
    }
}
