import SwiftUI
import SwiftData

// The Console display mode's outline (chosen in the nav or the menu; any color scheme): the items at the current
// level as a grid of tiles, not a list. The Move button in the nav column puts Move controls on each tile: earlier,
// later, out a level, into the tile before, and Move To (the whole outline in a sheet). Tap a tile to zoom
// into its item: the page moves into the tile until it fills the page, and the pieces that were drawn inside it are
// now the tiles, in the same arrangement, each in a color of its own and with its own pieces inside (ConsoleZoom.swift). The item sits
// above them as its own card, its controls on show and its text and notes typed in where they are. Back out with a swipe left or a pinch, as anywhere.
// A new item (or Rename in a tile's menu) is typed in its own tile (TileTitleField.swift).
// Drag a tile to put it somewhere else among the tiles (rest it on another tile's edge: the others make room; it
// settles into place when let go), or onto the middle of another tile to put it inside that tile's item (the tile
// shows a ring; let go and the item becomes that item's last child), and drag its bottom-right corner to make it
// bigger or smaller. With a pointer (Mac, iPad trackpad) a tile drags at once; with a finger, press and hold a
// moment, then move (a quick swipe scrolls the page; holding still opens the tile's menu). See TileArrange, below.
// Searching, filtering, History and xylophone mode show the outline as a list (they show matches at every level).
// A tile's size follows the number of items under it (TileMosaic, below), and those items are drawn inside it as
// pieces of its own translucent color, two levels deep (TileNest, below). Its shape is chosen in Settings (Appearance
// → Tile shape): rounded tiles with gaps, or rectangles that fill the page edge to edge with a hairline between them.
// Rectangles, and every item's own page, are laid in rows that fill the screen, each tile wide enough to read
// (ConsoleDepth.page).

/// The shape of the Console theme's tiles.
enum ConsoleTileShape: String, CaseIterable, Identifiable {
    case rounded, rectangle
    var id: String { rawValue }
    /// The shape saved in Settings. Rectangle and Tessellation were once two choices; both are now Rectangle, laid
    /// out as the tessellation was.
    init(saved: String?) { self = saved == "tessellation" ? .rectangle : ConsoleTileShape(rawValue: saved ?? "") ?? .rounded }
    var label: String {
        switch self { case .rounded: "Rounded"; case .rectangle: "Rectangle" }
    }
    /// The tile's corner radii.
    var radii: TileNest.Radii {
        switch self {
        case .rounded: TileNest.Radii(topLeading: 22, bottomLeading: 4, bottomTrailing: 22, topTrailing: 4)
        case .rectangle: .zero
        }
    }
    /// The outline drawn for a tile.
    var outline: AnyShape { Self.outline(radii) }
    /// The outline with these corner radii.
    static func outline(_ r: TileNest.Radii) -> AnyShape {
        if r == .zero { return AnyShape(Rectangle()) }
        return AnyShape(UnevenRoundedRectangle(topLeadingRadius: r.topLeading, bottomLeadingRadius: r.bottomLeading, bottomTrailingRadius: r.bottomTrailing, topTrailingRadius: r.topTrailing, style: .continuous))
    }
}

/// What a tile shows about its item besides its title, count and due date: its attachments, links to other items and
/// notes, its status, and the items under it (two levels) for the nest drawn inside it (see `TileNest`).
struct ConsoleTileInfo: Equatable {
    /// Photos, files, web links and results on the item (not links to other items).
    var attachments = 0
    /// Links to other items.
    var links = 0
    var notes = false
    var state: TaskState = .unset
    /// The item is a to-do: a check box starts the bottom row.
    var todo = false
    /// The AI handed it back and it is the user's turn.
    var needsYou = false
    /// How many of the items directly under it are done.
    var doneKids = 0
    /// The open to-dos under it, at every level (`TodoPips`).
    var openTodos = 0
    /// The items under it, and theirs, as nested pieces.
    var nest: [TileNest.Item] = []
    /// The place the item's own page fills, which the pieces are a miniature of.
    var nestPage: CGSize? = nil
}

/// One item as a tile: its title at the top, a small box for each open to-do under it, and along the bottom its due date, its status marks, the number of
/// items under it and what is on it (attachments, links, notes). Colored like the outline's marks (strength by
/// status, darkness by holder), laid over the page translucent; the items under it are pieces of the same color laid inside it, so each
/// level down reads as a deeper piece within the one above (`TileNest`). Done items are struck through.
struct ConsoleTile: View {
    let title: String
    let count: Int
    let done: Bool
    let ai: Bool
    let due: Date?
    let fill: Color
    /// How big the tile is, 1 to 3 (see `TileMosaic`): a bigger tile has room for more avatars. Its text is the same
    /// size as every other tile's.
    var span = 1
    var shape: ConsoleTileShape = .rounded
    /// The tile's corners, when it is a piece of a zoomed item's page (nil: the tile shape's own).
    var radii: TileNest.Radii? = nil
    /// The color of the zoomed item's screen, which the tile lies on (nil: it lies on the canvas).
    var page: Color? = nil
    var info = ConsoleTileInfo()
    /// The people tagged on the item: their avatars at the start of the bottom row.
    var people: [Person] = []
    /// The field the title is being typed in, in the title's place (see `TileTitleField`).
    var editor: AnyView? = nil
    /// The item to offer a shorter title for when its title does not fit (nil: none is offered). See `TileTitle`.
    var offersTitleFor: UUID? = nil
    @Environment(\.colorScheme) private var scheme

    /// The text sizes, the same on every tile whatever its size: the title, the status marks, the rest of the bottom row.
    static let titleStyle = Font.TextStyle.headline
    static let markStyle = Font.TextStyle.caption
    static let detailStyle = Font.TextStyle.caption2

    /// A to-do's check box, and how much of the tile's bottom left corner takes its tap.
    static let checkSize: CGFloat = 15
    static let checkTouch: CGFloat = 44

    /// The glyph beside the number of items under an item: a stack of cards.
    static let childrenSymbol = "rectangle.stack"

    /// The count as the tile shows it: two digits, or a pair of dots for an item with nothing under it.
    static func countLabel(_ count: Int) -> String { count > 0 ? String(format: "%02d", count) : "\u{00B7}\u{00B7}" }

    var body: some View {
        // The ink is chosen for the color most of the tile shows: one layer over the page, or two where pieces sit.
        let ink = PanelPalette.text(on: TileNest.composite(fill, layers: layers, dark: scheme == .dark, over: page ?? .canvas))
        let small = span < 2
        let radii = self.radii ?? shape.radii
        let outline = ConsoleTileShape.outline(radii)
        VStack(alignment: .leading, spacing: 3) {
            // The title starts at the top of every tile, whatever else is on it, so titles line up across the grid.
            Group {
                if let editor { editor }
                else if let id = offersTitleFor, !title.isEmpty { TileTitle(nodeID: id, title: title, done: done) }
                else { Text(title.isEmpty ? "Untitled" : title).strikethrough(done) }
            }
                .font(Appearance.shared.font.font(Self.titleStyle, weight: .bold))
                .lineLimit(nil)   // as many lines as the tile has room for, then cut: never scaled down to fit
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            // The open to-dos under it, a small box for each.
            TodoPips(count: info.openTodos).layoutPriority(1)
            if info.todo || due != nil || hasMarks || hasBadges || count > 0 {
                HStack(spacing: small ? 5 : 8) {
                    // The box is drawn here; the grid lays the button that checks it over it (`checkTouch`).
                    if info.todo {
                        Image(systemName: TodoBox.symbol(done)).font(.system(size: Self.checkSize, weight: .bold)).accessibilityHidden(true)
                    }
                    if !people.isEmpty { AvatarStack(people: people, size: 14, limit: small ? 2 : 3) }
                    if let due {
                        Text(due.formatted(.dateTime.month(.abbreviated).day()).uppercased())
                    }
                    if hasMarks { marks }
                    Spacer(minLength: 0)
                    // The number of items under it, beside the attachments.
                    if count > 0 {
                        HStack(spacing: 1) {
                            Image(systemName: Self.childrenSymbol)
                            Text("\(count)").monospacedDigit()
                        }
                        .accessibilityHidden(true)
                    }
                    badge("paperclip", info.attachments)
                    badge(ItemLink.symbol, info.links)
                    if info.notes { Image(systemName: "text.alignleft").accessibilityHidden(true) }
                }
                .font(.system(Self.detailStyle, design: .default, weight: .bold).width(.condensed))
                .lineLimit(1)
                .layoutPriority(1)
            }
        }
        // In the margin under the bottom row, so it takes no room from the title.
        .overlay(alignment: .bottom) { if count > 0 && info.doneKids > 0 { progress(ink: ink).offset(y: 5) } }
        .foregroundStyle(ink)
        .environment(\.colorScheme, ink == .white ? .dark : .light)   // what is in it reads on the tile, not the screen
        .padding(.horizontal, onPage ? 9 : 12).padding(.vertical, onPage ? 8 : 10)
        // Exactly the size the grid gives it (min 0 as well as max ∞): when its text needs more room than that, the
        // text gives way (the title is cut short), never the tile, which would run into the row below.
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
        .background {
            // The tile, then the items under it inside it: the same color at the same opacity, layer on layer.
            ZStack {
                // A done piece of a page is an outline only, as it was inside the tile.
                if onPage && done { outline.stroke(fill.opacity(TileNest.opacity), lineWidth: 3) }
                else { outline.fill(fill.opacity(TileNest.opacity)) }
                if !info.nest.isEmpty { TileNestView(items: info.nest, page: info.nestPage, fill: fill, radii: radii) }
            }
        }
        // Nothing is drawn outside the tile: a long title is cut at the edge, never laid over the next tile.
        .clipShape(outline)
        .contentShape(outline)
        .accessibilityElement(children: editor == nil ? .ignore : .contain)
        .accessibilityLabel(accessibilityText)
        .accessibilityAddTraits(editor == nil ? .isButton : [])
        .accessibilityHint(editor != nil ? "" : count > 0 ? "Opens it and shows the items under it" : "Opens it")
    }

    private var onPage: Bool { page != nil }
    /// How many layers of the tile's color lie under most of its text: the tile's and its pieces'.
    private var layers: Int { (onPage && done ? 0 : 1) + (info.nest.isEmpty ? 0 : 1) }

    /// Your turn, a status, the AI: in the bottom row, so they never move the title.
    private var marks: some View {
        HStack(spacing: 4) {
            if info.needsYou { Text(AgentJob.needsYouMark) }
            if let s = statusSymbol { Image(systemName: s) }
            if ai { Image(systemName: "sparkles") }
        }
        .font(.system(Self.markStyle, design: .default, weight: .heavy).width(.condensed))
        .accessibilityHidden(true)
    }

    /// Anything for `marks` to show.
    private var hasMarks: Bool { info.needsYou || statusSymbol != nil || ai }

    private var hasBadges: Bool { info.attachments > 0 || info.links > 0 || info.notes || !people.isEmpty }

    /// A status worth seeing from the grid: blocked, waiting for review, or under way.
    private var statusSymbol: String? {
        guard !done else { return nil }
        switch info.state {
        case .blocked: return "exclamationmark.octagon"
        case .review: return "eye"
        case .in_progress: return "circle.lefthalf.filled"
        default: return nil
        }
    }

    @ViewBuilder private func badge(_ symbol: String, _ n: Int) -> some View {
        if n > 0 {
            HStack(spacing: 1) {
                Image(systemName: symbol)
                if n > 1 { Text("\(n)").monospacedDigit() }
            }
            .accessibilityHidden(true)
        }
    }

    /// How many of the items directly under it are done: a hairline along the bottom.
    private func progress(ink: Color) -> some View {
        GeometryReader { g in
            Capsule().fill(ink.opacity(0.2))
                .overlay(alignment: .leading) {
                    Capsule().fill(ink.opacity(0.8)).frame(width: g.size.width * CGFloat(min(info.doneKids, count)) / CGFloat(max(count, 1)))
                }
        }
        .frame(height: 3)
        .accessibilityHidden(true)
    }

    private var accessibilityText: String {
        var parts = [title.isEmpty ? "Untitled" : title]
        if count > 0 { parts.append("\(count) \(count == 1 ? "item" : "items") under it" + (info.doneKids > 0 ? ", \(info.doneKids) done" : "")) }
        if info.openTodos > 0 { parts.append(TodoPips.label(info.openTodos)) }
        if info.todo { parts.append("to-do") }
        if done { parts.append("done") }
        else if info.state == .blocked { parts.append("blocked") }
        else if info.state == .review { parts.append("ready for review") }
        else if info.state == .in_progress { parts.append("in progress") }
        if info.needsYou { parts.append("your turn") }
        if ai { parts.append("with the AI") }
        if let due { parts.append("due " + due.formatted(date: .abbreviated, time: .omitted)) }
        if info.attachments > 0 { parts.append("\(info.attachments) \(info.attachments == 1 ? "attachment" : "attachments")") }
        if info.links > 0 { parts.append("\(info.links) linked \(info.links == 1 ? "item" : "items")") }
        if info.notes { parts.append("has notes") }
        return parts.joined(separator: ", ")
    }
}

// MARK: - The items under a tile, inside it

/// `TileNest`'s geometry is in Shared/TileNest.swift (the widget draws the same nest); these need the outline's items
/// and SwiftUI.
extension TileNest {
    /// The items under `id`, `levels` deep, weighted like the tessellation's tiles (by what is under each, times
    /// `scale`, its size set by hand). `page`: the place an item's own page fills, which gives each its arrangement.
    static func items(under id: UUID, kids: [UUID?: [Node]], levels: Int = maxDepth, page: CGSize = CGSize(width: 360, height: 480), scale: (UUID) -> Double = { _ in 1 }) -> [Item] {
        guard levels > 0 else { return [] }
        return (kids[id] ?? []).map { c in
            Item(weight: Treemap.weight(count: kids[c.id]?.count ?? 0) * scale(c.id), done: c.state == .done,
                 children: items(under: c.id, kids: kids, levels: levels - 1, page: page, scale: scale),
                 page: page)
        }
    }

    /// The weights of the items under `id`, in order.
    static func weights(under id: UUID, kids: [UUID?: [Node]], scale: (UUID) -> Double = { _ in 1 }) -> [Double] {
        (kids[id] ?? []).map { Treemap.weight(count: kids[$0.id]?.count ?? 0) * scale($0.id) }
    }

    /// The color `layers` of `fill` at `opacity` make laid over the canvas (white, or black in dark mode), or over
    /// what the screen shows behind it, `page`.
    static func composite(_ fill: Color, layers: Int, dark: Bool, over page: Color? = nil) -> Color {
        var env = EnvironmentValues()
        env.colorScheme = dark ? .dark : .light
        let r = fill.resolve(in: env)
        let a = 1 - pow(1 - opacity * Double(r.opacity), Double(max(0, layers)))
        let under = (page ?? (dark ? Color.black : Color.white)).resolve(in: env)
        func mix(_ c: Float, _ bg: Float) -> Double { Double(c) * a + Double(bg) * (1 - a) }
        return Color(red: mix(r.red, under.red), green: mix(r.green, under.green), blue: mix(r.blue, under.blue))
    }
}

/// Draws a tile's nest of pieces (`TileNest`) in the tile's color.
struct TileNestView: View {
    let items: [TileNest.Item]
    var page: CGSize? = nil
    let fill: Color
    /// The tile's corner radii, which the pieces in its corners follow.
    var radii = TileNest.Radii.zero

    var body: some View {
        Canvas { ctx, size in
            let color = fill.opacity(TileNest.opacity)
            for b in TileNest.boxes(items, page: page, in: CGRect(origin: .zero, size: size), radii: radii) {
                let r = b.radii
                let path = UnevenRoundedRectangle(topLeadingRadius: r.topLeading, bottomLeadingRadius: r.bottomLeading,
                                                  bottomTrailingRadius: r.bottomTrailing, topTrailingRadius: r.topTrailing,
                                                  style: .continuous).path(in: b.rect)
                if b.done {
                    ctx.stroke(path, with: .color(color), lineWidth: 1.5)
                } else {
                    ctx.fill(path, with: .color(color))
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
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

    /// The gap between tiles, the narrowest a cell gets (unless there is only one across), and the lowest a row gets.
    static let spacing: CGFloat = 8
    static let minCell: CGFloat = 140
    static let minRow: CGFloat = 96
    /// The shape tiles are kept near: this many times as wide as high.
    private static let tileShape = 1.25

    /// The cells a tile covers.
    struct Cell: Equatable {
        var column: Int, row: Int, across: Int, down: Int
    }

    /// The tiles' cells, with each tile grown into the empty cells beside and below it, so none are left at the end of
    /// a row (as far as whole tiles allow).
    static func filled(spans: [Int], columns: Int) -> [Cell] {
        let cols = max(1, columns)
        var cells = zip(place(spans: spans, columns: cols), spans).map { at, raw in
            let s = min(max(1, raw), cols)
            return Cell(column: at.column, row: at.row, across: s, down: s)
        }
        let rows = cells.map { $0.row + $0.down }.max() ?? 0
        var taken = Array(repeating: Array(repeating: false, count: cols), count: rows)
        func mark(_ c: Cell) { for y in c.row..<(c.row + c.down) { for x in c.column..<(c.column + c.across) { taken[y][x] = true } } }
        cells.forEach(mark)
        // Sideways first, so the last row runs to the edge.
        for i in cells.indices {
            var c = cells[i]
            while c.column + c.across < cols, (c.row..<(c.row + c.down)).allSatisfy({ !taken[$0][c.column + c.across] }) { c.across += 1 }
            while c.column > 0, (c.row..<(c.row + c.down)).allSatisfy({ !taken[$0][c.column - 1] }) { c.column -= 1; c.across += 1 }
            cells[i] = c
            mark(c)
        }
        // Then down, where a gap is left under a tile.
        for i in cells.indices {
            var c = cells[i]
            while c.row + c.down < rows, (c.column..<(c.column + c.across)).allSatisfy({ !taken[c.row + c.down][$0] }) { c.down += 1 }
            cells[i] = c
            mark(c)
        }
        return cells
    }

    /// A level's tiles, laid out in a place.
    struct Plan: Equatable {
        var columns = 1
        var rects: [CGRect] = []
        var height: CGFloat = 0
    }

    /// The tiles across all of `width` and down all of `room` (what is left of the screen; taller, and scrolled, if the
    /// rows need more; nil: no place to fill, so rows take the height that suits their width). Of the numbers of
    /// columns that fit, the one that keeps the tiles nearest a good shape: a few tiles on a wide window are a few big
    /// ones, not a row of narrow strips.
    static func plan(spans: [Int], width: CGFloat, filling room: CGFloat?) -> Plan {
        guard !spans.isEmpty, width > 0 else { return Plan() }
        var best = Plan(), least = Double.infinity
        for cols in 1...columns(width: width, minCell: minCell, spacing: spacing) {
            let cells = filled(spans: spans, columns: cols)
            let rows = CGFloat(cells.map { $0.row + $0.down }.max() ?? 1)
            let cell = (width - spacing * CGFloat(cols - 1)) / CGFloat(cols)
            let row = room.map { max(minRow, ($0 - spacing * (rows - 1)) / rows) } ?? max(minRow, cell * 0.62)
            let height = rows * row + (rows - 1) * spacing
            let rects = cells.map { c in
                CGRect(x: CGFloat(c.column) * (cell + spacing), y: CGFloat(c.row) * (row + spacing),
                       width: CGFloat(c.across) * (cell + spacing) - spacing, height: CGFloat(c.down) * (row + spacing) - spacing)
            }
            let off = rects.reduce(0.0) { $0 + pow(log(Double($1.width / $1.height) / tileShape), 2) } / Double(rects.count)
            let empty = 1 - Double(cells.reduce(0) { $0 + $1.across * $1.down }) / (Double(cols) * Double(rows))
            // Bigger tiles cut down to fit the columns lose what their size says.
            let cutDown = Double(spans.filter { $0 > cols }.count) / Double(spans.count)
            // Scrolling, or (with no place to fill) height used.
            let long = room.map { $0 > 0 ? max(0, Double(height / $0) - 1) : Double(height / width) } ?? Double(height / width) * 0.1
            let cost = off + empty * 2 + cutDown + long
            if cost < least { least = cost; best = Plan(columns: cols, rects: rects, height: height) }
        }
        return best
    }

    /// How many columns fit in `width`, for cells at least `minCell` wide.
    static func columns(width: CGFloat, minCell: CGFloat, spacing: CGFloat) -> Int {
        max(1, Int((width + spacing) / (minCell + spacing)))
    }
}

/// A tile's span, read by `MosaicLayout`.
struct TileSpanKey: LayoutValueKey { static let defaultValue = 1 }

/// Lays tiles out as `TileMosaic.plan` says: across the whole width, and down all of `room`.
struct MosaicLayout: Layout {
    /// The height the rows fill, if they need no more than that (nil: they take only what they need).
    var room: CGFloat? = nil

    private func plan(_ width: CGFloat, _ subviews: Subviews) -> TileMosaic.Plan {
        TileMosaic.plan(spans: subviews.map { $0[TileSpanKey.self] }, width: width, filling: room)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? (TileMosaic.minCell * 3 + TileMosaic.spacing * 2)
        return CGSize(width: width, height: plan(width, subviews).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (v, r) in zip(subviews, plan(bounds.width, subviews).rects) {
            v.place(at: CGPoint(x: bounds.minX + r.minX, y: bounds.minY + r.minY), proposal: ProposedViewSize(r.size))
        }
    }
}

// MARK: - Back swipe

/// The outline's up-a-level swipe, on the whole page: a swipe left (quick, or in the grid slow and long) goes up one
/// level; on iPhone/iPad, so does a swipe in from the left edge of the screen, in Outline and Console. Reports the drag as it goes (for the arrow, `arrow`, drawn at the right edge) and whether it counted when it
/// ends. (On the Mac, Back and Forward through where the outline has been are HistoryNavigation's.)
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
            // A swipe in from the left edge of the screen goes up a level too. Off with nowhere to go up to, so a row
            // pulled right from the edge still indents there.
            .gesture(LeftEdgePanGesture(enabled: canGoBack, onChanged: { _ in }, onEnded: { t, vx in
                if canGoBack && OutlineView.isEdgeSwipeUp(dx: t.width, dy: t.height, vx: vx) { ended(true) }
            }))
            #else
            .simultaneousGesture(DragGesture(minimumDistance: 20)
                .onChanged { v in changed(v.translation) }
                .onEnded { v in ended(isBack(v)) })
            #endif
            .overlay(alignment: .trailing) { arrow }
    }

    #if os(macOS)
    /// A quick swipe (by where the drag was heading), or a slow long one where those count.
    private func isBack(_ v: DragGesture.Value) -> Bool {
        if OutlineView.isBackSwipe(v) { return true }
        let t: CGSize = v.translation
        return OutlineView.isBackSwipe(dx: t.width, dy: t.height, vx: 0, allowSlow: allowSlow)
    }
    #endif
}

// MARK: - Moving items

/// Move To: the whole outline in a sheet, as the main view orders it. Tap an item to move the one being moved under
/// it (as its last item), or "Top level". The item being moved and everything under it can't be picked; neither can
/// where it already is.
struct MovePicker: View {
    static let symbol = "arrow.up.and.down.and.arrow.left.and.right"
    /// The item being moved.
    let nodeID: UUID
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @Query(sort: [SortDescriptor(\Node.position), SortDescriptor(\Node.createdAt)]) private var all: [Node]
    @State private var search = ""

    struct Row: Identifiable {
        let node: Node
        let depth: Int
        let color: Color
        /// The item being moved, or an item under it.
        let isOwn: Bool
        var id: UUID { node.id }
    }

    private var terms: [String] { search.lowercased().split(whereSeparator: { $0.isWhitespace }).map(String.init) }

    /// The outline, top to bottom. With a search: matching items and their ancestors.
    private var rows: [Row] {
        let look = Appearance.shared
        let kids = Dictionary(grouping: all, by: { $0.parentID }).mapValues { $0.sorted { ($0.position, $0.createdAt) < ($1.position, $1.createdAt) } }
        let terms = self.terms
        let colors = Store(ctx).itemColors()
        func matches(_ n: Node) -> Bool { let t = n.title.lowercased(); return terms.allSatisfy { t.contains($0) } }
        func subtreeMatches(_ n: Node) -> Bool { matches(n) || (kids[n.id] ?? []).contains { subtreeMatches($0) } }
        var out: [Row] = []
        func walk(_ n: Node, _ depth: Int, own: Bool) {
            guard depth < 64 else { return }   // a parent loop in bad data must not hang the view
            if !terms.isEmpty && !subtreeMatches(n) { return }
            let isOwn = own || n.id == nodeID
            let sibling = look.varied ? ((kids[n.parentID] ?? []).firstIndex { $0.id == n.id } ?? 0) : 0
            out.append(Row(node: n, depth: depth, color: look.itemColor(depth: depth, state: n.isProject ? .todo : n.state, assignee: n.isProject ? .human : n.assignee, sibling: sibling, picked: colors[n.id]), isOwn: isOwn))
            for c in kids[n.id] ?? [] { walk(c, depth + 1, own: isOwn) }
        }
        for top in kids[nil] ?? [] { walk(top, 0, own: false) }
        return out
    }

    var body: some View {
        let rows = self.rows
        let moving = all.first { $0.id == nodeID }
        let name = moving.map { $0.title.isEmpty ? "New item" : $0.title } ?? ""
        let current = moving?.parentID
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        Text("Tap the item to put \u{201C}\(name)\u{201D} under. It goes after the items already there.")
                            .font(Appearance.shared.font.font(.caption)).foregroundStyle(Color.ink.opacity(0.55))
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, StatusBar.margin).padding(.bottom, 8)
                        if search.isEmpty {
                            place(title: "Top level", depth: 0, color: Color.ink.opacity(0.5), pickable: current != nil, here: current == nil, bold: true) { pick(nil) }
                        }
                        ForEach(rows) { r in
                            let untitled = r.node.title.trimmingCharacters(in: .whitespaces).isEmpty
                            place(title: untitled ? "New item" : r.node.title, depth: r.depth, color: r.color,
                                  pickable: !r.isOwn && r.id != current, here: r.id == current, own: r.id == nodeID, bold: r.node.isProject) { pick(r.id) }
                                .id(r.id)
                        }
                        if rows.isEmpty {
                            Text(search.isEmpty ? "No items" : "No matches").foregroundStyle(Color.ink.opacity(0.5))
                                .frame(maxWidth: .infinity).padding(.top, 40)
                        }
                    }
                    .padding(.trailing, 16).padding(.top, 8).padding(.bottom, 24)
                }
                .background(Color.canvas)
                .onAppear { proxy.scrollTo(nodeID, anchor: .center) }
            }
            .searchable(text: $search, prompt: "Find an item")
            .navigationTitle("Move To")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
        }
        #if os(macOS)
        .frame(minWidth: 520, minHeight: 560)
        #endif
    }

    /// One place in the outline: its mark, indented by level, and its text.
    private func place(title: String, depth: Int, color: Color, pickable: Bool, here: Bool, own: Bool = false, bold: Bool = false, action: @escaping () -> Void) -> some View {
        let font = Appearance.shared.font.font(.body)
        return HStack(spacing: 10) {
            Capsule().fill(color).frame(width: 22, height: 12)
                .overlay { if own { Capsule().strokeBorder(Color.ink, lineWidth: 1.5).padding(-3) } }
            Text(title)
                .font(bold ? font.weight(.semibold) : font)
                .foregroundStyle(Color.ink.opacity(pickable ? 1 : 0.4))
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            if here {
                Text("HERE NOW").font(PanelPalette.label(.caption2)).foregroundStyle(Color.ink.opacity(0.55))
            } else if own {
                Text("MOVING").font(PanelPalette.label(.caption2)).foregroundStyle(Color.ink.opacity(0.55))
            }
        }
        .padding(.leading, StatusBar.margin + CGFloat(depth) * 18)
        .padding(.vertical, 8)
        .contentShape(Rectangle())
        .onTapGesture { if pickable { action() } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title + (here ? ", where it is now" : own ? ", the item being moved" : ""))
        .accessibilityAddTraits(pickable ? .isButton : [])
        .accessibilityAction { if pickable { action() } }
    }

    private func pick(_ parentID: UUID?) {
        let store = Store(ctx)
        guard let n = store.node(nodeID) else { dismiss(); return }
        withAnimation(.snappy(duration: 0.25)) { if store.moveToEnd(n, under: parentID) { store.save() } }
        dismiss()
    }
}

// MARK: - Dragging and resizing tiles

/// The arithmetic of dragging a tile to a new place among the tiles, and of dragging its corner to resize it.
enum TileArrange {
    /// The step of the path under `point`, a little outside its edges included (the steps are small), or nil.
    static func pathDrop(at point: CGPoint, steps: [PathDrop], frames: [PathDrop: CGRect]) -> PathDrop? {
        steps.first { frames[$0]?.insetBy(dx: -3, dy: -3).contains(point) == true }
    }

    /// Mosaic gap between tiles (MosaicLayout's spacing).
    static let spacing: CGFloat = TileMosaic.spacing
    /// The largest span a tile can be dragged to (MosaicLayout still keeps it within the grid's columns).
    static let maxSpan = 4
    /// The smallest and largest a tessellation tile's area can be scaled to by hand.
    static let weightRange: ClosedRange<Double> = 0.25...10

    /// `order` with `id` taken out and put back at `index` (clamped to the ends).
    static func moving(_ id: UUID, to index: Int, in order: [UUID]) -> [UUID] {
        var out = order.filter { $0 != id }
        guard out.count < order.count else { return order }
        out.insert(id, at: max(0, min(index, out.count)))
        return out
    }

    /// Where the dragged tile goes when its center is at `point`: the place of the other tile under the point (in
    /// its middle, not near its edges, so two tiles don't trade places back and forth), or nil when over none.
    static func target(for point: CGPoint, dragged: UUID, order: [UUID], frames: [UUID: CGRect]) -> Int? {
        for (i, id) in order.enumerated() where id != dragged {
            guard let f = frames[id] else { continue }
            if f.insetBy(dx: f.width * 0.15, dy: f.height * 0.15).contains(point) { return i }
        }
        return nil
    }

    /// How far in from each side (as a share of the tile's width and height) the middle of a tile starts: the
    /// dragged tile's center there drops it into that tile.
    static let intoInset: CGFloat = 0.28
    /// How long the dragged tile's center rests on another tile's edge before the tiles make room, so a drag
    /// passing over a tile (on its way to the middle of another) doesn't push tiles around.
    static let besideDelay: Duration = .milliseconds(250)

    /// What dropping a tile would do, by where its center is over another tile.
    enum Drop: Equatable {
        /// Into that tile's item, as its last child (the center is in the tile's middle).
        case into(UUID)
        /// Into that tile's place among the tiles (the center is in the tile, off its middle and its very edge).
        case beside(UUID)
    }

    /// What dropping the dragged tile with its center at `point` would do, or nil when over no other tile (or in
    /// the gap, or at a tile's very edge, so two tiles don't trade places back and forth).
    static func drop(for point: CGPoint, dragged: UUID, order: [UUID], frames: [UUID: CGRect]) -> Drop? {
        for id in order where id != dragged {
            guard let f = frames[id] else { continue }
            if f.insetBy(dx: f.width * intoInset, dy: f.height * intoInset).contains(point) { return .into(id) }
            if f.insetBy(dx: f.width * 0.15, dy: f.height * 0.15).contains(point) { return .beside(id) }
        }
        return nil
    }

    /// The dragged item's new position among all its siblings (`siblings`, in outline order, which may include items
    /// not shown as tiles), after the tiles were put in `order`: just before the tile that now follows it, or just
    /// after the one before it. Positions count the siblings without the item itself (as Store.move does).
    static func siblingPosition(of id: UUID, order: [UUID], siblings: [UUID]) -> Int {
        let others = siblings.filter { $0 != id }
        guard let at = order.firstIndex(of: id) else { return siblings.firstIndex(of: id) ?? others.count }
        for next in order[(at + 1)...] { if let p = others.firstIndex(of: next) { return p } }
        for prev in order[..<at].reversed() { if let p = others.firstIndex(of: prev) { return p + 1 } }
        return siblings.firstIndex(of: id) ?? others.count
    }

    /// A mosaic tile's span after its corner was dragged by `translation`, from `base` cells across in a tile of
    /// `size`: one cell more (or less) for each cell's width and height dragged out (or in), on average.
    static func span(base: Int, size: CGSize, translation: CGSize) -> Int {
        let b = max(1, base)
        let stepW = (size.width + spacing) / CGFloat(b), stepH = (size.height + spacing) / CGFloat(b)
        guard stepW > 0, stepH > 0 else { return b }
        let grow = (translation.width / stepW + translation.height / stepH) / 2
        return min(maxSpan, max(1, b + Int(grow.rounded())))
    }

    /// A tessellation tile's area scale after its corner was dragged by `translation`, from `base` in a tile of
    /// `size`: scaled by how much the dragged corner grows (or shrinks) the tile's area.
    static func weight(base: Double, size: CGSize, translation: CGSize) -> Double {
        guard size.width > 0, size.height > 0 else { return base }
        let w = max(1, size.width + translation.width), h = max(1, size.height + translation.height)
        let scaled = base * Double(w * h / (size.width * size.height))
        return min(weightRange.upperBound, max(weightRange.lowerBound, (scaled * 20).rounded() / 20))
    }
}

/// Tile sizes set by hand (dragging a tile's corner), kept on this device. A mosaic tile keeps a span; a
/// tessellation tile keeps a scale on its area. Items without one are sized by what is under them.
@MainActor @Observable
final class TileSizes {
    static let shared = TileSizes()
    private let defaults: UserDefaults
    private(set) var spans: [UUID: Int] = [:]
    private(set) var weights: [UUID: Double] = [:]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        spans = Self.read(defaults, "consoleTileSpans")
        weights = Self.read(defaults, "consoleTileWeights")
    }

    func span(_ id: UUID) -> Int? { spans[id] }
    func weight(_ id: UUID) -> Double? { weights[id] }
    func hasSize(_ id: UUID) -> Bool { spans[id] != nil || weights[id] != nil }

    func setSpan(_ span: Int?, for id: UUID) {
        spans[id] = span.map { min(TileArrange.maxSpan, max(1, $0)) }
        Self.write(defaults, "consoleTileSpans", spans)
    }
    func setWeight(_ weight: Double?, for id: UUID) {
        weights[id] = weight.map { min(TileArrange.weightRange.upperBound, max(TileArrange.weightRange.lowerBound, $0)) }
        Self.write(defaults, "consoleTileWeights", weights)
    }
    /// Back to sized by what is under it.
    func reset(_ id: UUID) {
        setSpan(nil, for: id)
        setWeight(nil, for: id)
    }

    private static func read<V: Codable>(_ d: UserDefaults, _ key: String) -> [UUID: V] {
        guard let data = d.data(forKey: key), let raw = try? JSONDecoder().decode([String: V].self, from: data) else { return [:] }
        return Dictionary(uniqueKeysWithValues: raw.compactMap { k, v in UUID(uuidString: k).map { ($0, v) } })
    }
    private static func write<V: Codable>(_ d: UserDefaults, _ key: String, _ values: [UUID: V]) {
        let raw = Dictionary(uniqueKeysWithValues: values.map { ($0.key.uuidString, $0.value) })
        d.set(try? JSONEncoder().encode(raw), forKey: key)
    }
}

/// A tile being dragged to a new place: where it started (in the grid), how far it has moved, and the order the
/// tiles would take if it were dropped now.
struct TileDragState: Equatable {
    let id: UUID
    let start: CGRect
    /// Where on the tile it was picked up.
    var grab: CGPoint = .zero
    var translation: CGSize = .zero
    var order: [UUID]
    /// Picked up (scaled up, with a shadow); false while it is set down.
    var lifted = false
    /// Where it lands when dropped (its place in the grid, or the middle of the tile it goes into), once let go.
    var landing: CGRect? = nil
    /// The tile it would go into if dropped now (its center is over that tile's middle).
    var into: UUID? = nil
    /// The step of the path above the grid it would go to if dropped now (the finger or pointer is on it).
    var path: PathDrop? = nil
    /// Where the finger or pointer is, in the grid.
    var pointer: CGPoint { CGPoint(x: start.minX + grab.x + translation.width, y: start.minY + grab.y + translation.height) }
    /// The tile whose edge its center is resting on: the tiles make room once it has rested there a moment.
    var beside: UUID? = nil
}

/// A tile whose corner is being dragged: its span or area scale before, and now.
struct TileResizeState: Equatable {
    let id: UUID
    let start: CGRect
    let baseSpan: Int
    let baseWeight: Double
    var span: Int
    var weight: Double
}

/// The animations of moving and resizing tiles.
enum TileMotion {
    /// Picking a tile up: quick, a little give.
    static let lift = Animation.spring(response: 0.26, dampingFraction: 0.68)
    /// The other tiles making room as a tile is dragged over them.
    static let reflow = Animation.spring(response: 0.38, dampingFraction: 0.82)
    /// Setting a tile down in its new place.
    static let drop = Animation.spring(response: 0.34, dampingFraction: 0.8)
    /// A tile growing or shrinking as its corner is dragged, and settling when let go.
    static let resize = Animation.spring(response: 0.32, dampingFraction: 0.78)
}

/// Where a dragged tile will land: an outline of the tile, dashed.
struct TileSlot: View {
    let outline: AnyShape
    var body: some View {
        outline
            .stroke(Color.ink.opacity(0.35), style: StrokeStyle(lineWidth: 2, dash: [6, 5]))
            .background(Color.ink.opacity(0.05), in: outline)
            .accessibilityHidden(true)
    }
}

/// A step of the path above the grid, as a place to drop a tile: the top level, or an item.
enum PathDrop: Hashable {
    case top
    case item(UUID)
    /// The item the dropped one goes under (nil: the top level).
    var parentID: UUID? { if case .item(let id) = self { id } else { nil } }
}

/// On the tile a dragged tile would go into: a ring just inside its edge and a mark in its middle.
struct TileIntoMark: View {
    let outline: AnyShape
    let ink: Color
    var body: some View {
        outline
            .stroke(ink.opacity(0.85), lineWidth: 3)
            .padding(1.5)
            .overlay {
                Image(systemName: "arrow.down.right.and.arrow.up.left")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(ink.opacity(0.85))
                    .padding(10)
                    .background(.ultraThinMaterial, in: Circle())
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// The handle in a tile's bottom-right corner: drag it to make the tile bigger or smaller.
struct TileResizeGrip: View {
    let ink: Color
    var body: some View {
        Canvas { ctx, size in
            var p = Path()
            for k in [0.35, 0.65, 0.95] {
                p.move(to: CGPoint(x: size.width * k, y: size.height - 3))
                p.addLine(to: CGPoint(x: size.width - 3, y: size.height * k))
            }
            ctx.stroke(p, with: .color(ink.opacity(0.75)), style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
        }
        .frame(width: 16, height: 16)
        .padding(6)
        .contentShape(Rectangle())
        #if os(macOS)
        .pointerStyle(.frameResize(position: .bottomTrailing))
        #endif
        .help("Drag to resize")
        .accessibilityLabel("Resize")
    }
}

/// A drag on a tile (or its resize handle) that starts as soon as it moves, with no press and hold. On the Mac and
/// for an iPad's pointer it always works; a finger drags a resize handle (`touch`) at once, and a tile after
/// pressing and holding a moment (TileHoldGesture), so a quick swipe on a tile still scrolls the page. `first`: this drag goes ahead of any other drag on the views around it.
struct TilePan: ViewModifier {
    var touch: Bool
    var first = false
    /// The drag has started; where on the view it did.
    let began: (CGPoint) -> Void
    let changed: (CGSize) -> Void
    let ended: (Bool) -> Void
    #if os(macOS)
    @State var active = false
    #endif

    func body(content: Content) -> some View {
        #if os(iOS)
        if touch {
            content.gesture(TilePanGesture(touch: true, first: first, onBegan: began, onChanged: changed, onEnded: ended))
        } else {
            // A pointer drags at once; a finger presses and holds a moment first (a swipe scrolls the page).
            content
                .gesture(TilePanGesture(touch: false, first: first, onBegan: began, onChanged: changed, onEnded: ended))
                .gesture(TileHoldGesture(onBegan: began, onChanged: changed, onEnded: ended))
        }
        #else
        let drag = DragGesture(minimumDistance: 6)
            .onChanged { v in
                if !active { active = true; began(v.startLocation) }
                changed(v.translation)
            }
            .onEnded { _ in
                if active { active = false; ended(false) }
            }
        if first { content.highPriorityGesture(drag) } else { content.gesture(drag) }
        #endif
    }
}
