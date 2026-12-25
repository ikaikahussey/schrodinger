import SwiftUI

/// Color schemes for the outline marks. Each scheme gives an ordered set of colors, one per outline level
/// (top level first). "Retro 70s" is the default; "Mono" keeps the original black-on-white look.
enum PaletteKind: String, CaseIterable, Identifiable {
    // "pastel" keeps its original stored value so a saved choice of this scheme still loads.
    case retro70s, swiss, mono, pastel = "lcars", okabeIto, reef, console
    // The widget's schemes (SchrodingerWidget/WidgetColors.swift): eight hues each, a tinted background, and every
    // item a different color from its neighbors rather than one color per level.
    case sunset, ocean, aurora, neon, forest, candy, ember, paper
    case custom
    var id: String { rawValue }
    var label: String {
        switch self {
        case .retro70s: "Retro 70s"; case .swiss: "Swiss"; case .mono: "Mono"; case .pastel: "Pastel"; case .okabeIto: "Color-blind safe"; case .reef: "Reef"
        case .console: "Console (sci-fi)"; case .custom: "Custom"
        case .sunset: "Sunset"; case .ocean: "Ocean"; case .aurora: "Aurora"; case .neon: "Neon"; case .forest: "Forest"
        case .candy: "Candy"; case .ember: "Ember"; case .paper: "Paper"
        }
    }
    /// Each item takes the next of the scheme's colors among its siblings (shifted by level), so neighbors differ.
    var varied: Bool {
        switch self {
        case .sunset, .ocean, .aurora, .neon, .forest, .candy, .ember, .paper: true
        default: false
        }
    }
    /// The page's background color (6-digit hex), for a scheme that has one of its own; nil: the system's.
    var canvasHex: String? {
        switch self {
        case .sunset: "2B1640"; case .ocean: "061A40"; case .aurora: "0B1026"; case .neon: "07000F"
        case .forest: "12261A"; case .candy: "FFF4EC"; case .ember: "1C1210"; case .paper: "FBF6EC"
        default: nil
        }
    }
    /// The light or dark appearance the scheme always draws in; nil: the system's.
    var forcedScheme: ColorScheme? {
        switch self {
        case .console, .sunset, .ocean, .aurora, .neon, .forest, .ember: .dark
        case .candy, .paper: .light
        default: nil
        }
    }
    // Colors only: how the outline is laid out (list or Console grid) is `DisplayMode`, chosen apart from these.
    /// A whole theme, not only colors: the app is drawn dark whatever the system setting, and choosing it in Settings
    /// also picks its typeface (which can be changed after).
    var forcesDark: Bool { forcedScheme == .dark }
    var typeface: AppFontFamily? { self == .console ? .condensed : nil }
}

/// How the outline is laid out, apart from its colors: as a list (rows and ovals), or as the Console's grid of tiles
/// (the items at the current level, tap to zoom; see ConsoleGrid.swift). Any color scheme works with either.
enum DisplayMode: String, CaseIterable, Identifiable {
    case list, console
    var id: String { rawValue }
    var label: String { switch self { case .list: "Outline"; case .console: "Console" } }
    var symbol: String { switch self { case .list: "list.bullet.indent"; case .console: "square.grid.2x2" } }
    /// The mode for a first launch after the split: Console for whoever had chosen the Console colors (which used to
    /// bring the grid with them), a list for everyone else.
    static func initial(stored: String?, palette: PaletteKind) -> DisplayMode {
        stored.flatMap(DisplayMode.init(rawValue:)) ?? (palette == .console ? .console : .list)
    }
}

struct Palette {
    /// Legacy: colors of the preset modes, which are now tags. Unused; kept so saved custom schemes still load.
    var modes: [Color]
    /// Rotating colors for top-level projects (contexts).
    var contexts: [Color]

    static let modeCount = 8
    static let contextCount = 6

    static let mono = Palette(modes: Array(repeating: .primary, count: modeCount), contexts: Array(repeating: .primary, count: contextCount))
    /// Earth tones of 1970s interiors and print: burnt orange, rust, teal, mustard, avocado, plum, tan, brown.
    static let retro70s = Palette(
        modes: ["CC5803", "A63D40", "2A7F86", "E3A72F", "7A8B3C", "7B3F61", "C9A66B", "6F4E37"].map(Color.init(hex:)),
        contexts: ["CC5803", "E3A72F", "7A8B3C", "2A7F86", "A63D40", "6F4E37"].map(Color.init(hex:)))
    /// Swiss poster style: signal red and black on white, nothing else. "Black" is the text color, so in dark mode
    /// the scheme reads as red and white on black. Modes and projects alternate between the two.
    static let swiss: Palette = {
        let red = Color(hex: "E30613"), ink = Color.primary
        return Palette(modes: [red, ink, red, ink, red, ink, red, ink], contexts: [red, ink, red, ink, red, ink])
    }()
    static let pastel = Palette(
        modes: ["FF9900", "CC6666", "9999FF", "FFCC99", "99CCFF", "CC99CC", "FFCC00", "A0A0A0"].map(Color.init(hex:)),
        contexts: ["FF9966", "CC99CC", "9999CC", "FFAA00", "6688CC", "DD8866"].map(Color.init(hex:)))
    static let okabeIto = Palette(
        modes: ["E69F00", "D55E00", "0072B2", "CC79A7", "56B4E9", "009E73", "F0E442", "999999"].map(Color.init(hex:)),
        contexts: ["0072B2", "E69F00", "009E73", "CC79A7", "56B4E9", "D55E00"].map(Color.init(hex:)))
    static let reef = Palette(
        modes: ["F78154", "B4436C", "0B6E99", "8E7DBE", "1BA39C", "F2C14E", "4D9078", "9AA5AB"].map(Color.init(hex:)),
        contexts: ["0B6E99", "1BA39C", "4D9078", "F2C14E", "F78154", "8E7DBE"].map(Color.init(hex:)))

    /// Console: a starship control panel. Bright amber, violet, cyan, gold, coral and blue blocks on black, the
    /// app always dark, a condensed typeface. An original scheme, not a copy of any show's screens.
    static let console = Palette(
        modes: ["FF8C1A", "B48EF0", "5EC8E5", "E8B04A", "E06C75", "7FA6F5", "F2D7A0", "8A8FA3"].map(Color.init(hex:)),
        contexts: ["FF8C1A", "B48EF0", "5EC8E5", "E8B04A", "E06C75", "7FA6F5"].map(Color.init(hex:)))

    static func eight(_ hexes: [String]) -> Palette {
        let c = hexes.map(Color.init(hex:))
        return Palette(modes: c, contexts: c)
    }
    static let sunset = eight(["FF6B6B", "FFD93D", "C77DFF", "4ECDC4", "FF9F1C", "F15BB5", "9BF6FF", "FFADAD"])
    static let ocean = eight(["2EC4B6", "FFBF69", "4CC9F0", "F72585", "90E0EF", "06D6A0", "B5179E", "FFD166"])
    static let aurora = eight(["39FF88", "B388FF", "FFD60A", "00E5FF", "FF5CA8", "A3E635", "7C83FD", "FF9E00"])
    static let neon = eight(["FF2E97", "00F0FF", "FFE600", "7CFF00", "B026FF", "FF7A00", "00FFB2", "FF4D4D"])
    static let forest = eight(["A7C957", "F2CC8F", "E76F51", "8ECAE6", "E9C46A", "C9ADA7", "2A9D8F", "FFB4A2"])
    static let candy = eight(["FF5D8F", "4CC9F0", "F9A826", "8E7DFF", "2EC4B6", "FF7B54", "8CC63F", "D16BA5"])
    static let ember = eight(["FF7B00", "4CC9F0", "FFD166", "EF476F", "06D6A0", "FF3D00", "C77DFF", "FFB703"])
    static let paper = eight(["B23A48", "1D4E89", "2D6A4F", "C77700", "7B2CBF", "0F7C8C", "D1495B", "37474F"])

    static func preset(_ k: PaletteKind) -> Palette {
        switch k {
        case .retro70s: .retro70s; case .swiss: .swiss; case .mono: .mono; case .pastel: .pastel; case .okabeIto: .okabeIto; case .reef: .reef; case .console: .console; case .custom: .retro70s
        case .sunset: .sunset; case .ocean: .ocean; case .aurora: .aurora; case .neon: .neon; case .forest: .forest
        case .candy: .candy; case .ember: .ember; case .paper: .paper
        }
    }
}

/// Sans-serif typefaces available on every iOS and macOS device without bundling.
enum AppFontFamily: String, CaseIterable, Identifiable {
    case system, rounded, condensed, helveticaNeue, avenirNext, futura, gillSans
    var id: String { rawValue }
    var label: String {
        switch self {
        case .system: "San Francisco"; case .rounded: "SF Rounded"; case .condensed: "SF Condensed"; case .helveticaNeue: "Helvetica Neue"
        case .avenirNext: "Avenir Next"; case .futura: "Futura"; case .gillSans: "Gill Sans"
        }
    }
    var familyName: String? {
        switch self {
        case .system, .rounded, .condensed: nil; case .helveticaNeue: "Helvetica Neue"; case .avenirNext: "Avenir Next"; case .futura: "Futura"; case .gillSans: "Gill Sans"
        }
    }
    @MainActor func font(_ style: Font.TextStyle, weight: Font.Weight = .regular) -> Font {
        #if os(macOS)
        // The Mac has no Dynamic Type: sizes are explicit, times the text size chosen in View ▸ Bigger / Smaller.
        let size = Self.size(style) * Appearance.shared.textScale
        switch self {
        case .system: return .system(size: size, weight: weight, design: .default)
        case .rounded: return .system(size: size, weight: weight, design: .rounded)
        case .condensed: return .system(size: size, weight: weight, design: .default).width(.condensed)
        default: return .custom(familyName ?? "", fixedSize: size).weight(weight)
        }
        #else
        switch self {
        case .system: return .system(style, design: .default, weight: weight)
        case .rounded: return .system(style, design: .rounded, weight: weight)
        case .condensed: return .system(style, design: .default, weight: weight).width(.condensed)
        default: return .custom(familyName ?? "", size: Self.size(style), relativeTo: style).weight(weight)
        }
        #endif
    }
    /// Default point sizes for each text style; Dynamic Type scales from these.
    static func size(_ s: Font.TextStyle) -> CGFloat {
        #if os(macOS)
        switch s { case .largeTitle: 26; case .title: 22; case .title2: 17; case .title3: 15; case .headline, .body: 13; case .callout: 12; case .subheadline: 11; case .footnote: 10; case .caption: 10; case .caption2: 10; @unknown default: 13 }
        #else
        switch s { case .largeTitle: 34; case .title: 28; case .title2: 22; case .title3: 20; case .headline, .body: 17; case .callout: 16; case .subheadline: 15; case .footnote: 13; case .caption: 12; case .caption2: 11; @unknown default: 17 }
        #endif
    }
}

/// User-chosen look and sound, persisted in UserDefaults.
@MainActor
@Observable
final class Appearance {
    static let shared = Appearance()
    private let d = UserDefaults.standard

    var palette: PaletteKind {
        didSet { d.set(palette.rawValue, forKey: "palette"); Color.canvasOverride = palette.canvasHex.map(Color.init(hex:)) }
    }
    var font: AppFontFamily { didSet { d.set(font.rawValue, forKey: "fontFamily") } }
    var sounds: Bool { didSet { d.set(sounds, forKey: "outlineSounds") } }
    /// Rows sit closer together, so more items fit on a screen.
    var compactRows: Bool { didSet { d.set(compactRows, forKey: "compactRows") } }
    /// List or Console grid. Independent of the color scheme.
    var displayMode: DisplayMode { didSet { d.set(displayMode.rawValue, forKey: "displayMode") } }
    /// The Console grid's tiles: rounded or rectangles (ConsoleGrid.swift).
    /// Console tiles offer a shorter title when an item's does not fit (`TitleSuggestions`).
    var suggestTitles: Bool { didSet { d.set(suggestTitles, forKey: "suggestTileTitles") } }
    var tileShape: ConsoleTileShape { didSet { d.set(tileShape.rawValue, forKey: "consoleTileShape") } }
    /// Space above and below a row's line.
    var rowPadding: CGFloat { compactRows ? 2 : 6 }
    /// Text size on the Mac, as a multiple of the standard size (View ▸ Bigger / Smaller / Actual Size).
    /// iPhone and iPad follow the system's Dynamic Type instead.
    var textScale: CGFloat { didSet { d.set(Double(textScale), forKey: "textScale") } }
    static let textScales: [CGFloat] = [0.8, 0.9, 1, 1.1, 1.25, 1.4, 1.6, 1.8, 2]
    var canEnlargeText: Bool { textScale < Self.textScales.last! }
    var canShrinkText: Bool { textScale > Self.textScales.first! }
    func enlargeText() { if let next = Self.textScales.first(where: { $0 > textScale + 0.001 }) { textScale = next } }
    func shrinkText() { if let prev = Self.textScales.last(where: { $0 < textScale - 0.001 }) { textScale = prev } }
    /// Custom scheme colors, stored as resolved sRGB values.
    var customModes: [Color.Resolved] { didSet { store(customModes, "customModeColors") } }
    var customContexts: [Color.Resolved] { didSet { store(customContexts, "customContextColors") } }
    /// Custom scheme: the color a tag or focus (Mine, AI, Review…) takes under the search field while it is selected.
    /// nil: the scheme's own "on" color (its second level color), as in the presets.
    var customSelected: Color.Resolved? {
        didSet {
            if let c = customSelected, let data = try? JSONEncoder().encode(c) { d.set(data, forKey: Self.selectedKey) }
            else { d.removeObject(forKey: Self.selectedKey) }
        }
    }
    private static let selectedKey = "customSelectedColor"

    private init() {
        let scheme = PaletteKind(rawValue: d.string(forKey: "palette") ?? "") ?? .retro70s   // default scheme
        palette = scheme
        Color.canvasOverride = scheme.canvasHex.map(Color.init(hex:))
        displayMode = DisplayMode.initial(stored: d.string(forKey: "displayMode"), palette: scheme)
        font = AppFontFamily(rawValue: d.string(forKey: "fontFamily") ?? "") ?? .helveticaNeue
        sounds = d.object(forKey: "outlineSounds") as? Bool ?? true
        compactRows = d.bool(forKey: "compactRows")
        suggestTitles = d.object(forKey: "suggestTileTitles") as? Bool ?? true
        tileShape = ConsoleTileShape(saved: d.string(forKey: "consoleTileShape"))
        textScale = (d.object(forKey: "textScale") as? Double).map { CGFloat($0) } ?? 1
        let env = EnvironmentValues()
        customModes = Self.load("customModeColors", count: Palette.modeCount) ?? Palette.retro70s.modes.map { $0.resolve(in: env) }
        customContexts = Self.load("customContextColors", count: Palette.contextCount) ?? Palette.retro70s.contexts.map { $0.resolve(in: env) }
        customSelected = d.data(forKey: Self.selectedKey).flatMap { try? JSONDecoder().decode(Color.Resolved.self, from: $0) }
    }

    /// The light or dark appearance the theme asks for: dark for Console, otherwise the system's (nil).
    var colorScheme: ColorScheme? { palette.forcedScheme }
    /// Picks a scheme from Settings: a whole theme (Console) also brings its typeface.
    func choose(_ k: PaletteKind) {
        palette = k
        if let f = k.typeface { font = f }
    }

    var current: Palette { colors(of: palette) }
    /// Any scheme's colors, chosen or not (Settings shows them all); Custom gives the user's own.
    func colors(of k: PaletteKind) -> Palette {
        k == .custom ? Palette(modes: customModes.map { Color($0) }, contexts: customContexts.map { Color($0) }) : .preset(k)
    }
    /// The fill of a selected tag or focus: the custom scheme's own choice when one is set, otherwise the scheme's
    /// "on" color (its second level color).
    var selectedColor: Color {
        if palette == .custom, let c = customSelected { return Color(c) }
        return contextColor(1)
    }
    /// How many colors the scheme has before they repeat.
    var contextCount: Int { current.contexts.count }
    func contextColor(_ index: Int) -> Color {
        let c = current.contexts
        return c.isEmpty ? .primary : c[((index % c.count) + c.count) % c.count]
    }
    /// Xylophone mode's two key colors, both from the current scheme: the naturals ("white" keys) take its lightest
    /// color and the sharps and flats ("black" keys) its darkest, so the two read apart as on a piano. A scheme with
    /// fewer than two distinct colors (Mono) falls back to its first color and ink.
    var xyloColors: (natural: Color, sharp: Color) {
        let env = EnvironmentValues()
        let rgb = current.contexts.map { c -> (Double, Double, Double) in let r = c.resolve(in: env); return (Double(r.red), Double(r.green), Double(r.blue)) }
        guard let (n, s) = Self.xyloPick(rgb) else { return (contextColor(0), .ink) }
        return (current.contexts[n], current.contexts[s])
    }
    /// Indexes of the lightest and the darkest colors (relative luminance); nil when they are (nearly) the same.
    nonisolated static func xyloPick(_ rgb: [(Double, Double, Double)]) -> (natural: Int, sharp: Int)? {
        let lum = rgb.map { 0.2126 * $0.0 + 0.7152 * $0.1 + 0.0722 * $0.2 }
        guard let hi = lum.indices.max(by: { lum[$0] < lum[$1] }), let lo = lum.indices.min(by: { lum[$0] < lum[$1] }),
              lum[hi] - lum[lo] > 0.05 else { return nil }
        return (hi, lo)
    }
    /// The palette place of an item's own hue, from its level (and, in a varied scheme, its place among its siblings).
    private func paletteIndex(depth: Int, sibling: Int = 0) -> Int {
        palette.varied ? max(depth, 0) * 5 + max(sibling, 0) : max(depth, 0)
    }
    /// The palette places to pick an item's color from: the scheme's colors, each once (Swiss repeats its two).
    var paletteChoices: [Int] {
        let c = current.contexts
        return c.indices.filter { i in !c[..<i].contains(c[i]) }
    }
    /// The one of `paletteChoices` that shows the same color as a picked place, which may have been picked in a scheme
    /// with more colors.
    func paletteChoice(for picked: Int) -> Int {
        let color = contextColor(picked)
        return paletteChoices.first { contextColor($0) == color } ?? 0
    }
    /// The level (Console: color slot) whose own hue is the picked one, so the items under a tile with a picked color
    /// are an assortment counted on from it, as under any other tile.
    func colorSlot(showing picked: Int) -> Int {
        let n = max(contextCount, 1), want = ((picked % n) + n) % n
        return (0..<n).first { paletteIndex(depth: $0) % n == want } ?? want
    }
    /// An item's color. Each variable has its own channel, so they never blur together:
    ///   level  → hue: top-level items are color A, their children B, then C… (the scheme's colors in order), the same
    ///            in every project;
    ///   status → strength: no status yet is a pale tint, to-do / in progress full strength, done faded;
    ///   holder → darkness: the AI's items are a darker shade (shared, a little darker).
    /// (Date, notes, links and photos are glyphs inside the mark; review / blocked are an outline / dashed outline. See StatusBar.)
    /// A gray scheme (Mono, Swiss black) keeps status and holder as strength, so it still follows light and dark mode.
    /// A varied scheme (Sunset, Ocean…) moves the hue along by the item's place among its siblings too (`sibling`),
    /// so items side by side differ.
    /// `picked`: the palette place chosen for the item by hand (`ItemColors`), in place of the hue of its level.
    func itemColor(depth: Int, state: TaskState, assignee: Assignee, sibling: Int = 0, picked: Int? = nil) -> Color {
        let base = contextColor(picked ?? paletteIndex(depth: depth, sibling: sibling))
        let darker: Double = switch assignee { case .ai: 0.66; case .shared: 0.83; case .human, .unassigned: 1 }
        let pale: Double = switch state { case .unset: 0.3; case .done: 0.6; default: 0 }
        let r = base.resolve(in: EnvironmentValues())
        var rgb = (Double(r.red), Double(r.green), Double(r.blue))
        if Self.hsb(rgb.0, rgb.1, rgb.2).1 < 0.08 { return base.opacity((1 - pale * 0.8) * (darker < 1 ? 1 : 0.8)) }
        rgb = (rgb.0 + (1 - rgb.0) * pale, rgb.1 + (1 - rgb.1) * pale, rgb.2 + (1 - rgb.2) * pale)   // toward white
        rgb = (rgb.0 * darker, rgb.1 * darker, rgb.2 * darker)
        return Color(red: rgb.0, green: rgb.1, blue: rgb.2)
    }
    private static func hsb(_ r: Double, _ g: Double, _ b: Double) -> (Double, Double, Double) {
        let mx = max(r, g, b), mn = min(r, g, b), d = mx - mn
        var h = 0.0
        if d > 0 {
            if mx == r { h = (g - b) / d } else if mx == g { h = 2 + (b - r) / d } else { h = 4 + (r - g) / d }
            h /= 6; if h < 0 { h += 1 }
        }
        return (h, mx == 0 ? 0 : d / mx, mx)
    }

    /// Copy a preset into the custom slots (starting point for editing).
    func copyToCustom(_ k: PaletteKind) {
        let env = EnvironmentValues(), p = Palette.preset(k)
        customModes = p.modes.map { $0.resolve(in: env) }
        customContexts = p.contexts.map { $0.resolve(in: env) }
        customSelected = nil   // a preset has no color of its own for selections
    }

    private func store(_ v: [Color.Resolved], _ key: String) {
        if let data = try? JSONEncoder().encode(v) { d.set(data, forKey: key) }
    }
    private static func load(_ key: String, count: Int) -> [Color.Resolved]? {
        guard let data = UserDefaults.standard.data(forKey: key), let v = try? JSONDecoder().decode([Color.Resolved].self, from: data), v.count == count else { return nil }
        return v
    }
}

extension Color {
    /// sRGB color from a 6-digit hex string such as "FF9900".
    init(hex: String) {
        let v = UInt32(hex.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) ?? 0
        self.init(.sRGB, red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255, opacity: 1)
    }
}
