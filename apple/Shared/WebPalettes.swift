import Foundation

/// Palettes from the web: the top 1000 of COLOURlovers, as published in the nice-color-palettes collection (MIT). The app
/// downloads the list once and keeps it; each day offers the next five. Nothing about the user is sent.
enum WebPalettes {
    /// A fixed revision, so the file does not change under the app.
    static let list = "https://raw.githubusercontent.com/Experience-Monks/nice-color-palettes/dd4118fb4b617f5647e1e5add907685e936e05ff/1000.json"
    /// The page to credit.
    static let source = "https://github.com/Experience-Monks/nice-color-palettes"
    static let perDay = 5

    /// The usable palettes in the downloaded list; nil when it is not such a list.
    static func parse(_ data: Data) -> [[String]]? {
        guard let raw = try? JSONDecoder().decode([[String]].self, from: data) else { return nil }
        var seen: Set<[String]> = []
        let good = raw.map { $0.map { $0.replacingOccurrences(of: "#", with: "").uppercased() } }
            .filter { usable($0) && seen.insert($0).inserted }
        return good.count >= perDay ? good : nil
    }
    /// Valid colors, at least four that read on the page, and not mostly gray: enough to tell items apart.
    static func usable(_ hexes: [String]) -> Bool {
        guard hexes.count >= 4, Set(hexes).count == hexes.count,
              hexes.allSatisfy({ $0.count == 6 && UInt32($0, radix: 16) != nil }) else { return false }
        let items = ColorSuite(id: "", name: "", hexes: hexes).items
        return items.count >= 4 && items.filter { hue($0) != nil }.count >= 3
    }
    static func suite(_ hexes: [String]) -> ColorSuite {
        ColorSuite(id: hexes.joined(separator: "-"), name: name(hexes), hexes: hexes)
    }
    /// The five palettes of a day out of `count`: the next five each day, from the top again after the last.
    static func places(on day: Int, count: Int) -> [Int] {
        guard count > 0 else { return [] }
        return (0..<min(perDay, count)).map { PaletteRotation.wrap(day * perDay + $0, count) }
    }

    // MARK: Names (the list has none): the palette's two strongest hues, "Teal & Gold"

    static func name(_ hexes: [String]) -> String {
        var names: [String] = []
        for h in hexes.sorted(by: { strength($0) > strength($1) }) {
            if let n = hue(h), !names.contains(n) { names.append(n) }
        }
        return names.isEmpty ? "Gray" : names.prefix(2).joined(separator: " & ")
    }
    private static func strength(_ hex: String) -> Double {
        let c = ColorSuite.rgb(hex)
        return (c.max() ?? 0) - (c.min() ?? 0)
    }
    /// A color's common name; nil for a gray.
    static func hue(_ hex: String) -> String? {
        let c = ColorSuite.rgb(hex), mx = c.max() ?? 0, mn = c.min() ?? 0, d = mx - mn
        guard d > 0.06, d / mx > 0.12 else { return nil }
        var h = mx == c[0] ? (c[1] - c[2]) / d : mx == c[1] ? 2 + (c[2] - c[0]) / d : 4 + (c[0] - c[1]) / d
        h *= 60
        if h < 0 { h += 360 }
        let pale = mx > 0.75 && d / mx < 0.35
        switch h {
        case 15..<45: return mx < 0.6 ? "Brown" : pale ? "Sand" : "Orange"
        case 45..<68: return mx < 0.6 ? "Olive" : pale ? "Cream" : "Gold"
        case 68..<150: return pale ? "Mint" : "Green"
        case 150..<195: return pale ? "Aqua" : "Teal"
        case 195..<255: return mx < 0.45 ? "Navy" : pale ? "Sky" : "Blue"
        case 255..<290: return pale ? "Lilac" : "Violet"
        case 290..<345: return mx < 0.5 ? "Plum" : "Pink"
        default: return mx < 0.6 ? "Maroon" : pale ? "Blush" : "Red"
        }
    }
}
