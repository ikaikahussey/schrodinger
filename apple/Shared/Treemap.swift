import CoreGraphics

// Shared by the app (ConsoleGrid) and the widget (its Console look).

/// Rectangles that fill a rectangle edge to edge, each with an area in proportion to its weight, kept as near square
/// as the order allows (the squarified treemap, without reordering, so the tiles keep the outline's order).
enum Treemap {
    /// A tile's weight: 1 for an item with nothing under it, plus one for each item under it.
    static func weight(count: Int) -> Double { 1 + Double(max(0, count)) }
    /// Points of area for each unit of weight: about the size of a small rounded tile.
    static let unitArea: Double = 140 * 100

    /// The height that gives each unit of weight `unitArea` across `width`, never less than one unit's height.
    static func height(weights: [Double], width: CGFloat) -> CGFloat {
        guard width > 0 else { return 0 }
        let total = weights.reduce(0, +)
        guard total > 0 else { return 0 }
        return max(CGFloat(unitArea / 140), CGFloat(total * unitArea) / width)
    }

    /// The rectangles, in order, for these weights in `rect`.
    static func layout(_ weights: [Double], in rect: CGRect) -> [CGRect] {
        let total = weights.reduce(0, +)
        guard total > 0, rect.width > 0, rect.height > 0 else { return weights.map { _ in .zero } }
        let scale = Double(rect.width * rect.height) / total
        let areas = weights.map { max(0, $0) * scale }
        var out: [CGRect] = []
        var free = rect
        var row: [Double] = []

        func worst(_ row: [Double], _ side: Double) -> Double {
            let s = row.reduce(0, +)
            guard s > 0, side > 0, let mx = row.max(), let mn = row.min(), mn > 0 else { return .infinity }
            return max(side * side * mx / (s * s), (s * s) / (side * side * mn))
        }
        func place(_ row: [Double]) {
            let s = row.reduce(0, +)
            guard s > 0 else { out.append(contentsOf: row.map { _ in .zero }); return }
            if free.width >= free.height {
                // A column down the left side.
                let w = CGFloat(s) / free.height
                var y = free.minY
                for a in row { let h = CGFloat(a) / w; out.append(CGRect(x: free.minX, y: y, width: w, height: h)); y += h }
                free = CGRect(x: free.minX + w, y: free.minY, width: max(0, free.width - w), height: free.height)
            } else {
                // A row across the top.
                let h = CGFloat(s) / free.width
                var x = free.minX
                for a in row { let w = CGFloat(a) / h; out.append(CGRect(x: x, y: free.minY, width: w, height: h)); x += w }
                free = CGRect(x: free.minX, y: free.minY + h, width: free.width, height: max(0, free.height - h))
            }
        }
        var i = 0
        while i < areas.count {
            let side = Double(min(free.width, free.height))
            if row.isEmpty || worst(row + [areas[i]], side) <= worst(row, side) { row.append(areas[i]); i += 1 }
            else { place(row); row = [] }
        }
        if !row.isEmpty { place(row) }
        return out
    }

    /// Rectangles in even rows: the tiles are split, in order, into rows of about `rowHeight`, every tile in a row
    /// as tall as the row and each row the full width, so row lines run straight across. Areas stay in proportion to
    /// weight (a row's height follows its share of the total; a tile's width, its share of the row).
    static func rows(_ weights: [Double], in rect: CGRect, rowHeight: CGFloat = 110) -> [CGRect] {
        let ws = weights.map { max(0, $0) }
        let total = ws.reduce(0, +)
        guard total > 0, rect.width > 0, rect.height > 0 else { return weights.map { _ in .zero } }
        let n = max(1, min(ws.count, Int((rect.height / max(1, rowHeight)).rounded())))
        // Each tile goes in the row its middle falls in, by running total, so rows carry about equal weight.
        var row = Array(repeating: 0, count: ws.count)
        var run = 0.0
        for (i, w) in ws.enumerated() {
            row[i] = min(n - 1, Int((run + w / 2) / (total / Double(n))))
            run += w
        }
        var sums = Array(repeating: 0.0, count: n)
        for (i, w) in ws.enumerated() { sums[row[i]] += w }
        var out: [CGRect] = []
        var y = rect.minY, x = rect.minX, current = -1
        for (i, w) in ws.enumerated() {
            if row[i] != current {
                if current >= 0 { y += CGFloat(sums[current] / total) * rect.height }
                current = row[i]; x = rect.minX
            }
            let h = CGFloat(sums[current] / total) * rect.height
            let width = sums[current] > 0 ? CGFloat(w / sums[current]) * rect.width : 0
            out.append(CGRect(x: x, y: y, width: width, height: h))
            x += width
        }
        return out
    }
}
