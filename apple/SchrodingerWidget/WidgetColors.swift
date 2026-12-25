import SwiftUI
import AppIntents

/// The widget's own colors (Edit Widget ▸ Colors): the app's, which follow its daily palette, or one trending palette
/// held on this widget. The cases are the ids in `TrendingPalettes`; App Intents reads the names at build time, so they
/// are written out here.
enum WidgetColors: String, AppEnum {
    case app
    case fieryOcean, oliveGardenFeast, oceanBlueSerenity, darkSunset, cherryBlossomBloom, freshGreens
    case goldenSummerFields, oceanBreeze, softLavender, pastelDreamlandAdventure, boldBerry, deepSea
    case sunnyBeachDay, warmNeutralTones, refreshingSummerFun, oceanSunset, boldHues, summerOceanBreeze
    case vibrantColorFiesta, autumnHarvest, harmoniousMidnightSerenade, earthyForestHues, neutralElegance, vividNightfall
    case minimalistElegance, sereneBlue, peachyDelight, fieryRed, goldenTwilight, enchantedForest
    case neutralHarmonyBliss, vibrantNature, pastelFantasy, warmEmbrace

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Colors"
    static let caseDisplayRepresentations: [WidgetColors: DisplayRepresentation] = [
        .app: "Same as the app",
        .fieryOcean: "Fiery Ocean",
        .oliveGardenFeast: "Olive Garden Feast",
        .oceanBlueSerenity: "Ocean Blue Serenity",
        .darkSunset: "Dark Sunset",
        .cherryBlossomBloom: "Cherry Blossom Bloom",
        .freshGreens: "Fresh Greens",
        .goldenSummerFields: "Golden Summer Fields",
        .oceanBreeze: "Ocean Breeze",
        .softLavender: "Soft Lavender",
        .pastelDreamlandAdventure: "Pastel Dreamland Adventure",
        .boldBerry: "Bold Berry",
        .deepSea: "Deep Sea",
        .sunnyBeachDay: "Sunny Beach Day",
        .warmNeutralTones: "Warm Neutral Tones",
        .refreshingSummerFun: "Refreshing Summer Fun",
        .oceanSunset: "Ocean Sunset",
        .boldHues: "Bold Hues",
        .summerOceanBreeze: "Summer Ocean Breeze",
        .vibrantColorFiesta: "Vibrant Color Fiesta",
        .autumnHarvest: "Autumn Harvest",
        .harmoniousMidnightSerenade: "Harmonious Midnight Serenade",
        .earthyForestHues: "Earthy Forest Hues",
        .neutralElegance: "Neutral Elegance",
        .vividNightfall: "Vivid Nightfall",
        .minimalistElegance: "Minimalist Elegance",
        .sereneBlue: "Serene Blue",
        .peachyDelight: "Peachy Delight",
        .fieryRed: "Fiery Red",
        .goldenTwilight: "Golden Twilight",
        .enchantedForest: "Enchanted Forest",
        .neutralHarmonyBliss: "Neutral Harmony Bliss",
        .vibrantNature: "Vibrant Nature",
        .pastelFantasy: "Pastel Fantasy",
        .warmEmbrace: "Warm Embrace",
    ]

    /// The palette held; nil: the app's colors.
    var suite: ColorSuite? { self == .app ? nil : TrendingPalettes.named(rawValue) }
}

extension WidgetSnapshot {
    /// Draws with this palette in place of the app's colors.
    mutating func use(_ suite: ColorSuite) {
        levelColors = suite.items; canvas = suite.canvas; darkTheme = suite.dark
    }
}

extension Color {
    /// sRGB color from a 6-digit hex string.
    init(widgetHex hex: String) {
        let c = ColorSuite.rgb(hex)
        self.init(red: c[0], green: c[1], blue: c[2])
    }
}
