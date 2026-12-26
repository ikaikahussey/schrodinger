import SwiftUI
import AppIntents

/// A palette held on a widget (Edit Widget ▸ Colors); none: the app's colors, which change with its palette. The choices
/// are the app's: the day's new palettes and the hearted ones. The id carries the whole palette, so a widget keeps the
/// one it was given after the app no longer offers it.
struct WidgetPalette: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Palette"
    static let defaultQuery = WidgetPaletteQuery()
    let id: String
    let name: String
    let hexes: [String]
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
    var suite: ColorSuite { ColorSuite(id: hexes.joined(separator: "-"), name: name, hexes: hexes) }

    init(_ s: ColorSuite) {
        name = s.name; hexes = s.hexes
        id = s.name + "|" + s.hexes.joined(separator: "-")
    }
    init?(id: String) {
        let parts = id.components(separatedBy: "|")
        guard parts.count == 2 else { return nil }
        let colors = parts[1].components(separatedBy: "-")
        guard colors.allSatisfy({ $0.count == 6 && UInt32($0, radix: 16) != nil }) else { return nil }
        self.id = id; name = parts[0]; hexes = colors
    }
}

struct WidgetPaletteQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [WidgetPalette] { identifiers.compactMap { WidgetPalette(id: $0) } }
    func suggestedEntities() async throws -> [WidgetPalette] {
        (WidgetVault.snapshot()?.palettes ?? TrendingPalettes.all).map { WidgetPalette($0) }
    }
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
