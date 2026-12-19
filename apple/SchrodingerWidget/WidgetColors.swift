import SwiftUI
import AppIntents

/// The widget's own color scheme (Edit Widget ▸ Colors): the app's scheme, or one of these, each with level colors
/// and a background of its own.
enum WidgetColors: String, AppEnum {
    case app, sunset, ocean, aurora, neon, forest, candy, ember, paper

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Colors"
    static let caseDisplayRepresentations: [WidgetColors: DisplayRepresentation] = [
        .app: DisplayRepresentation(title: "Same as the app", image: .init(systemName: "app")),
        .sunset: DisplayRepresentation(title: "Sunset", subtitle: "Coral, gold and violet on dusk", image: .init(systemName: "sun.horizon.fill")),
        .ocean: DisplayRepresentation(title: "Ocean", subtitle: "Teal and aqua on deep blue", image: .init(systemName: "water.waves")),
        .aurora: DisplayRepresentation(title: "Aurora", subtitle: "Green and violet on night sky", image: .init(systemName: "sparkles")),
        .neon: DisplayRepresentation(title: "Neon", subtitle: "Hot pink and cyan on black", image: .init(systemName: "bolt.fill")),
        .forest: DisplayRepresentation(title: "Forest", subtitle: "Moss and amber on pine", image: .init(systemName: "leaf.fill")),
        .candy: DisplayRepresentation(title: "Candy", subtitle: "Bright pastels on cream", image: .init(systemName: "birthday.cake.fill")),
        .ember: DisplayRepresentation(title: "Ember", subtitle: "Orange and red on charcoal", image: .init(systemName: "flame.fill")),
        .paper: DisplayRepresentation(title: "Paper", subtitle: "Ink colors on warm paper", image: .init(systemName: "doc.plaintext")),
    ]

    /// Level colors (6-digit hex), outermost first; nil: the app's.
    var levels: [String]? {
        switch self {
        case .app: nil
        case .sunset: ["FF6B6B", "FFB347", "FFD93D", "C77DFF", "FF8FAB", "F4A261"]
        case .ocean: ["2EC4B6", "48CAE4", "90E0EF", "06D6A0", "4CC9F0", "A8DADC"]
        case .aurora: ["39FF88", "7CF5D0", "B388FF", "5EEAD4", "E879F9", "A3E635"]
        case .neon: ["FF2E97", "00F0FF", "FFE600", "7CFF00", "B026FF", "FF7A00"]
        case .forest: ["A7C957", "F2CC8F", "6A994E", "E9C46A", "BC6C25", "DDA15E"]
        case .candy: ["FF5D8F", "4CC9F0", "F9A826", "8E7DFF", "2EC4B6", "FF7AA2"]
        case .ember: ["FF7B00", "FF3D00", "FFB703", "E85D04", "FFD166", "D00000"]
        case .paper: ["B23A48", "1D4E89", "2D6A4F", "7B2CBF", "BC6C25", "37474F"]
        }
    }
    /// Drawn on a dark background (light text) whatever the system setting.
    var dark: Bool {
        switch self {
        case .app, .candy, .paper: false
        default: true
        }
    }
    /// The widget's background; nil: the app's (system or black).
    var background: LinearGradient? {
        func g(_ a: UInt32, _ b: UInt32) -> LinearGradient {
            LinearGradient(colors: [Color(widgetHex: a), Color(widgetHex: b)], startPoint: .topLeading, endPoint: .bottomTrailing)
        }
        switch self {
        case .app: return nil
        case .sunset: return g(0x2B1055, 0x7A2D4E)
        case .ocean: return g(0x03045E, 0x0B4F6C)
        case .aurora: return g(0x0B1026, 0x1B3A4B)
        case .neon: return g(0x07000F, 0x1A0033)
        case .forest: return g(0x0F2417, 0x1F3B2A)
        case .candy: return g(0xFFF4E6, 0xFFE3EC)
        case .ember: return g(0x1A1110, 0x3A1A12)
        case .paper: return g(0xFBF6EC, 0xF1E8D6)
        }
    }
}

extension Color {
    init(widgetHex hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}
