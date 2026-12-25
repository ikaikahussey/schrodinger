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
    /// The corner radius of a piece's corners that are not in a corner of the piece around it.
    static let pieceRadius: CGFloat = 3

    struct Item: Equatable {
        var weight: Double
        var done = false
        var children: [Item] = []
        /// The width of the item's own page in the app, whose arrangement its pieces keep here in miniature
        /// (`ConsoleDepth.page`).
        var pageWidth: CGFloat? = nil
        /// The same in the widget: the shape (width over height) of the place its page fills (`ConsoleDepth.arrange`).
        /// Neither: arranged to suit the piece they are in.
        var aspect: CGFloat? = nil
    }

    /// Corner radii, clockwise from the top left as SwiftUI names them.
    struct Radii: Equatable {
        var topLeading: CGFloat = 0, bottomLeading: CGFloat = 0, bottomTrailing: CGFloat = 0, topTrailing: CGFloat = 0
        static let zero = Radii()
    }

    struct Box: Equatable {
        var rect: CGRect
        /// 1 for an item directly under the tile, 2 for one under that.
        var depth: Int
        var done: Bool
        /// A piece in a corner of the piece (or tile) around it follows that corner's curve, one gutter in, so the
        /// gutter stays even around the bend.
        var radii = Radii()
    }

    /// The pieces for `items` inside `container` (the tile, or the piece they are in, with its corner radii `radii`),
    /// each level inside the piece above it, one `gutter` from the container's edge and from each other. Pieces too
    /// small to see are left out.
    static func boxes(_ items: [Item], pageWidth: CGFloat? = nil, aspect: CGFloat? = nil, in container: CGRect, radii: Radii = .zero, depth: Int = 1,
                      gutter: CGFloat = gutter, minSide: CGFloat = 5) -> [Box] {
        let area = container.insetBy(dx: gutter / 2, dy: gutter / 2)
        guard depth <= maxDepth, !items.isEmpty, area.width >= minSide + gutter, area.height >= minSide + gutter else { return [] }
        // A miniature of a page has every item arranged, as on the page.
        let shown = pageWidth == nil && aspect == nil ? Array(items.prefix(maxPerLevel)) : items
        let weights = shown.map { max(0.01, $0.weight) }
        let units = pageWidth.map { ConsoleDepth.page(weights, width: $0).units } ?? aspect.map { ConsoleDepth.arrange(weights, aspect: $0) }
        let rects = units.map { units in
            units.map {
                CGRect(x: area.minX + $0.minX * area.width, y: area.minY + $0.minY * area.height, width: $0.width * area.width, height: $0.height * area.height)
            }
        } ?? Treemap.layout(weights, in: area)
        let inside = container.insetBy(dx: gutter, dy: gutter)
        func near(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) < 0.5 }
        func corner(_ outer: CGFloat, _ touches: Bool) -> CGFloat { touches ? max(pieceRadius, outer - gutter) : pieceRadius }
        var out: [Box] = []
        for (item, r) in zip(shown, rects) {
            let piece = r.insetBy(dx: gutter / 2, dy: gutter / 2)
            guard piece.width >= minSide, piece.height >= minSide else { continue }
            let l = near(piece.minX, inside.minX), rt = near(piece.maxX, inside.maxX)
            let t = near(piece.minY, inside.minY), bt = near(piece.maxY, inside.maxY)
            let cap = min(piece.width, piece.height) / 2
            let pr = Radii(topLeading: min(cap, corner(radii.topLeading, t && l)),
                           bottomLeading: min(cap, corner(radii.bottomLeading, bt && l)),
                           bottomTrailing: min(cap, corner(radii.bottomTrailing, bt && rt)),
                           topTrailing: min(cap, corner(radii.topTrailing, t && rt)))
            out.append(Box(rect: piece, depth: depth, done: item.done, radii: pr))
            out += boxes(item.children, pageWidth: item.pageWidth, aspect: item.aspect, in: piece, radii: pr, depth: depth + 1, gutter: gutter, minSide: minSide)
        }
        return out
    }
}
