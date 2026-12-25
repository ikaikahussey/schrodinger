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

#if os(iOS)
/// The status bar (clock, battery) in the appearance that reads on the screen's color. Nil: the system's choice.
/// SwiftUI sets it only through `preferredColorScheme`, which changes the sheets and the nav too, or through a
/// navigation bar that shows (`toolbarColorScheme`), and the app hides its bar. So the window's root controller is
/// given the answer here. What it presents (sheets, previews) still answers for itself.
struct StatusBarInk: UIViewRepresentable {
    let scheme: ColorScheme?
    func makeUIView(context: Context) -> Probe {
        let v = Probe()
        v.isUserInteractionEnabled = false
        return v
    }
    func updateUIView(_ v: Probe, context: Context) {
        v.style = scheme.map { $0 == .dark ? .lightContent : .darkContent }
    }

    /// Finds the window it is in, and so its root controller.
    final class Probe: UIView {
        var style: UIStatusBarStyle? { didSet { if style != oldValue { apply() } } }
        override func didMoveToWindow() { super.didMoveToWindow(); apply() }
        private func apply() {
            guard let root = window?.rootViewController else { return }
            StatusBarInk.override(type(of: root))
            if let style { StatusBarInk.styles.setObject(NSNumber(value: style.rawValue), forKey: root) }
            else { StatusBarInk.styles.removeObject(forKey: root) }   // setting nil would keep the old one
            root.setNeedsStatusBarAppearanceUpdate()
        }
    }

    /// The style set for each window's root controller.
    private static let styles = NSMapTable<UIViewController, NSNumber>.weakToStrongObjects()
    private static var overridden: Set<ObjectIdentifier> = []

    /// Makes controllers of this class (SwiftUI's own, which can't be subclassed here) answer with the style set for
    /// them, and as before when none is.
    private static func override(_ cls: UIViewController.Type) {
        guard overridden.insert(ObjectIdentifier(cls)).inserted else { return }
        let styleSel = #selector(getter: UIViewController.preferredStatusBarStyle)
        let childSel = #selector(getter: UIViewController.childForStatusBarStyle)
        guard let styleWas = class_getInstanceMethod(cls, styleSel), let childWas = class_getInstanceMethod(cls, childSel) else { return }
        typealias StyleFn = @convention(c) (UIViewController, Selector) -> UIStatusBarStyle
        typealias ChildFn = @convention(c) (UIViewController, Selector) -> UIViewController?
        let oldStyle = unsafeBitCast(method_getImplementation(styleWas), to: StyleFn.self)
        let oldChild = unsafeBitCast(method_getImplementation(childWas), to: ChildFn.self)
        let style: @convention(block) (UIViewController) -> UIStatusBarStyle = { vc in
            MainActor.assumeIsolated { styles.object(forKey: vc).flatMap { UIStatusBarStyle(rawValue: $0.intValue) } } ?? oldStyle(vc, styleSel)
        }
        let child: @convention(block) (UIViewController) -> UIViewController? = { vc in
            MainActor.assumeIsolated { styles.object(forKey: vc) != nil } ? nil : oldChild(vc, childSel)
        }
        class_replaceMethod(cls, styleSel, imp_implementationWithBlock(style), method_getTypeEncoding(styleWas))
        class_replaceMethod(cls, childSel, imp_implementationWithBlock(child), method_getTypeEncoding(childWas))
    }
}
#endif
