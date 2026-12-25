import CoreGraphics

// The geometry of zooming into a Console tile. The pieces drawn inside a tile are the next level itself, seen from
// further away: the same items in the same arrangement. Zooming in moves the page into the tile until it fills the
// page; zooming out moves back until it is a tile again.

/// How the items under an item are arranged, on its own page and in miniature inside its tile, and where things are
/// on screen part of the way through a zoom.
enum ConsoleDepth {
    /// The gap between the pieces of an item's own page, and around them.
    static let gutter: CGFloat = 8
    /// The radius of a piece's corners that are not in a corner of the page.
    static let pieceRadius: CGFloat = 5
    /// An item's page is this much of its width in height (about the shape of a tile), unless its items need more.
    static let shape: CGFloat = 0.62
    /// The least area, on the page, for each unit of weight, so the smallest piece has room for a title.
    static let unitArea: CGFloat = 7000
    /// The tallest the page of an item with nothing under it gets.
    static let emptyHeight: CGFloat = 160

    /// The height of an item's page `width` wide, for the weights of the items under it.
    static func height(weights: [Double], width: CGFloat) -> CGFloat {
        guard width > 0 else { return 0 }
        guard !weights.isEmpty else { return min(width * shape, emptyHeight) }
        return max(width * shape, CGFloat(weights.reduce(0, +)) * unitArea / width)
    }

    /// The page's width over its height.
    static func aspect(weights: [Double], width: CGFloat) -> CGFloat {
        let h = height(weights: weights, width: width)
        return h > 0 ? width / h : 1
    }

    /// Where each item goes on a page of this aspect, as fractions of the page. The page and the miniature inside the
    /// item's tile are both drawn from this, so they are always the same picture.
    static func arrange(_ weights: [Double], aspect: CGFloat) -> [CGRect] {
        let w = max(0.01, aspect) * 1000, h: CGFloat = 1000
        return Treemap.layout(weights.map { max(0.01, $0) }, in: CGRect(x: 0, y: 0, width: w, height: h)).map {
            CGRect(x: $0.minX / w, y: $0.minY / h, width: $0.width / w, height: $0.height / h)
        }
    }

    /// `unit` (fractions) in `container`, one `gutter` from the container's edge and from its neighbours.
    static func place(_ unit: CGRect, in container: CGRect, gutter: CGFloat) -> CGRect {
        let halfW = min(gutter / 2, container.width / 2), halfH = min(gutter / 2, container.height / 2)
        let area = container.insetBy(dx: halfW, dy: halfH)
        let x = area.minX + unit.minX * area.width + halfW, y = area.minY + unit.minY * area.height + halfH
        return CGRect(x: x, y: y, width: max(0, unit.width * area.width - halfW * 2), height: max(0, unit.height * area.height - halfH * 2))
    }

    /// The corner radii of the piece at `unit`: a piece in a corner of the page follows the page's curve, one gutter in.
    static func radii(_ unit: CGRect, page: TileNest.Radii) -> TileNest.Radii {
        let e: CGFloat = 0.001
        let l = unit.minX < e, t = unit.minY < e, r = unit.maxX > 1 - e, b = unit.maxY > 1 - e
        func corner(_ outer: CGFloat, _ touches: Bool) -> CGFloat { touches ? max(pieceRadius, outer - gutter) : pieceRadius }
        return TileNest.Radii(topLeading: corner(page.topLeading, t && l), bottomLeading: corner(page.bottomLeading, b && l),
                              bottomTrailing: corner(page.bottomTrailing, b && r), topTrailing: corner(page.topTrailing, t && r))
    }

    /// The item's rectangle part of the way through a zoom: `far` at 0 (a tile), `near` at 1 (the page). Its size
    /// grows by the same factor in equal times, as when moving toward something, and it stays on a straight path.
    static func frame(far: CGRect, near: CGRect, at u: CGFloat) -> CGRect {
        guard far.width > 0, near.width > 0 else { return near }
        let ratio = near.width / far.width
        let f = abs(ratio - 1) < 0.01 ? u : (pow(ratio, u) - 1) / (ratio - 1)
        func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * f }
        return CGRect(x: mix(far.minX, near.minX), y: mix(far.minY, near.minY),
                      width: mix(far.width, near.width), height: mix(far.height, near.height))
    }

    /// Which of a scheme's `colors` the item at `index` under an item with color `parent` takes (nil: a top-level
    /// item). Neighbours differ, and none has its parent's color.
    static func colorSlot(parent: Int?, index: Int, colors: Int) -> Int {
        guard let parent else { return index }
        return colors > 1 ? parent + 1 + index % (colors - 1) : parent
    }

    /// 0 up to `a`, 1 from `b` on, eased between.
    static func ease(_ u: CGFloat, from a: CGFloat, to b: CGFloat) -> CGFloat {
        let x = min(1, max(0, (u - a) / (b - a)))
        return x * x * (3 - 2 * x)
    }
}
