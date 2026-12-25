import SwiftUI

// Text on an item's screen. Inside an item the whole screen is the item's color (`OutlineView.pageBackdrop`), which can
// be dark while the palette's page is light, or the other way around. What is drawn straight on that color takes the
// light or dark appearance that reads on it, so `Color.ink` there is white on a dark color and black on a light one.
// What has a page-colored backing of its own (the path's steps, an open row's field, sheets) keeps the app's.

extension EnvironmentValues {
    /// The app's own appearance, for what sits on the page color inside an item's screen. Nil outside of one.
    @Entry var appScheme: ColorScheme? = nil
}

/// Draws its content in the appearance that reads on the screen's color. Nil: the app's.
struct PageScheme: ViewModifier {
    let scheme: ColorScheme?
    @Environment(\.colorScheme) private var app
    func body(content: Content) -> some View {
        content.environment(\.colorScheme, scheme ?? app).environment(\.appScheme, app)
    }
}

/// Goes back to the app's appearance, for content on a page-colored backing.
struct OnPageColor: ViewModifier {
    var on = true
    @Environment(\.colorScheme) private var scheme
    @Environment(\.appScheme) private var app
    func body(content: Content) -> some View {
        content.environment(\.colorScheme, on ? app ?? scheme : scheme)
    }
}
extension View {
    /// See `OnPageColor`. Its backing goes inside: `content.background(Color.canvas).onPageColor()`.
    func onPageColor(_ on: Bool = true) -> some View { modifier(OnPageColor(on: on)) }
}

extension PanelPalette {
    /// The appearance whose text reads on `fill`: dark (white text) on a dark color, light (black text) on a light one.
    static func scheme(on fill: Color) -> ColorScheme { text(on: fill) == .white ? .dark : .light }
}

extension TileNest {
    /// The color of an item's screen: the page color, then one layer for each item from the top level down to it.
    static func screen(_ layers: [Color], canvas: Color, dark: Bool) -> Color {
        layers.reduce(canvas) { composite($1, layers: 1, dark: dark, over: $0) }
    }
}
