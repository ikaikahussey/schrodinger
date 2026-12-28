import SwiftUI
import WidgetKit
import AppIntents

// The Console Clock widget: the Console's look with the time and date across the top and the outline's top-level
// items as tiles below. The date opens the system's Calendar app at today (on a small widget, the whole widget does:
// a small widget is one tap target). A tile opens its item in the app; its corner circle checks it off.

struct ConsoleClockEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot?
    let setup: WidgetSetupValues
}

/// The widget's settings (touch and hold the widget ▸ Edit Widget).
struct ConsoleClockSetup: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Console Clock"
    static let description = IntentDescription("The time, the date, and the top of your outline, in the Console's look.")

    @Parameter(title: "Show completed items", default: false)
    var showDone: Bool
    @Parameter(title: "Colors", description: "A palette to hold on this widget. Empty: the same as the app.")
    var palette: WidgetPalette?

    init() {}
}

struct ConsoleClockProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> ConsoleClockEntry {
        ConsoleClockEntry(date: Date(), snapshot: WidgetSnapshot.sample, setup: WidgetSetupValues(look: .console))
    }
    func snapshot(for configuration: ConsoleClockSetup, in context: Context) async -> ConsoleClockEntry {
        entries(for: configuration, preview: context.isPreview, minutes: 1)[0]
    }
    func timeline(for configuration: ConsoleClockSetup, in context: Context) async -> Timeline<ConsoleClockEntry> {
        // One entry a minute for the next hour, so the clock turns over on the minute; then a fresh hour. The app asks
        // for a redraw whenever the outline changes.
        Timeline(entries: entries(for: configuration, preview: false, minutes: 60), policy: .atEnd)
    }
    private func entries(for configuration: ConsoleClockSetup, preview: Bool, minutes: Int) -> [ConsoleClockEntry] {
        let setup = WidgetSetupValues(view: .outline, start: nil, showDone: configuration.showDone, look: .console, colors: configuration.palette?.suite)
        var snap: WidgetSnapshot? = WidgetVault.snapshot() ?? (preview ? WidgetSnapshot.sample : nil)
        if let suite = setup.colors { snap?.use(suite) }
        return ConsoleClock.ticks(from: Date(), minutes: minutes).map { ConsoleClockEntry(date: $0, snapshot: snap, setup: setup) }
    }
}

struct ConsoleClockWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "ConsoleClockWidget", intent: ConsoleClockSetup.self, provider: ConsoleClockProvider()) { entry in
            ConsoleClockView(entry: entry)
                .modifier(WidgetBackdrop(snapshot: entry.snapshot))
        }
        .configurationDisplayName("Console Clock")
        .description("The time and date, and the top items of your outline. Tap the date to open Calendar.")
        .supportedFamilies(OutlineWidget.families)
    }
}

struct ConsoleClockView: View {
    let entry: ConsoleClockEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var scheme

    private var compact: Bool { family == .systemSmall }
    private var s: WidgetSnapshot { entry.snapshot ?? WidgetSnapshot() }
    private var page: WidgetPage { WidgetPage(s: s, dark: scheme == .dark) }
    /// The clock band's height: the time's size sets it.
    private var bandHeight: CGFloat {
        switch family {
        case .systemSmall: 50
        case .systemMedium: 56
        default: 72
        }
    }
    private var timeSize: CGFloat { compact ? 28 : family == .systemMedium ? 40 : 54 }
    /// Top-level tiles shown, by the room left under the clock.
    private func tileCount(_ area: CGSize) -> Int {
        compact ? 2 : max(2, min(24, Int((area.width * area.height) / 9_000)))
    }

    var body: some View {
        GeometryReader { geo in
            let area = CGSize(width: geo.size.width, height: max(0, geo.size.height - bandHeight - TileNest.gutter))
            let model = OutlineModel(entry: OutlineEntry(date: entry.date, snapshot: entry.snapshot, setup: entry.setup, place: WidgetPlace()),
                                     rowsPerPage: tileCount(area), flat: true)
            VStack(alignment: .leading, spacing: TileNest.gutter) {
                band.frame(height: bandHeight)
                if entry.snapshot == nil {
                    ConsoleNote(text: "Open Schrodinger's Tasks once to show your outline here.", page: page)
                } else if model.rows.isEmpty {
                    ConsoleNote(text: "Nothing here yet.", page: page)
                } else {
                    ConsoleTilesView(model: model, page: page, area: area, family: family, opensInWidget: false)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
        }
        // A small widget is one tap target: the date's, Calendar.
        .widgetURL(compact ? WidgetLink.calendar(entry.date) : nil)
    }

    /// The clock band: the time in the app's typeface, the number of open items, and the date (the link to Calendar)
    /// in a block of the text color, as the app's controls are.
    private var band: some View {
        let t = ConsoleClock.time(entry.date)
        return HStack(alignment: .center, spacing: compact ? 5 : 8) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(t.clock).font(timeFont.monospacedDigit())
                if let p = t.period { Text(p).font(.system(compact ? .caption2 : .caption, design: .default, weight: .heavy).width(.condensed)) }
            }
            .foregroundStyle(.primary)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .layoutPriority(1)
            Spacer(minLength: 0)
            if !compact, let n = openCount {
                Text("\(n) open").font(.system(.caption, design: .default, weight: .bold).width(.condensed).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
            dateBlock
        }
        .frame(maxHeight: .infinity)
    }
    /// The app's typeface at the band's own size, whatever the system's text size: the band has only so much room. A
    /// small widget has too little for most typefaces, so there the time is condensed.
    private var timeFont: Font {
        switch compact ? "condensed" : s.typeface {
        case nil: .system(size: timeSize, weight: .bold)
        case "rounded": .system(size: timeSize, weight: .bold, design: .rounded)
        case "condensed": .system(size: timeSize, weight: .bold).width(.condensed)
        case let name?: .custom(name, fixedSize: timeSize).weight(.bold)
        }
    }

    /// Open items at the top level.
    private var openCount: Int? {
        let top = s.children(of: nil).filter { !$0.isDone }.count
        return top > 0 ? top : nil
    }

    @ViewBuilder private var dateBlock: some View {
        let label = VStack(alignment: .trailing, spacing: 0) {
            Text(compact ? String(ConsoleClock.weekday(entry.date).prefix(3)) : ConsoleClock.weekday(entry.date))
                .font(.system(compact ? .caption2 : .caption, design: .default, weight: .heavy).width(.condensed))
            Text(ConsoleClock.day(entry.date, year: !compact))
                .font(.system(compact ? .caption2 : .subheadline, design: .default, weight: .heavy).width(.condensed).monospacedDigit())
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .foregroundStyle(page.canvas)
        .padding(.horizontal, compact ? 6 : 10)
        .frame(maxHeight: .infinity)
        .background(.primary, in: RoundedRectangle(cornerRadius: compact ? 10 : 14, style: .continuous))
        .fixedSize(horizontal: true, vertical: false)
        if compact {
            label
        } else {
            Link(destination: WidgetLink.calendar(entry.date)) { label }
        }
    }
}
