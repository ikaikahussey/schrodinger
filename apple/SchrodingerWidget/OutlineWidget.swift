import SwiftUI
import WidgetKit
import AppIntents

// The Home Screen widget: the outline (or the dated items, or the quick notes) as the app lists it. Each item's mark
// checks it off; an item with children has a chevron that opens it inside the widget, and a back button leads out;
// the arrows page through a long list; tapping an item's text opens it in the app; + opens the app with a new quick
// note. Small, medium, large and extra large (iPad).

struct OutlineEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot?
    let setup: WidgetSetupValues
    let place: WidgetPlace

    /// Drawn as the Console's tiles (the setup's Look, or the app's Display when the Look is "Same as the app").
    var console: Bool {
        switch setup.look {
        case .app: snapshot?.display == "console"
        case .list: false
        case .console: true
        }
    }
    /// Drawn dark whatever the system setting: the Console look, or a scheme that is always dark.
    var dark: Bool { setup.colors == .app ? (console || snapshot?.darkTheme == true) : setup.colors.dark }
}

struct OutlineProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> OutlineEntry {
        OutlineEntry(date: Date(), snapshot: WidgetSnapshot.sample, setup: WidgetSetupValues(), place: WidgetPlace())
    }
    func snapshot(for configuration: OutlineWidgetSetup, in context: Context) async -> OutlineEntry {
        entry(for: configuration, preview: context.isPreview)
    }
    func timeline(for configuration: OutlineWidgetSetup, in context: Context) async -> Timeline<OutlineEntry> {
        // The app asks for a redraw whenever the outline changes; the hourly one keeps "today" / "overdue" right.
        Timeline(entries: [entry(for: configuration, preview: false)], policy: .after(Date().addingTimeInterval(3600)))
    }
    private func entry(for configuration: OutlineWidgetSetup, preview: Bool) -> OutlineEntry {
        let setup = WidgetSetupValues(configuration)
        var snap: WidgetSnapshot? = WidgetVault.snapshot() ?? (preview ? WidgetSnapshot.sample : nil)
        // The widget's own Colors replace the app's level colors.
        if let levels = setup.colors.levels { snap?.levelColors = levels }
        return OutlineEntry(date: Date(), snapshot: snap, setup: setup, place: WidgetVault.place(for: setup.key))
    }
}

struct OutlineWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "OutlineWidget", intent: OutlineWidgetSetup.self, provider: OutlineProvider()) { entry in
            OutlineWidgetView(entry: entry)
                .modifier(DarkIf(on: entry.dark, background: entry.setup.colors.background))
        }
        .configurationDisplayName("Outline")
        .description("Check items off, open an item to see what is under it, and add a quick note.")
        .supportedFamilies(OutlineWidget.families)
    }

    /// Every Home Screen size, including iOS 27's full-page extra-large portrait on iPhone.
    static var families: [WidgetFamily] {
        var all: [WidgetFamily] = [.systemSmall, .systemMedium, .systemLarge, .systemExtraLarge]
        if #available(iOS 27.0, *) { all.append(.systemExtraLargePortrait) }
        return all
    }
}

/// What the widget shows for an entry: the level it is on, its rows, and the page.
struct OutlineModel {
    let entry: OutlineEntry
    let rowsPerPage: Int
    /// Only the items at the level shown, not what is under them (the Console's tiles).
    var flat = false

    var s: WidgetSnapshot { entry.snapshot ?? WidgetSnapshot() }
    var setup: WidgetSetupValues { entry.setup }
    /// The item the widget starts at, if it still exists.
    var start: UUID? { setup.start.flatMap { s.item($0)?.id } }
    /// The item whose children are listed: where the widget was opened to, if that is still under its start.
    var level: UUID? {
        guard setup.view == .outline else { return nil }
        if let z = entry.place.zoom, s.item(z) != nil, s.isInSubtree(z, of: start) { return z }
        return start
    }
    var allRows: [WidgetSnapshot.Row] {
        switch setup.view {
        case .outline: s.outlineRows(root: level, depth: flat ? 1 : level == nil && start == nil ? 2 : 3, showDone: setup.showDone)
        case .upcoming: s.upcomingRows()
        case .quickNotes: s.quickNoteRows(showDone: setup.showDone)
        }
    }
    var pageCount: Int { max(1, Int((Double(allRows.count) / Double(max(rowsPerPage, 1))).rounded(.up))) }
    var page: Int { min(max(entry.place.page, 0), pageCount - 1) }
    var rows: [WidgetSnapshot.Row] { Array(allRows.dropFirst(page * rowsPerPage).prefix(rowsPerPage)) }
    /// Where the back button leads: the parent of the level shown, not above the start. Nil when there is no way back.
    var back: UUID?? {
        guard let l = level, l != start else { return nil }
        let parent = s.item(l)?.parent
        if parent == WidgetSnapshot.quickNotesID { return .some(start) }
        if let p = parent, s.isInSubtree(p, of: start) { return .some(p) }
        return .some(start)
    }
    var title: String {
        switch setup.view {
        case .outline: level.flatMap { s.item($0)?.title }.map { $0.isEmpty ? "Untitled" : $0 } ?? "Schrodinger"
        case .upcoming: "Dated"
        case .quickNotes: "Quick notes"
        }
    }
    /// An item's color: by level with the app's colors; with the widget's own Colors, each item on screen takes the
    /// next color of the scheme, so neighbors differ. A color picked for the item in the app comes first.
    func color(for row: WidgetSnapshot.Row, at index: Int) -> Color {
        if let picked = row.item.color { return levelColor(picked, in: s) }
        return setup.colors.levels == nil ? levelColor(row.level, in: s) : levelColor(index, in: s)
    }
    /// Open items in the list, and all of them.
    var counts: (open: Int, all: Int) { let r = allRows; return (r.filter { !$0.item.isDone }.count, r.count) }
}

/// The Console look and an always-dark scheme draw on black in dark mode; otherwise the system's background.
struct DarkIf: ViewModifier {
    let on: Bool
    /// The widget's own Colors' background, in place of black or the system's.
    var background: LinearGradient? = nil
    func body(content: Content) -> some View {
        if let background {
            content.environment(\.colorScheme, on ? .dark : .light).containerBackground(background, for: .widget)
        } else if on {
            content.environment(\.colorScheme, .dark).containerBackground(Color.black, for: .widget)
        } else {
            content.containerBackground(.background, for: .widget)
        }
    }
}

struct OutlineWidgetView: View {
    let entry: OutlineEntry
    @Environment(\.widgetFamily) private var family

    private var compact: Bool { family == .systemSmall }
    /// Height of a list row with the gap under it, and of the header: the list fills the widget's whole height with
    /// as many rows as fit.
    private var rowHeight: CGFloat { compact ? 22 : 27 }
    private var headerHeight: CGFloat { compact ? 22 : 26 }

    var body: some View {
        GeometryReader { geo in
            if entry.console {
                ConsoleWidgetView(entry: entry, size: geo.size, family: family)
            } else {
                list(OutlineModel(entry: entry, rowsPerPage: max(1, Int((geo.size.height - headerHeight) / rowHeight))))
            }
        }
        // A small widget is one tap target: it opens the level shown in the app.
        .widgetURL(compact ? (OutlineModel(entry: entry, rowsPerPage: 1).level.map(WidgetLink.item) ?? WidgetLink.app) : nil)
    }

    private func list(_ m: OutlineModel) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            header(m).frame(height: headerHeight)
            if entry.snapshot == nil {
                emptyNote("Open Schrodinger once to show your outline here.")
            } else if m.rows.isEmpty {
                emptyNote(m.setup.view == .upcoming ? "No dated items." : m.setup.view == .quickNotes ? "No quick notes." : "Nothing here yet.")
            } else {
                ForEach(Array(m.rows.enumerated()), id: \.element.id) { i, row in
                    OutlineRowView(row: row, model: m, compact: compact, index: i).frame(height: rowHeight)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func emptyNote(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(.secondary).padding(.top, 4)
    }

    @ViewBuilder private func header(_ m: OutlineModel) -> some View {
        WidgetHeader(model: m, compact: compact, console: false)
    }
}

/// The top line: back, the level's title (opens it in the app), the count, the page arrows, and +.
struct WidgetHeader: View {
    let model: OutlineModel
    let compact: Bool
    let console: Bool

    var body: some View {
        let m = model
        HStack(spacing: compact ? 4 : 8) {
            if let back = m.back {
                Button(intent: ZoomWidgetIntent(setup: m.setup.key, target: back)) {
                    Image(systemName: "chevron.left").font(.caption.weight(.bold)).frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
                .foregroundStyle(console ? AnyShapeStyle(consoleAccent(m.s)) : AnyShapeStyle(.secondary))
            }
            if compact {
                titleText(m.title).font(titleFont(.caption)).lineLimit(1)
            } else {
                Link(destination: m.level.map(WidgetLink.item) ?? WidgetLink.app) {
                    titleText(m.title).font(titleFont(.subheadline)).lineLimit(1)
                }
                let c = m.counts
                if c.all > 0 {
                    Text(m.setup.showDone ? "\(c.all - c.open)/\(c.all)" : "\(c.open)")
                        .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            if console {
                // The Console's rail: a bar in the first level color, running to the controls.
                Capsule().fill(consoleAccent(m.s)).frame(height: compact ? 4 : 6).frame(maxWidth: .infinity)
            } else {
                Spacer(minLength: 0)
            }
            if m.pageCount > 1 {
                pageButton("chevron.up", m, -1, enabled: m.page > 0)
                if !compact { Text("\(m.page + 1)/\(m.pageCount)").font(.caption2.monospacedDigit()).foregroundStyle(.secondary) }
                pageButton("chevron.down", m, 1, enabled: m.page < m.pageCount - 1)
            }
            if !compact {
                Link(destination: WidgetLink.newNote) {
                    Image(systemName: "plus").font(.caption.weight(.bold))
                        .foregroundStyle(console ? Color.black : Color.accentColor)
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(console ? consoleAccent(m.s) : Color.accentColor.opacity(0.18)))
                }
            }
        }
    }

    private func titleText(_ t: String) -> Text { Text(console ? t.uppercased() : t) }
    private func titleFont(_ style: Font.TextStyle) -> Font {
        console ? .system(style, design: .default, weight: .heavy).width(.condensed) : .system(style, weight: .bold)
    }

    private func pageButton(_ icon: String, _ m: OutlineModel, _ delta: Int, enabled: Bool) -> some View {
        Button(intent: PageWidgetIntent(setup: m.setup.key, delta: delta)) {
            Image(systemName: icon).font(.caption.weight(.bold)).frame(width: 22, height: 22)
        }
        .buttonStyle(.plain)
        .foregroundStyle(enabled ? Color.primary : Color.secondary.opacity(0.4))
        .disabled(!enabled)
    }
}

/// One item: its mark (tap: check off), its text (tap: open in the app), its date, and a chevron into its children.
struct OutlineRowView: View {
    let row: WidgetSnapshot.Row
    let model: OutlineModel
    let compact: Bool
    /// Its place in the list on screen (the widget's own Colors give each row a different color).
    var index = 0

    private var item: WidgetItem { row.item }

    var body: some View {
        HStack(spacing: compact ? 4 : 6) {
            if row.indent > 0 { Color.clear.frame(width: CGFloat(row.indent) * (compact ? 8 : 14), height: 1) }
            Button(intent: ToggleItemDoneIntent(itemID: item.id, done: !item.isDone)) {
                WidgetMark(item: item, color: model.color(for: row, at: index), compact: compact)
            }
            .buttonStyle(.plain)
            if compact {
                rowText
            } else {
                Link(destination: WidgetLink.item(item.id)) { rowText }
            }
            Spacer(minLength: 0)
            if model.setup.view == .outline && item.childCount > 0 && !compact {
                Button(intent: ZoomWidgetIntent(setup: model.setup.key, target: item.id)) {
                    Image(systemName: "chevron.right").font(.caption2.weight(.bold)).frame(width: 22, height: 20)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }
        }
        .frame(minHeight: compact ? 20 : 24)
    }

    private var rowText: some View {
        HStack(spacing: 4) {
            Text(item.title.isEmpty ? "Untitled" : item.title)
                .font(compact ? .caption : (row.indent == 0 ? .subheadline : .footnote))
                .fontWeight(row.indent == 0 && model.setup.view == .outline ? .medium : .regular)
                .strikethrough(item.isDone)
                .foregroundStyle(item.isDone ? Color.secondary : Color.primary)
                .lineLimit(1)
            if !compact {
                if item.hasNotes { Image(systemName: "text.alignleft").font(.system(size: 9)).foregroundStyle(.tertiary) }
                if item.attachmentCount > 0 { Image(systemName: "paperclip").font(.system(size: 9)).foregroundStyle(.tertiary) }
                if let due = item.due { DueLabel(due: due, done: item.isDone) }
            }
        }
    }
}

/// The item's mark, as in the app: an oval in its level's color, pale when no status is set, faded with a check when
/// done, holding the count of its children.
struct WidgetMark: View {
    let item: WidgetItem
    let color: Color
    let compact: Bool
    var body: some View {
        let strength: Double = item.isDone ? 0.35 : item.state == "none" ? 0.55 : 1
        ZStack {
            Capsule().fill(color.opacity(strength))
            if item.state == "blocked" { Capsule().strokeBorder(Color.primary.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [2, 2])) }
            if item.state == "review" { Capsule().strokeBorder(Color.primary.opacity(0.6), lineWidth: 1) }
            if item.isDone {
                Image(systemName: "checkmark").font(.system(size: compact ? 8 : 9, weight: .heavy)).foregroundStyle(.white)
            } else if item.childCount > 0 {
                Text(item.childCount > 999 ? "\(item.childCount / 1000)k" : "\(item.childCount)")
                    .font(.system(size: compact ? 8 : 9, weight: .bold).monospacedDigit())
                    .foregroundStyle(.white)
            }
        }
        .frame(width: compact ? 20 : 26, height: compact ? 13 : 15)
        .contentShape(Rectangle().inset(by: -6))
    }
}

struct DueLabel: View {
    let due: Date
    let done: Bool
    var body: some View {
        let cal = Calendar.current
        let overdue = !done && due < cal.startOfDay(for: Date())
        let text: String = cal.isDateInToday(due) ? "Today" : cal.isDateInTomorrow(due) ? "Tomorrow" : due.formatted(.dateTime.month(.abbreviated).day())
        Text(text)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(overdue ? Color.red : Color.secondary)
            .lineLimit(1)
            .fixedSize()
    }
}

/// The color of an outline level, from the app's color scheme ("" there: the text color).
func levelColor(_ level: Int, in s: WidgetSnapshot) -> Color {
    let c = s.levelColors
    guard !c.isEmpty else { return .accentColor }
    let hex = c[((level % c.count) + c.count) % c.count]
    guard hex.count == 6, let v = Int(hex, radix: 16) else { return .primary }
    return Color(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
}

extension WidgetSnapshot {
    /// What the widget gallery shows before the app has written anything.
    static var sample: WidgetSnapshot {
        let home = UUID(), work = UUID(), garden = UUID()
        func item(id: UUID = UUID(), _ title: String, _ parent: UUID?, children: Int = 0, state: String = "todo", due: Date? = nil) -> WidgetItem {
            WidgetItem(id: id, parent: parent, title: title, state: state, due: due, holder: "human", collapsed: false,
                       childCount: children, hasNotes: false, attachmentCount: 0)
        }
        return WidgetSnapshot(items: [
            item(id: home, "Home", nil, children: 2),
            item(id: garden, "Garden", home, children: 2),
            item("Plant the kalo", garden, due: Date()),
            item("Fix the fence", garden, state: "done"),
            item("Call the plumber", home),
            item(id: work, "Work", nil, children: 2),
            item("Draft the budget", work, due: Date().addingTimeInterval(86400)),
            item("Review the bill", work),
        ], levelColors: ["CC5803", "E3A72F", "7A8B3C", "2A7F86", "A63D40", "6F4E37"])
    }
}
