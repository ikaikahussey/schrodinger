import SwiftUI
import SwiftData

/// Where the colors come from: a palette (five new ones a day from the web, Shared/WebPalettes.swift, and those the user
/// has hearted), or the user's own colors.
enum PaletteKind: String, CaseIterable, Identifiable {
    case trending, custom
    var id: String { rawValue }
    /// A stored choice. The schemes of earlier versions ("retro70s", "neon"…) are gone and give a palette.
    init(stored: String?) { self = stored == Self.custom.rawValue ? .custom : .trending }
}

/// How the outline is laid out, apart from its colors: as a list (rows and ovals), or as the Console's grid of tiles
/// (the items at the current level, tap to zoom; see ConsoleGrid.swift). Any color scheme works with either.
enum DisplayMode: String, CaseIterable, Identifiable {
    case list, console
    var id: String { rawValue }
    var label: String { switch self { case .list: "Outline"; case .console: "Console" } }
    var symbol: String { switch self { case .list: "list.bullet.indent"; case .console: "square.grid.2x2" } }
    /// The mode at launch: the stored one; without one, Console for whoever had the old Console colors (which used to
    /// bring the grid with them), a list for everyone else.
    static func initial(stored: String?, storedPalette: String?) -> DisplayMode {
        stored.flatMap(DisplayMode.init(rawValue:)) ?? (storedPalette == "console" ? .console : .list)
    }
}

struct Palette {
    /// Legacy: colors of the preset modes, which are now tags. Unused; kept so saved custom schemes still load.
    var modes: [Color]
    /// Rotating colors for top-level projects (contexts).
    var contexts: [Color]

    static let modeCount = 8
    static let contextCount = 6

    /// A palette on offer. A custom scheme has a fixed number of slots, so `slots` repeats the colors to fill them.
    init(_ suite: ColorSuite, slots: Bool = false) {
        let c = suite.items.map(Color.init(hex:))
        func fill(_ n: Int) -> [Color] { c.isEmpty ? [] : (0..<n).map { c[$0 % c.count] } }
        modes = slots ? fill(Self.modeCount) : c
        contexts = slots ? fill(Self.contextCount) : c
    }
    init(modes: [Color], contexts: [Color]) { self.modes = modes; self.contexts = contexts }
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
        didSet { d.set(palette.rawValue, forKey: "palette"); applyCanvas() }
    }
    /// Which palette shows, and whether another comes each day.
    private(set) var rotation: PaletteRotation {
        didSet {
            if let data = try? JSONEncoder().encode(rotation) { d.set(data, forKey: Self.rotationKey) }
            applyCanvas()
        }
    }
    private static let rotationKey = "paletteShown"
    /// The palettes the user has kept, the latest first. The data store has them too, for the user's other devices
    /// (`HeartedPalettes`); the copy in UserDefaults serves until the store is open, or if it can't be opened.
    private(set) var hearts: [ColorSuite] {
        didSet { if let data = try? JSONEncoder().encode(hearts) { d.set(data, forKey: Self.heartsKey) } }
    }
    private static let heartsKey = "heartedPalettes"
    private var heartStore: HeartedPalettes?
    /// Set once the store has every heart in UserDefaults. From then on a heart missing from the store was taken back.
    private static let heartsStoredKey = "heartedPalettesStored"
    /// The web's list, once downloaded (empty: not yet).
    private(set) var webPalettes: [[String]]
    private static let webKey = "webPalettes"
    private var loadingWeb = false
    /// The rotation as versions before the hearts kept it: a place in the built-in list.
    private struct OldRotation: Decodable { var rotates: Bool; var index: Int; var day: Int }
    var font: AppFontFamily { didSet { d.set(font.rawValue, forKey: "fontFamily") } }
    var sounds: Bool { didSet { d.set(sounds, forKey: "outlineSounds") } }
    /// List or Console grid. Independent of the color scheme.
    var displayMode: DisplayMode { didSet { d.set(displayMode.rawValue, forKey: "displayMode") } }
    /// The Console grid's tiles: rounded or rectangles (ConsoleGrid.swift).
    /// A shorter title is offered for an item whose title is long, or cut short on its Console tile (`TitleSuggestions`).
    var suggestTitles: Bool { didSet { d.set(suggestTitles, forKey: "suggestTileTitles") } }
    var tileShape: ConsoleTileShape { didSet { d.set(tileShape.rawValue, forKey: "consoleTileShape") } }
    /// Space above and below a row's line.
    let rowPadding: CGFloat = 6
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
    /// Custom scheme: the color a tag or focus (Mine, AI, Review…) takes in the search bar while it is on.
    /// nil: the scheme's own "on" color (its second level color), as in the palettes.
    var customSelected: Color.Resolved? {
        didSet {
            if let c = customSelected, let data = try? JSONEncoder().encode(c) { d.set(data, forKey: Self.selectedKey) }
            else { d.removeObject(forKey: Self.selectedKey) }
        }
    }
    private static let selectedKey = "customSelectedColor"

    private init() {
        let storedPalette = d.string(forKey: "palette")
        let mode = DisplayMode.initial(stored: d.string(forKey: "displayMode"), storedPalette: storedPalette)
        // Stored now: the old Console colors, which stood for the mode, are not kept.
        d.set(mode.rawValue, forKey: "displayMode")
        displayMode = mode
        palette = PaletteKind(stored: storedPalette)
        func stored<T: Decodable>(_ type: T.Type, _ key: String) -> T? {
            UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(type, from: $0) }
        }
        let today = PaletteRotation.dayNumber(Date())
        let web = stored([[String]].self, Self.webKey) ?? []
        webPalettes = web
        hearts = stored([ColorSuite].self, Self.heartsKey) ?? []
        if let kept = stored(PaletteRotation.self, Self.rotationKey) {
            rotation = kept   // `refreshDay` moves it on
        } else if let old = stored(OldRotation.self, "paletteRotation") {
            let place = PaletteRotation.wrap(old.index + (old.rotates ? today - old.day : 0), TrendingPalettes.all.count)
            rotation = PaletteRotation(rotates: old.rotates, shown: TrendingPalettes.all[place], day: today)
        } else {
            rotation = PaletteRotation(shown: Self.newPalettes(on: today, web: web)[0], day: today)
        }
        font = AppFontFamily(rawValue: d.string(forKey: "fontFamily") ?? "") ?? .helveticaNeue
        sounds = d.object(forKey: "outlineSounds") as? Bool ?? true
        suggestTitles = d.object(forKey: "suggestTileTitles") as? Bool ?? true
        tileShape = ConsoleTileShape(saved: d.string(forKey: "consoleTileShape"))
        textScale = (d.object(forKey: "textScale") as? Double).map { CGFloat($0) } ?? 1
        let env = EnvironmentValues()
        let start = Palette(TrendingPalettes.all[0], slots: true)
        customModes = Self.load("customModeColors", count: Palette.modeCount) ?? start.modes.map { $0.resolve(in: env) }
        customContexts = Self.load("customContextColors", count: Palette.contextCount) ?? start.contexts.map { $0.resolve(in: env) }
        customSelected = d.data(forKey: Self.selectedKey).flatMap { try? JSONDecoder().decode(Color.Resolved.self, from: $0) }
        applyCanvas()
    }

    // MARK: Palettes

    /// The palette the app is drawn with; nil with custom colors.
    var suite: ColorSuite? { palette == .custom ? nil : rotation.shown }
    /// The day's new palettes: five from the web, or from the built-in list until the web's is here.
    var newPalettes: [ColorSuite] { Self.newPalettes(on: rotation.day, web: webPalettes) }
    private static func newPalettes(on day: Int, web: [[String]]) -> [ColorSuite] {
        if web.isEmpty { return WebPalettes.places(on: day, count: TrendingPalettes.all.count).map { TrendingPalettes.all[$0] } }
        return WebPalettes.places(on: day, count: web.count).map { WebPalettes.suite(web[$0]) }
    }
    /// Every palette on offer: the day's new ones, then the hearted ones that are not among them.
    var palettes: [ColorSuite] { newPalettes + keptPalettes }
    /// The hearted palettes that are not among the day's new ones, the latest first.
    var keptPalettes: [ColorSuite] {
        let new = Set(newPalettes.map(\.id))
        return hearts.filter { !new.contains($0.id) }
    }
    func isHearted(_ s: ColorSuite) -> Bool { hearts.contains { $0.id == s.id } }
    /// Keeps a palette for good, or lets it go.
    func toggleHeart(_ s: ColorSuite) {
        let had = isHearted(s)
        if had { hearts.removeAll { $0.id == s.id } } else { hearts.insert(s, at: 0) }
        do {
            guard let heartStore else { throw CocoaError(.persistentStoreOpen) }
            if had { try heartStore.remove(s.id) } else { try heartStore.add([s]) }
        } catch { d.set(false, forKey: Self.heartsStoredKey) }   // the next launch adds what is missing
    }
    /// Connects the hearts to the data store, at launch. The first time, those from before they synced go in.
    func linkHearts(_ container: ModelContainer) {
        let store = HeartedPalettes(container: container)
        if !d.bool(forKey: Self.heartsStoredKey) {
            guard (try? store.add(hearts)) != nil else { return }
            d.set(true, forKey: Self.heartsStoredKey)
        }
        heartStore = store
        refreshHearts()
    }
    /// Takes in hearts given or taken back on another device.
    func refreshHearts() {
        guard let now = try? heartStore?.all(), now != hearts else { return }
        hearts = now
    }
    /// Another palette each day, out of `palettes`. Off holds the one showing.
    var rotates: Bool {
        get { rotation.rotates }
        set { rotation.rotates = newValue }
    }
    /// Shows a palette now. Rotation, when on, goes on tomorrow.
    func choose(_ s: ColorSuite) {
        rotation.shown = s
        palette = .trending
    }
    /// Puts back a palette and rotation read earlier.
    func restore(palette: PaletteKind, rotation: PaletteRotation) {
        self.rotation = rotation
        self.palette = palette
    }
    /// Moves on to the day's palettes if the day has changed. Called when the app comes to the front, at midnight, and
    /// before the widgets are written.
    func refreshDay(_ now: Date = Date()) {
        let day = PaletteRotation.dayNumber(now)
        guard day != rotation.day else { return }
        let new = Self.newPalettes(on: day, web: webPalettes)
        rotation.advance(to: day, options: new + hearts.filter { h in !new.contains { $0.id == h.id } })
    }
    /// Downloads the web's list if it is not here yet. Offline, the built-in palettes stay and the next call tries again.
    func loadWebPalettes() async {
        guard webPalettes.isEmpty, !loadingWeb, let url = URL(string: WebPalettes.list) else { return }
        loadingWeb = true
        defer { loadingWeb = false }
        guard let (data, response) = try? await URLSession.shared.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return }
        // A thousand palettes are checked: off the main actor.
        guard let list = await Task.detached(operation: { WebPalettes.parse(data) }).value else { return }
        webPalettes = list
        if let kept = try? JSONEncoder().encode(list) { d.set(kept, forKey: Self.webKey) }
    }
    private func applyCanvas() { Color.canvasOverride = (suite?.canvas).map(Color.init(hex:)) }

    /// The light or dark appearance the palette's page asks for; nil (custom colors): the system's.
    var colorScheme: ColorScheme? { suite.map { $0.dark ? .dark : .light } }
    /// The name of the colors in use.
    var paletteLabel: String { suite?.name ?? "Custom" }

    var current: Palette { suite.map { Palette($0) } ?? customPalette }
    var customPalette: Palette { Palette(modes: customModes.map { Color($0) }, contexts: customContexts.map { Color($0) }) }
    /// The fill of a selected tag or focus: the custom scheme's own choice when one is set, otherwise the scheme's
    /// "on" color (its second level color).
    var selectedColor: Color {
        if palette == .custom, let c = customSelected { return Color(c) }
        return contextColor(1)
    }
    /// Each item takes the next of the palette's colors among its siblings (shifted by level), so neighbors differ.
    /// Custom colors are one per level.
    var varied: Bool { palette != .custom }
    /// How many colors the scheme has before they repeat.
    var contextCount: Int { current.contexts.count }
    func contextColor(_ index: Int) -> Color {
        let c = current.contexts
        return c.isEmpty ? .primary : c[((index % c.count) + c.count) % c.count]
    }
    /// Xylophone mode's two key colors, both from the current scheme: the naturals ("white" keys) take its lightest
    /// color and the sharps and flats ("black" keys) its darkest, so the two read apart as on a piano. A scheme with
    /// fewer than two distinct colors falls back to its first color and ink.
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
    /// The palette place of an item's own hue, from its level (and, in a palette, its place among its siblings).
    private func paletteIndex(depth: Int, sibling: Int = 0) -> Int {
        varied ? max(depth, 0) * ColorSuite.levelStep(count: contextCount) + max(sibling, 0) : max(depth, 0)
    }
    /// The palette places to pick an item's color from: the scheme's colors, each once (custom colors can repeat).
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
    /// A gray keeps status and holder as strength, so it still follows light and dark mode.
    /// A palette moves the hue along by the item's place among its siblings too (`sibling`), so items side by
    /// side differ.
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

    /// Copy a palette into the custom slots (starting point for editing).
    func copyToCustom(_ s: ColorSuite) {
        let env = EnvironmentValues(), p = Palette(s, slots: true)
        customModes = p.modes.map { $0.resolve(in: env) }
        customContexts = p.contexts.map { $0.resolve(in: env) }
        customSelected = nil   // a palette has no color of its own for selections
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
