import SwiftUI
import WidgetKit
import AppIntents

// The widget's page, as the app's: the scheme's page color, or inside an item the color the item's tile had on the
// level above; the path and the title card on the page color; and controls all in the one text color.

/// The colors a widget is drawn in.
struct WidgetPage {
    let s: WidgetSnapshot
    let dark: Bool
    /// The colors laid over the page color, outermost first: one for each item from the top level to the one shown.
    var layers: [Color] = []

    /// The scheme's page color: its own, or white or black.
    var canvas: Color { s.canvas.map(Color.init(widgetHex:)) ?? (dark ? .black : .white) }
    /// What the page looks like behind the tiles.
    var color: Color { layers.reduce(canvas) { laid($1, over: $0) } }

    /// `fill` as a tile (`layers` deep) laid over the opaque `under`.
    func laid(_ fill: Color, layers: Int = 1, over under: Color, opacity: Double = TileNest.opacity) -> Color {
        let env = environment
        let f = fill.resolve(in: env), u = under.resolve(in: env)
        let a = 1 - pow(1 - opacity * Double(f.opacity), Double(max(0, layers)))
        func mix(_ c: Float, _ b: Float) -> Double { Double(c) * a + Double(b) * (1 - a) }
        return Color(red: mix(f.red, u.red), green: mix(f.green, u.green), blue: mix(f.blue, u.blue))
    }
    /// White text reads better than black on `fill` (the app's rule, `PanelPalette.text`).
    func isDeep(_ fill: Color) -> Bool {
        let r = fill.resolve(in: environment)
        return 0.2126 * Double(r.linearRed) + 0.7152 * Double(r.linearGreen) + 0.0722 * Double(r.linearBlue) <= 0.30
    }
    func ink(on fill: Color) -> Color { isDeep(fill) ? .white : .black }

    private var environment: EnvironmentValues {
        var env = EnvironmentValues()
        env.colorScheme = dark ? .dark : .light
        return env
    }
}

/// Text in the typeface chosen in the app, growing with the system's text size.
func appFont(_ s: WidgetSnapshot, size: CGFloat, relativeTo style: Font.TextStyle, weight: Font.Weight = .bold) -> Font {
    switch s.typeface {
    case nil: .system(style, design: .default, weight: weight)
    case "rounded": .system(style, design: .rounded, weight: weight)
    case "condensed": .system(style, design: .default, weight: weight).width(.condensed)
    case let name?: .custom(name, size: size, relativeTo: style).weight(weight)
    }
}

/// The scheme's color at a palette place ("" there: the text color).
func paletteColor(_ index: Int, in s: WidgetSnapshot) -> Color {
    let c = s.levelColors
    guard !c.isEmpty else { return .accentColor }
    let hex = c[((index % c.count) + c.count) % c.count]
    return hex.count == 6 ? Color(widgetHex: hex) : .primary
}

/// An item's color as a tile and as a page, as the app's `tileColor`: the scheme's color for its slot, strength by
/// status, darkness by holder.
func tileColor(_ item: WidgetItem, in tree: WidgetTree) -> Color {
    let s = tree.s, shade = ItemShade(item), index = tree.paletteIndex(depth: tree.slot(of: item.id))
    let base = paletteColor(index, in: s)
    let r = base.resolve(in: EnvironmentValues())
    if base == .primary || ItemShade.isGray(Double(r.red), Double(r.green), Double(r.blue)) { return base.opacity(shade.grayOpacity) }
    return Color(red: shade.channel(Double(r.red)), green: shade.channel(Double(r.green)), blue: shade.channel(Double(r.blue)))
}

// MARK: - Background

/// The page behind everything, and the light or dark appearance the palette's page asks for.
struct WidgetBackdrop: ViewModifier {
    let snapshot: WidgetSnapshot?
    /// See `WidgetPage.layers`.
    var layers: [Color] = []

    /// Nil: the system's (custom colors, as in the app).
    private var scheme: ColorScheme? {
        snapshot?.darkTheme == true ? .dark : snapshot?.canvas != nil ? .light : nil
    }

    func body(content: Content) -> some View {
        content
            .modifier(HeldScheme(scheme: scheme))
            .containerBackground(for: .widget) { page.modifier(HeldScheme(scheme: scheme)) }
    }

    private var page: some View {
        ZStack {
            if let c = snapshot?.canvas { Color(widgetHex: c) } else { SystemPage() }
            ForEach(Array(layers.enumerated()), id: \.offset) { $0.element.opacity(TileNest.opacity) }
        }
    }

    /// White, or black in dark mode, as the app's page is.
    private struct SystemPage: View {
        @Environment(\.colorScheme) private var scheme
        var body: some View { scheme == .dark ? Color.black : Color.white }
    }
}

/// Draws light or dark whatever the system setting; nil: as the system is.
struct HeldScheme: ViewModifier {
    let scheme: ColorScheme?
    @Environment(\.colorScheme) private var system
    func body(content: Content) -> some View { content.environment(\.colorScheme, scheme ?? system) }
}

// MARK: - The top line

/// The top line, the same over the list and over the tiles: the path (the cat, then the items above the one shown),
/// the item's title card, how many items are here, the page arrows and +.
struct WidgetHeader: View {
    let model: OutlineModel
    let page: WidgetPage
    let family: WidgetFamily
    let height: CGFloat

    private var compact: Bool { family == .systemSmall }
    /// Steps of the path shown beside the cat, nearest first in importance.
    private var maxSteps: Int { family == .systemMedium ? 1 : 2 }

    var body: some View {
        let m = model
        HStack(spacing: compact ? 4 : 6) {
            if compact { compactBack } else { path }
            // The item shown is a to-do: its check box, beside its title card.
            if let level = m.level.flatMap({ m.s.item($0) }), level.isTodo {
                Button(intent: ToggleItemDoneIntent(itemID: level.id, done: !level.isDone)) {
                    Image(systemName: level.isDone ? "checkmark.square.fill" : "square")
                        .font(.system(size: compact ? 13 : 16, weight: .bold))
                        .foregroundStyle(page.ink(on: page.color))
                        .contentShape(Rectangle().inset(by: -5))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(level.isDone ? "Done" : "Not done")
            }
            if let title = m.title {
                let done = m.level.flatMap { m.s.item($0)?.isDone } ?? false
                if compact { card(title, done: done) }
                else { Link(destination: m.level.map(WidgetLink.item) ?? WidgetLink.app) { card(title, done: done) } }
            }
            if !compact {
                let c = m.counts
                if c.all > 0 {
                    Text(m.setup.showDone ? "\(c.all - c.open)/\(c.all)" : "\(c.open)")
                        .font(.caption2.weight(.bold).monospacedDigit())
                        .foregroundStyle(page.ink(on: page.color).opacity(0.7))
                        .accessibilityLabel(m.setup.showDone ? "\(c.all - c.open) of \(c.all) done" : "\(c.open) open")
                }
            }
            Spacer(minLength: 0)
            if m.pageCount > 1 {
                pageButton("chevron.up", "Previous page", -1, enabled: m.page > 0)
                if !compact {
                    Text("\(m.page + 1)/\(m.pageCount)").font(.caption2.weight(.bold).monospacedDigit())
                        .foregroundStyle(page.ink(on: page.color).opacity(0.7))
                }
                pageButton("chevron.down", "Next page", 1, enabled: m.page < m.pageCount - 1)
            }
            if !compact {
                Link(destination: WidgetLink.newNote) { WidgetControl(symbol: "plus", canvas: page.canvas, size: height) }
                    .accessibilityLabel("New quick note")
            }
        }
        .lineLimit(1)
    }

    private func pageButton(_ icon: String, _ label: String, _ delta: Int, enabled: Bool) -> some View {
        Button(intent: PageWidgetIntent(setup: model.setup.key, delta: delta)) {
            WidgetControl(symbol: icon, canvas: page.canvas, size: compact ? 20 : height).opacity(enabled ? 1 : 0.35)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(label)
    }

    /// The title on the page color, whatever the screen's color is behind it.
    private func card(_ title: String, done: Bool) -> some View {
        Text(title).strikethrough(done)
            .font(appFont(model.s, size: compact ? 12 : 15, relativeTo: compact ? .caption : .subheadline))
            .foregroundStyle(.primary)
            .padding(.horizontal, compact ? 6 : 9)
            .frame(height: height)
            .background(page.canvas, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .accessibilityAddTraits(.isHeader)
    }

    // MARK: The path

    /// The cat goes to the whole outline (or opens the app, when the widget is there or starts further in); each step
    /// goes up to its item.
    @ViewBuilder private var path: some View {
        if model.level != nil && model.start == nil {
            Button(intent: ZoomWidgetIntent(setup: model.setup.key, target: nil)) { cat }
                .buttonStyle(.plain).accessibilityLabel("Up to the whole outline")
        } else {
            Link(destination: WidgetLink.app) { cat }.accessibilityLabel("Open Schrodinger's Tasks")
        }
        ForEach(model.steps.suffix(maxSteps)) { step in
            Button(intent: ZoomWidgetIntent(setup: model.setup.key, target: step.id)) {
                crumb(fill: tileColor(step, in: model.tree), opacity: 0.4) {
                    HStack(spacing: 3) {
                        Image(systemName: "chevron.right").font(.system(size: 7, weight: .heavy)).opacity(0.6)
                        Text(Self.short(step.title)).strikethrough(step.isDone)
                    }
                    .font(.system(.caption, design: .default, weight: .bold).width(.condensed))
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Up to " + (step.title.isEmpty ? "Untitled" : step.title))
        }
        .fixedSize()
    }

    /// On a small widget: one step up, in the color of the item it leads to. At the top, the cat.
    @ViewBuilder private var compactBack: some View {
        if model.level != model.start {
            let up = model.steps.last
            Button(intent: ZoomWidgetIntent(setup: model.setup.key, target: up?.id)) {
                crumb(fill: up.map { tileColor($0, in: model.tree) } ?? .primary, opacity: up == nil ? 0.15 : 0.4) {
                    Image(systemName: "chevron.left").font(.caption.weight(.bold))
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Up a level")
        } else if model.title == nil {
            cat
        }
    }

    private var cat: some View {
        crumb(fill: .primary, opacity: 0.15) { CatMark(paper: page.canvas).frame(width: height - 5, height: height - 5) }
    }

    /// One step, tinted in its item's color, on the page color.
    private func crumb<Label: View>(fill: Color, opacity: Double, @ViewBuilder content: () -> Label) -> some View {
        content()
            .foregroundStyle(.primary)
            .padding(.horizontal, compact ? 6 : 8)
            .frame(height: height)
            .background { Capsule().fill(fill.opacity(opacity)).background(page.canvas, in: Capsule()) }
            .contentShape(Capsule())
    }

    /// A step's name, short enough to leave the title its room.
    static func short(_ title: String) -> String {
        let t = title.isEmpty ? "Untitled" : title
        return t.count > 12 ? t.prefix(11).trimmingCharacters(in: .whitespaces) + "\u{2026}" : t
    }
}

/// A round control: the text color, its glyph in the page color, as the buttons of the app's nav.
struct WidgetControl: View {
    let symbol: String
    let canvas: Color
    let size: CGFloat
    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.46, weight: .heavy))
            .foregroundStyle(canvas)
            .frame(width: size, height: size)
            .background(Circle().fill(.primary))
            .contentShape(Circle())
    }
}
