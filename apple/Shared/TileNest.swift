import CoreGraphics

// The geometry of the items drawn inside a Console tile, shared by the app (ConsoleGrid) and the widget.

/// The items under a tile drawn inside it: each a piece of the tile's own color at the tile's own opacity, laid in
/// proportion to what is under it (the tessellation's arithmetic), and the items under those inside them in turn.
/// Because each piece is the same translucent color laid over the one it is in, every level down shows a little
/// deeper than the level above. Done items are an outline only.
enum TileNest {
    /// The opacity of the tile and of every piece in it.
    static let opacity = 0.7
    /// Levels drawn inside a tile: the items under it, and the items under those.
    static let maxDepth = 2
    /// The most pieces drawn at one level inside one piece (the rest are left out; the count says how many).
    static let maxPerLevel = 24
    /// The one gutter used everywhere in a tile: from the tile's edge to its pieces, between pieces, and from a
    /// piece's edge to the pieces inside it.
    static let gutter: CGFloat = 5
    /// The corner radius of every tile, all four corners: the same as the blocks the nav and the logo stand on.
    static let tileRadius: CGFloat = 20
    /// The least corner radius of a piece inside a tile.
    static let pieceRadius: CGFloat = 3
    /// The corner radius of a piece of this size in a tile (or piece) with corner radius `outer`: one gutter less, so
    /// the gutter stays even around the bend. Never so round that a small piece turns into an oval.
    static func pieceRadius(in outer: CGFloat, size: CGSize, gutter: CGFloat = gutter) -> CGFloat {
        capped(max(pieceRadius, outer - gutter), size: size)
    }
    /// `radius`, or less on something too small for it: a third of its shorter side, so its sides stay straight.
    static func capped(_ radius: CGFloat, size: CGSize) -> CGFloat { min(radius, min(size.width, size.height) / 3) }

    struct Item: Equatable {
        var weight: Double
        var done = false
        var children: [Item] = []
        /// The place the item's own page fills in the app, whose arrangement its pieces keep here in miniature
        /// (`ConsoleDepth.page`).
        var page: CGSize? = nil
        /// The same in the widget: the shape (width over height) of the place its page fills (`ConsoleDepth.arrange`).
        /// Neither: arranged to suit the piece they are in.
        var aspect: CGFloat? = nil
    }

    struct Box: Equatable {
        var rect: CGRect
        /// 1 for an item directly under the tile, 2 for one under that.
        var depth: Int
        var done: Bool
        /// Its corner radius, the same at all four corners.
        var radius: CGFloat = 0
    }

    /// The pieces for `items` inside `container` (the tile, or the piece they are in, with its corner radius `radius`),
    /// each level inside the piece above it, one `gutter` from the container's edge and from each other. Pieces too
    /// small to see are left out.
    static func boxes(_ items: [Item], page: CGSize? = nil, aspect: CGFloat? = nil, in container: CGRect, radius: CGFloat = 0, depth: Int = 1,
                      gutter: CGFloat = gutter, minSide: CGFloat = 5) -> [Box] {
        let area = container.insetBy(dx: gutter / 2, dy: gutter / 2)
        guard depth <= maxDepth, !items.isEmpty, area.width >= minSide + gutter, area.height >= minSide + gutter else { return [] }
        // A miniature of a page has every item arranged, as on the page.
        let shown = page == nil && aspect == nil ? Array(items.prefix(maxPerLevel)) : items
        let weights = shown.map { max(0.01, $0.weight) }
        let units = page.map { ConsoleDepth.page(weights, in: $0).units } ?? aspect.map { ConsoleDepth.arrange(weights, aspect: $0) }
        let rects = units.map { units in
            units.map {
                CGRect(x: area.minX + $0.minX * area.width, y: area.minY + $0.minY * area.height, width: $0.width * area.width, height: $0.height * area.height)
            }
        } ?? Treemap.layout(weights, in: area)
        var out: [Box] = []
        for (item, r) in zip(shown, rects) {
            let piece = r.insetBy(dx: gutter / 2, dy: gutter / 2)
            guard piece.width >= minSide, piece.height >= minSide else { continue }
            let pr = pieceRadius(in: radius, size: piece.size, gutter: gutter)
            out.append(Box(rect: piece, depth: depth, done: item.done, radius: pr))
            out += boxes(item.children, page: item.page, aspect: item.aspect, in: piece, radius: pr, depth: depth + 1, gutter: gutter, minSide: minSide)
        }
        return out
    }
}
