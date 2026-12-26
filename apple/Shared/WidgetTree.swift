import Foundation

// How the widget colors and arranges items, by the same rules as the app: an item's color as a tile and as a page
// (OutlineView's `colorSlot`, Appearance's `itemColor`), and the items drawn inside a tile (`TileNest`).

/// The snapshot's items by parent and by id, read once for a drawing.
struct WidgetTree {
    let s: WidgetSnapshot
    private let kids: [UUID?: [WidgetItem]]
    private let byID: [UUID: WidgetItem]

    init(_ s: WidgetSnapshot) {
        self.s = s
        kids = Dictionary(grouping: s.items, by: \.parent)
        byID = Dictionary(s.items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    }

    func item(_ id: UUID) -> WidgetItem? { byID[id] }
    func children(of id: UUID?) -> [WidgetItem] { kids[id] ?? [] }
    /// The to-dos under `id` whose box is not checked, at every level below it.
    func openTodos(under id: UUID) -> Int { TodoPips.open(under: id, kids: kids, id: { $0.id }, isOpen: { $0.isTodo && !$0.isDone }) }

    /// The items from the top level down to `id`, `id` last. Empty for the whole outline.
    func path(to id: UUID?) -> [WidgetItem] {
        var out: [WidgetItem] = []
        var next = id
        while let x = next, let i = byID[x], out.count < 64 { out.append(i); next = i.parent }
        return out.reversed()
    }

    // MARK: Colors

    /// Neighbors take different colors at every level, as the app's `varied`: with a palette (which comes with its page
    /// color), not with custom colors.
    private var varied: Bool { s.canvas != nil }

    /// The place in the palette of an item at this level (Console: in this color slot), as the app's `paletteIndex`.
    func paletteIndex(depth: Int, sibling: Int = 0) -> Int {
        varied ? max(depth, 0) * ColorSuite.levelStep(count: s.levelColors.count) + max(sibling, 0) : max(depth, 0)
    }
    /// The color slot that shows the color picked by hand at `picked`, as the app's `colorSlot(showing:)`.
    func slot(showing picked: Int) -> Int {
        let n = max(s.levelColors.count, 1), want = ((picked % n) + n) % n
        return (0..<n).first { paletteIndex(depth: $0) % n == want } ?? want
    }
    /// The item's color slot in the Console, the same as a tile and as a page: by its place among its siblings,
    /// counted on from its parent's, unless a color was picked for it.
    func slot(of id: UUID) -> Int {
        var slot: Int? = nil
        for i in path(to: id) {
            let index = children(of: i.parent).firstIndex { $0.id == i.id } ?? 0
            slot = i.color.map { self.slot(showing: $0) } ?? ConsoleDepth.colorSlot(parent: slot, index: index, colors: s.levelColors.count)
        }
        return slot ?? 0
    }
    /// The palette place of an item in a list: by its level and, in a varied scheme, its place among its siblings.
    func listIndex(of item: WidgetItem, level: Int) -> Int {
        if let picked = item.color { return picked }
        guard varied else { return max(level, 0) }
        return paletteIndex(depth: level, sibling: children(of: item.parent).firstIndex { $0.id == item.id } ?? 0)
    }

    // MARK: Tiles

    /// A tile's share of the widget. Bigger with more under it, but by the square root and from a floor, so an item
    /// with nothing under it still gets a tile big enough to read (the app's linear weights make those slivers here).
    static func weight(count: Int) -> Double { 4 + Double(max(0, count)).squareRoot() }
    /// Tiles are kept near this many times as wide as high, not square: a widget is small, and titles need width.
    static let wide: CGFloat = 1.6
    /// The shape to arrange tiles with (`ConsoleDepth.arrange`) in a place of this size: narrowed by `wide`, which
    /// stretching it back to the place gives the tiles.
    static func aspect(width: CGFloat, height: CGFloat) -> CGFloat { width / max(1, height) / wide }

    /// `title` with each word that is wider than the line cut short ("Quarterl… taxes"), so none is broken over two
    /// lines and the words after it still show. Widths are estimated, for bold text of this size.
    static func fitted(_ title: String, size: CGFloat, width: CGFloat) -> String {
        /// About how wide a letter is, as a share of the text's size.
        func wide(_ c: Character) -> CGFloat {
            if "iljtfrI.,:;'!|()-".contains(c) { return 0.35 }
            if "mwMW".contains(c) { return 0.9 }
            return c.isUppercase ? 0.68 : 0.6
        }
        let room = width / size
        return title.split(separator: " ", omittingEmptySubsequences: false)
            .map { word -> String in
                guard word.reduce(0, { $0 + wide($1) }) > room else { return String(word) }
                var used: CGFloat = 0.8   // the ellipsis
                let start = word.prefix { used += wide($0); return used <= room }
                return (start.isEmpty ? word.prefix(1) : start) + "\u{2026}"
            }
            .joined(separator: " ")
    }

    /// The items drawn inside the tile of `id`: what the widget shows when it is opened there (its first page of
    /// `limit`), in the same arrangement, on a page of the shape `aspect`.
    func nest(under id: UUID, showDone: Bool, limit: Int, aspect: CGFloat, levels: Int = TileNest.maxDepth) -> [TileNest.Item] {
        guard levels > 0 else { return [] }
        return shown(under: id, showDone: showDone).prefix(limit).map { c in
            TileNest.Item(weight: Self.weight(count: c.childCount), done: c.isDone,
                          children: nest(under: c.id, showDone: showDone, limit: limit, aspect: aspect, levels: levels - 1),
                          aspect: aspect)
        }
    }
    /// The items a widget lists under `id`: done ones only with `showDone`, or while something under them is open
    /// (as `WidgetSnapshot.outlineRows`).
    private func shown(under id: UUID, showDone: Bool) -> [WidgetItem] {
        func keep(_ i: WidgetItem) -> Bool { showDone || !i.isDone || children(of: i.id).contains(where: keep) }
        return children(of: id).filter(keep)
    }
}

/// An item's own shade of its palette color, the same numbers as the app's `Appearance.itemColor`: strength by
/// status, darkness by holder. Top-level items have neither.
struct ItemShade: Equatable {
    /// How far toward white, then how much of what is left.
    var pale = 0.0, darker = 1.0

    init(state: String, holder: String, top: Bool) {
        guard !top else { return }
        switch state { case "none": pale = 0.3; case "done": pale = 0.6; default: break }
        switch holder { case "ai": darker = 0.66; case "shared": darker = 0.83; default: break }
    }
    init(_ i: WidgetItem) { self.init(state: i.state, holder: i.holder, top: i.parent == nil) }

    func channel(_ c: Double) -> Double { (c + (1 - c) * pale) * darker }
    /// The strength of a gray, which has no shades of its own.
    static func isGray(_ r: Double, _ g: Double, _ b: Double) -> Bool {
        let mx = max(r, g, b)
        return mx == 0 || (mx - min(r, g, b)) / mx < 0.08
    }
    var grayOpacity: Double { (1 - pale * 0.8) * (darker < 1 ? 1 : 0.8) }
}
