import SwiftUI
import AppIntents

/// The widget's own color scheme (Edit Widget ▸ Colors): the app's scheme, or one of these, each with level colors
/// and a background of its own.
enum WidgetColors: String, AppEnum {
    case app, sunset, ocean, aurora, neon, forest, candy, ember, paper

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Colors"
    static let caseDisplayRepresentations: [WidgetColors: DisplayRepresentation] = [
        .app: DisplayRepresentation(title: "Same as the app", image: .init(systemName: "app")),
        .sunset: DisplayRepresentation(title: "Sunset", subtitle: "Coral, gold, violet and teal on dusk", image: .init(systemName: "sun.horizon.fill")),
        .ocean: DisplayRepresentation(title: "Ocean", subtitle: "Aqua, peach and magenta on deep blue", image: .init(systemName: "water.waves")),
        .aurora: DisplayRepresentation(title: "Aurora", subtitle: "Green, violet and gold on night sky", image: .init(systemName: "sparkles")),
        .neon: DisplayRepresentation(title: "Neon", subtitle: "Pink, cyan, yellow and lime on black", image: .init(systemName: "bolt.fill")),
        .forest: DisplayRepresentation(title: "Forest", subtitle: "Moss, terracotta and sky on pine", image: .init(systemName: "leaf.fill")),
        .candy: DisplayRepresentation(title: "Candy", subtitle: "Bright pastels on cream", image: .init(systemName: "birthday.cake.fill")),
        .ember: DisplayRepresentation(title: "Ember", subtitle: "Orange, sky and rose on charcoal", image: .init(systemName: "flame.fill")),
        .paper: DisplayRepresentation(title: "Paper", subtitle: "Ink colors on warm paper", image: .init(systemName: "doc.plaintext")),
    ]

    /// Level colors (6-digit hex), outermost first; nil: the app's.
    var levels: [String]? {
        switch self {
        case .app: nil
        case .sunset: ["FF6B6B", "FFD93D", "C77DFF", "4ECDC4", "FF9F1C", "F15BB5", "9BF6FF", "FFADAD"]
        case .ocean: ["2EC4B6", "FFBF69", "4CC9F0", "F72585", "90E0EF", "06D6A0", "B5179E", "FFD166"]
        case .aurora: ["39FF88", "B388FF", "FFD60A", "00E5FF", "FF5CA8", "A3E635", "7C83FD", "FF9E00"]
        case .neon: ["FF2E97", "00F0FF", "FFE600", "7CFF00", "B026FF", "FF7A00", "00FFB2", "FF4D4D"]
        case .forest: ["A7C957", "F2CC8F", "E76F51", "8ECAE6", "E9C46A", "C9ADA7", "2A9D8F", "FFB4A2"]
        case .candy: ["FF5D8F", "4CC9F0", "F9A826", "8E7DFF", "2EC4B6", "FF7B54", "B5E48C", "D16BA5"]
        case .ember: ["FF7B00", "4CC9F0", "FFD166", "EF476F", "06D6A0", "FF3D00", "C77DFF", "FFB703"]
        case .paper: ["B23A48", "1D4E89", "2D6A4F", "C77700", "7B2CBF", "0F7C8C", "D1495B", "37474F"]
        }
    }
    /// Drawn on a dark background (light text) whatever the system setting.
    var dark: Bool {
        switch self {
        case .app, .candy, .paper: false
        default: true
        }
    }
    /// The page color the path and the title card sit on (6-digit hex), the app's for the same scheme; nil: the app's.
    var canvas: String? {
        switch self {
        case .app: nil
        case .sunset: "2B1640"; case .ocean: "061A40"; case .aurora: "0B1026"; case .neon: "07000F"
        case .forest: "12261A"; case .candy: "FFF4EC"; case .ember: "1C1210"; case .paper: "FBF6EC"
        }
    }
    /// The widget's background; nil: the app's page color.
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
