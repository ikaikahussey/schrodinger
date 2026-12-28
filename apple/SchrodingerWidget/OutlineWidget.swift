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
        // The widget's own Colors replace the app's.
        if let suite = setup.colors { snap?.use(suite) }
        return OutlineEntry(date: Date(), snapshot: snap, setup: setup, place: WidgetVault.place(for: setup.key))
    }
}

struct OutlineWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "OutlineWidget", intent: OutlineWidgetSetup.self, provider: OutlineProvider()) { entry in
            OutlineWidgetView(entry: entry)
                .modifier(WidgetBackdrop(snapshot: entry.snapshot, layers: OutlineModel(entry: entry, rowsPerPage: 1).layers))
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
    let s: WidgetSnapshot
    let tree: WidgetTree

    init(entry: OutlineEntry, rowsPerPage: Int, flat: Bool = false) {
        self.entry = entry
        self.rowsPerPage = rowsPerPage
        self.flat = flat
        s = entry.snapshot ?? WidgetSnapshot()
        tree = WidgetTree(s)
    }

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
    /// The items above the one shown, outermost first, not above the start: the path's steps.
    var steps: [WidgetItem] {
        guard let level, level != start else { return [] }
        let above = Array(tree.path(to: level).dropLast())
        return start.map { id in Array(above.drop { $0.id != id }) } ?? above
    }
    /// The colors of the page inside the item shown: its own over those of the items above it, as the tiles were laid
    /// over one another on the way in.
    var layers: [Color] { tree.path(to: level).map { tileColor($0, in: tree) } }
    /// The title card's text; nil at the top of the outline, where the app has none.
    var title: String? {
        switch setup.view {
        case .outline: level.flatMap { tree.item($0)?.title }.map { $0.isEmpty ? "Untitled" : $0 }
        case .upcoming: "Dated"
        case .quickNotes: "Quick notes"
        }
    }
    /// An item's color in the list, as the app's outline: by level, unless one was picked for it.
    func listColor(for row: WidgetSnapshot.Row) -> Color { paletteColor(tree.listIndex(of: row.item, level: row.level), in: s) }
    /// Open items in the list, and all of them.
    var counts: (open: Int, all: Int) { let r = allRows; return (r.filter { !$0.item.isDone }.count, r.count) }
}

struct OutlineWidgetView: View {
    let entry: OutlineEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var scheme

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
        let page = WidgetPage(s: m.s, dark: scheme == .dark, layers: m.layers)
        return VStack(alignment: .leading, spacing: 0) {
            WidgetHeader(model: m, page: page, family: family, height: headerHeight - 4).frame(height: headerHeight, alignment: .top)
            Group {
                if entry.snapshot == nil {
                    emptyNote("Open Schrodinger's Tasks once to show your outline here.")
                } else if m.rows.isEmpty {
                    if let level = m.level { EmptyCursor(item: level, linked: !compact) }
                    else { emptyNote(m.setup.view == .upcoming ? "No dated items." : m.setup.view == .quickNotes ? "No quick notes." : "Nothing here yet.") }
                } else {
                    ForEach(m.rows) { row in OutlineRowView(row: row, model: m, compact: compact).frame(height: rowHeight) }
                }
            }
            // Inside an item the rows are on its color: their text is light or dark by that, not by the system.
            .environment(\.colorScheme, page.layers.isEmpty ? scheme : page.isDeep(page.color) ? .dark : .light)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func emptyNote(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(.secondary).padding(.top, 4)
    }
}

/// One item: its mark (with a check box on a to-do; tap: check off), its text (tap: open in the app), its date, and a chevron into its children.
struct OutlineRowView: View {
    let row: WidgetSnapshot.Row
    let model: OutlineModel
    let compact: Bool

    private var item: WidgetItem { row.item }

    var body: some View {
        HStack(spacing: compact ? 4 : 6) {
            if row.indent > 0 { Color.clear.frame(width: CGFloat(row.indent) * (compact ? 8 : 14), height: 1) }
            // A to-do's mark is its check box; any other item's mark opens the item, as its text does.
            if item.isTodo {
                Button(intent: ToggleItemDoneIntent(itemID: item.id, done: !item.isDone)) { mark }
                    .buttonStyle(.plain)
                    .accessibilityLabel(item.isDone ? "Done" : "Not done")
            } else if compact {
                mark
            } else {
                Link(destination: WidgetLink.item(item.id)) { mark }
            }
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

    private var mark: some View { WidgetMark(item: item, color: model.listColor(for: row), compact: compact) }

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

/// The item's mark, as in the app: an oval in its level's color, pale when no status is set, faded when done, holding a
/// to-do's check box at its left end and the count of its children.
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
            HStack(spacing: 2) {
                if item.isTodo {
                    Image(systemName: item.isDone ? "checkmark.square.fill" : "square").font(.system(size: compact ? 8 : 10, weight: .heavy))
                }
                if item.childCount > 0 && !(compact && item.isTodo) {
                    Text(item.childCount > 999 ? "\(item.childCount / 1000)k" : "\(item.childCount)")
                        .font(.system(size: compact ? 8 : 9, weight: .bold).monospacedDigit())
                        .lineLimit(1).minimumScaleFactor(0.6)
                }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 2)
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
