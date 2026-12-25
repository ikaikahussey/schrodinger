/// Coolors' trending palettes (coolors.co/palettes/trending), in the page's order as read on December 25, 2026. Left out:
/// unnamed ones, repeats of a name, and those too gray or too dark to tell items apart (Black & Gold Elegance, Light
/// Steel, Blue Serenity, Midnight Magic). The app does not fetch the page: to refresh the suite, edit this list and the
/// cases of `WidgetColors`, which must match it.
enum TrendingPalettes {
    static let source = "https://coolors.co/palettes/trending"
    static let all: [ColorSuite] = [
        ColorSuite(id: "fieryOcean", name: "Fiery Ocean", hexes: ["780000", "C1121F", "FDF0D5", "003049", "669BBC"]),
        ColorSuite(id: "oliveGardenFeast", name: "Olive Garden Feast", hexes: ["606C38", "283618", "FEFAE0", "DDA15E", "BC6C25"]),
        ColorSuite(id: "oceanBlueSerenity", name: "Ocean Blue Serenity", hexes: ["03045E", "023E8A", "0077B6", "0096C7", "00B4D8", "48CAE4", "90E0EF", "ADE8F4", "CAF0F8"]),
        ColorSuite(id: "darkSunset", name: "Dark Sunset", hexes: ["335C67", "FFF3B0", "E09F3E", "9E2A2B", "540B0E"]),
        ColorSuite(id: "cherryBlossomBloom", name: "Cherry Blossom Bloom", hexes: ["590D22", "800F2F", "A4133C", "C9184A", "FF4D6D", "FF758F", "FF8FA3", "FFB3C1", "FFCCD5", "FFF0F3"]),
        ColorSuite(id: "freshGreens", name: "Fresh Greens", hexes: ["386641", "6A994E", "A7C957", "F2E8CF", "BC4749"]),
        ColorSuite(id: "goldenSummerFields", name: "Golden Summer Fields", hexes: ["CCD5AE", "E9EDC9", "FEFAE0", "FAEDCD", "D4A373"]),
        ColorSuite(id: "oceanBreeze", name: "Ocean Breeze", hexes: ["03045E", "0077B6", "00B4D8", "90E0EF", "CAF0F8"]),
        ColorSuite(id: "softLavender", name: "Soft Lavender", hexes: ["22223B", "4A4E69", "9A8C98", "C9ADA7", "F2E9E4"]),
        ColorSuite(id: "pastelDreamlandAdventure", name: "Pastel Dreamland Adventure", hexes: ["CDB4DB", "FFC8DD", "FFAFCC", "BDE0FE", "A2D2FF"]),
        ColorSuite(id: "boldBerry", name: "Bold Berry", hexes: ["F9DBBD", "FFA5AB", "DA627D", "A53860", "450920"]),
        ColorSuite(id: "deepSea", name: "Deep Sea", hexes: ["0D1B2A", "1B263B", "415A77", "778DA9", "E0E1DD"]),
        ColorSuite(id: "sunnyBeachDay", name: "Sunny Beach Day", hexes: ["264653", "2A9D8F", "E9C46A", "F4A261", "E76F51"]),
        ColorSuite(id: "warmNeutralTones", name: "Warm Neutral Tones", hexes: ["582F0E", "7F4F24", "936639", "A68A64", "B6AD90", "C2C5AA", "A4AC86", "656D4A", "414833", "333D29"]),
        ColorSuite(id: "refreshingSummerFun", name: "Refreshing Summer Fun", hexes: ["8ECAE6", "219EBC", "023047", "FFB703", "FB8500"]),
        ColorSuite(id: "oceanSunset", name: "Ocean Sunset", hexes: ["001219", "005F73", "0A9396", "94D2BD", "E9D8A6", "EE9B00", "CA6702", "BB3E03", "AE2012", "9B2226"]),
        ColorSuite(id: "boldHues", name: "Bold Hues", hexes: ["F72585", "7209B7", "3A0CA3", "4361EE", "4CC9F0"]),
        ColorSuite(id: "summerOceanBreeze", name: "Summer Ocean Breeze", hexes: ["E63946", "F1FAEE", "A8DADC", "457B9D", "1D3557"]),
        ColorSuite(id: "vibrantColorFiesta", name: "Vibrant Color Fiesta", hexes: ["FFBE0B", "FB5607", "FF006E", "8338EC", "3A86FF"]),
        ColorSuite(id: "autumnHarvest", name: "Autumn Harvest", hexes: ["6F1D1B", "BB9457", "432818", "99582A", "FFE6A7"]),
        ColorSuite(id: "harmoniousMidnightSerenade", name: "Harmonious Midnight Serenade", hexes: ["79B473", "70A37F", "41658A", "414073", "4C3957"]),
        ColorSuite(id: "earthyForestHues", name: "Earthy Forest Hues", hexes: ["DAD7CD", "A3B18A", "588157", "3A5A40", "344E41"]),
        ColorSuite(id: "neutralElegance", name: "Neutral Elegance", hexes: ["463F3A", "8A817C", "BCB8B1", "F4F3EE", "E0AFA0"]),
        ColorSuite(id: "vividNightfall", name: "Vivid Nightfall", hexes: ["10002B", "240046", "3C096C", "5A189A", "7B2CBF", "9D4EDD", "C77DFF", "E0AAFF"]),
        ColorSuite(id: "minimalistElegance", name: "Minimalist Elegance", hexes: ["2D3142", "BFC0C0", "FFFFFF", "EF8354", "4F5D75"]),
        ColorSuite(id: "sereneBlue", name: "Serene Blue", hexes: ["E7ECEF", "274C77", "6096BA", "A3CEF1", "8B8C89"]),
        ColorSuite(id: "peachyDelight", name: "Peachy Delight", hexes: ["D8E2DC", "FFE5D9", "FFCAD4", "F4ACB7", "9D8189"]),
        ColorSuite(id: "fieryRed", name: "Fiery Red", hexes: ["220901", "621708", "941B0C", "BC3908", "F6AA1C"]),
        ColorSuite(id: "goldenTwilight", name: "Golden Twilight", hexes: ["000814", "001D3D", "003566", "FFC300", "FFD60A"]),
        ColorSuite(id: "enchantedForest", name: "Enchanted Forest", hexes: ["EF233C", "D5F2E3", "73BA9B", "003E1F", "D90429"]),
        ColorSuite(id: "neutralHarmonyBliss", name: "Neutral Harmony Bliss", hexes: ["F4F1DE", "E07A5F", "3D405B", "81B29A", "F2CC8F"]),
        ColorSuite(id: "vibrantNature", name: "Vibrant Nature", hexes: ["DA2C38", "226F54", "87C38F", "F4F0BB", "43291F"]),
        ColorSuite(id: "pastelFantasy", name: "Pastel Fantasy", hexes: ["7BDFF2", "B2F7EF", "EFF7F6", "F7D6E0", "F2B5D4"]),
        ColorSuite(id: "warmEmbrace", name: "Warm Embrace", hexes: ["443742", "846C5B", "CEA07E", "EDD9A3", "E2E8C0"]),
    ]
    static func named(_ id: String) -> ColorSuite? { all.first { $0.id == id } }
}
