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
    /// The narrowest a piece of a page gets: room for a word or two of its title.
    static let minTileWidth: CGFloat = 128
    /// The lowest a row of pieces gets, its gutter included: two lines of title over the bottom row.
    static let minRowHeight: CGFloat = 92
    /// The tallest the page of an item with nothing under it gets.
    static let emptyHeight: CGFloat = 160
    /// The shape rows are chosen for: tiles near this many times as wide as high.
    private static let tileShape = 1.5

    /// How a level is laid out: its pieces in rows, in order, each row the full width.
    struct Page: Equatable {
        /// Where each item goes, as fractions of the page. The same however tall the page is drawn, so the page and
        /// the miniature inside the item's tile are always the same picture.
        var units: [CGRect] = []
        /// The least height at which every row has room for its titles.
        var least: CGFloat = emptyHeight
        /// The height it takes when there is no place to fill.
        var natural: CGFloat = emptyHeight

        /// The height that fills `room` (what is left of the screen); taller, and scrolled, if the rows need more.
        func height(filling room: CGFloat?) -> CGFloat {
            guard !units.isEmpty else { return emptyHeight }
            return room.map { max($0, least) } ?? natural
        }
    }

    /// The page for these weights, in rows chosen for a place of this size (about what is left of the screen under an
    /// item's title: the same for every level, so that each is arranged the same on its page and in miniature). No piece is narrower than `minTileWidth` and no row lower than
    /// `minRowHeight`; beyond that, an item with more under it gets a wider piece and its row more of the height.
    static func page(_ weights: [Double], in place: CGSize) -> Page {
        let width = place.width
        guard !weights.isEmpty, width > gutter else { return Page(units: weights.map { _ in .zero }) }
        let ws = weights.map { max(0.01, $0) }
        let total = ws.reduce(0, +)
        let across = Double(width - gutter), least = Double(minTileWidth + gutter), low = Double(minRowHeight)
        let most = max(1, Int(across / least))
        let modest = min(across * 1.3, 620)
        let nominal = place.height > 0 ? Double(place.height) : modest

        /// How far a row of these items is from good tile shapes.
        func cost(_ row: ArraySlice<Double>) -> Double {
            let h = max(low, nominal * row.reduce(0, +) / total)
            return shares(Array(row), of: across, least: least).reduce(0) { $0 + pow(log($1 / h / tileShape), 2) }
        }
        // The best way to break the items into rows, keeping their order: best[i] is for the first i items.
        var best = [0.0], start = [0]
        for i in 1...ws.count {
            var pick = (cost: Double.infinity, from: i - 1)
            for j in max(0, i - most)..<i {
                let c = best[j] + cost(ws[j..<i])
                if c < pick.cost { pick = (c, j) }
            }
            best.append(pick.cost)
            start.append(pick.from)
        }
        var rows: [Range<Int>] = []
        var end = ws.count
        while end > 0 { rows.insert(start[end]..<end, at: 0); end = start[end] }

        let whole = max(nominal, Double(rows.count) * low * 1.25)
        let heights = shares(rows.map { ws[$0].reduce(0, +) }, of: whole, least: low)
        var units: [CGRect] = []
        var y = 0.0
        for (row, h) in zip(rows, heights) {
            var x = 0.0
            for w in shares(Array(ws[row]), of: across, least: least) {
                units.append(CGRect(x: x / across, y: y / whole, width: w / across, height: h / whole))
                x += w
            }
            y += h
        }
        let need = whole * low / (heights.min() ?? low)
        return Page(units: units, least: CGFloat(need) + gutter, natural: CGFloat(max(need, min(whole, modest))) + gutter)
    }

    /// `whole` divided in proportion to `weights`, no share under `least` (or an even split, where that is less).
    static func shares(_ weights: [Double], of whole: Double, least: Double) -> [Double] {
        let floor = min(least, whole / Double(max(1, weights.count)))
        var atFloor = Set<Int>()
        while true {
            let left = whole - floor * Double(atFloor.count)
            let sum = weights.indices.reduce(0.0) { atFloor.contains($1) ? $0 : $0 + weights[$1] }
            let short = weights.indices.filter { !atFloor.contains($0) && weights[$0] / sum * left < floor - 1e-6 }
            if short.isEmpty { return weights.indices.map { atFloor.contains($0) ? floor : weights[$0] / sum * left } }
            atFloor.formUnion(short)
        }
    }

    /// Where each item goes in a place of this aspect, as fractions of it, for a widget, whose tiles fill a fixed area.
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
