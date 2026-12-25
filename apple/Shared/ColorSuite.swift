import Foundation

/// A named palette and how the app draws with it: the page takes one of the palette's own colors when a light or a
/// dark one suits, otherwise a near-white or near-black in its hue, and the items take the rest. A color that would
/// vanish into the page is left out. Shared by the app and the widget.
struct ColorSuite: Sendable, Hashable, Identifiable {
    let id: String
    let name: String
    /// The palette as published, 6-digit hex.
    let hexes: [String]
    /// The page's background.
    let canvas: String
    /// The item colors, in the palette's order.
    let items: [String]
    /// The page is dark, so the app and the widget draw light text.
    let dark: Bool

    /// The least contrast (WCAG ratio) between an item's color and the page.
    static let minContrast = 1.35

    init(id: String, name: String, hexes: [String]) {
        self.id = id; self.name = name; self.hexes = hexes
        let byLight = hexes.sorted { Self.luminance($0) < Self.luminance($1) }
        let darkest = byLight.first ?? "000000", lightest = byLight.last ?? "FFFFFF"
        let night = Self.luminance(darkest) < 0.05 ? darkest : Self.mix(darkest, "000000", 0.8)
        let day = Self.luminance(lightest) > 0.8 ? lightest : Self.mix(lightest, "FFFFFF", 0.88)
        /// How many colors read on this page, then how well the faintest of them does.
        func score(_ page: String) -> (Int, Double) {
            let c = hexes.map { Self.contrast($0, page) }.filter { $0 >= Self.minContrast }
            return (c.count, c.min() ?? 0)
        }
        dark = score(night) >= score(day)
        let page = dark ? night : day
        canvas = page
        items = hexes.filter { Self.contrast($0, page) >= Self.minContrast }
    }

    /// How many colors on each level starts from the one above. It shares no factor with `count`, so stepping level by
    /// level (the Console's color slots do) goes through every color before one repeats.
    static func levelStep(count: Int) -> Int {
        func gcd(_ a: Int, _ b: Int) -> Int { b == 0 ? a : gcd(b, a % b) }
        guard count > 2 else { return 1 }
        return (2..<count).first { gcd($0, count) == 1 } ?? 1
    }

    // MARK: Color arithmetic on hex

    static func rgb(_ hex: String) -> [Double] {
        let v = UInt32(hex, radix: 16) ?? 0
        return [Double((v >> 16) & 0xFF) / 255, Double((v >> 8) & 0xFF) / 255, Double(v & 0xFF) / 255]
    }
    /// `a` moved toward `b` by `t` (0…1).
    static func mix(_ a: String, _ b: String, _ t: Double) -> String {
        zip(rgb(a), rgb(b)).map { x, y in
            let h = String(Int(((x + (y - x) * t) * 255).rounded()), radix: 16, uppercase: true)
            return h.count < 2 ? "0" + h : h
        }.joined()
    }
    /// WCAG relative luminance.
    static func luminance(_ hex: String) -> Double {
        let l = rgb(hex).map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
        return 0.2126 * l[0] + 0.7152 * l[1] + 0.0722 * l[2]
    }
    static func contrast(_ a: String, _ b: String) -> Double {
        let x = luminance(a), y = luminance(b)
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }
}

/// Which palette is showing: a new one each day, in the list's order, or the one chosen, held.
struct PaletteRotation: Codable, Equatable, Sendable {
    var rotates = true
    /// The palette shown on `day`; with rotation on, each later day shows the next one.
    var index = 0
    var day = 0

    /// Days since a fixed date, turning over at local midnight.
    static func dayNumber(_ date: Date, calendar: Calendar = .current) -> Int {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let midnight = utc.date(from: DateComponents(year: c.year, month: c.month, day: c.day)) ?? date
        return Int((midnight.timeIntervalSinceReferenceDate / 86400).rounded(.down))
    }
    func current(on today: Int, count: Int) -> Int {
        guard count > 0 else { return 0 }
        let i = (index + (rotates ? today - day : 0)) % count
        return i < 0 ? i + count : i
    }
}
