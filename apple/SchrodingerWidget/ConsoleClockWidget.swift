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
    @Parameter(title: "Colors", default: .app)
    var colors: WidgetColors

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
        let setup = WidgetSetupValues(view: .outline, start: nil, showDone: configuration.showDone, look: .console, colors: configuration.colors)
        var snap: WidgetSnapshot? = WidgetVault.snapshot() ?? (preview ? WidgetSnapshot.sample : nil)
        if let levels = setup.colors.levels { snap?.levelColors = levels }
        return ConsoleClock.ticks(from: Date(), minutes: minutes).map { ConsoleClockEntry(date: $0, snapshot: snap, setup: setup) }
    }
}

struct ConsoleClockWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "ConsoleClockWidget", intent: ConsoleClockSetup.self, provider: ConsoleClockProvider()) { entry in
            ConsoleClockView(entry: entry)
                .modifier(DarkIf(on: entry.setup.colors == .app || entry.setup.colors.dark, background: entry.setup.colors.background))
        }
        .configurationDisplayName("Console Clock")
        .description("The time and date, and the top items of your outline. Tap the date to open Calendar.")
        .supportedFamilies(OutlineWidget.families)
    }
}

struct ConsoleClockView: View {
    let entry: ConsoleClockEntry
    @Environment(\.widgetFamily) private var family

    private var compact: Bool { family == .systemSmall }
    private var s: WidgetSnapshot { entry.snapshot ?? WidgetSnapshot() }
    private var accent: Color { consoleAccent(s) }
    /// The clock band's height: the time's size sets it.
    private var bandHeight: CGFloat {
        switch family {
        case .systemSmall: 50
        case .systemMedium: 56
        default: 72
        }
    }
    private var timeSize: CGFloat { compact ? 34 : family == .systemMedium ? 40 : 54 }
    /// Top-level tiles shown, by the room left under the clock.
    private func tileCount(_ area: CGSize) -> Int {
        compact ? 2 : max(2, min(24, Int((area.width * area.height) / 9_000)))
    }
    private var gap: CGFloat { ["rectangle", "tessellation"].contains(s.tileShape ?? "") ? 2 : TileNest.gutter }

    var body: some View {
        GeometryReader { geo in
            let area = CGSize(width: geo.size.width, height: max(0, geo.size.height - bandHeight - gap))
            let model = OutlineModel(entry: OutlineEntry(date: entry.date, snapshot: entry.snapshot, setup: entry.setup, place: WidgetPlace()),
                                     rowsPerPage: tileCount(area), flat: true)
            VStack(alignment: .leading, spacing: gap) {
                band.frame(height: bandHeight)
                if entry.snapshot == nil {
                    note("OPEN SCHRODINGER ONCE TO SHOW YOUR OUTLINE HERE")
                } else if model.rows.isEmpty {
                    note("NOTHING HERE")
                } else {
                    ConsoleTilesView(model: model, area: area, gap: gap, compact: compact, opensInWidget: false)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
        }
        // A small widget is one tap target: the date's, Calendar.
        .widgetURL(compact ? WidgetLink.calendar(entry.date) : nil)
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.system(.caption, design: .default, weight: .heavy).width(.condensed)).foregroundStyle(accent)
    }

    /// The clock band, as a Console panel: an accent elbow at the left, the time, the rail, and the date in an accent
    /// block (the link to Calendar).
    private var band: some View {
        let t = ConsoleClock.time(entry.date)
        return HStack(alignment: .center, spacing: compact ? 5 : 8) {
            UnevenRoundedRectangle(topLeadingRadius: compact ? 10 : 14, bottomLeadingRadius: compact ? 10 : 14,
                                   bottomTrailingRadius: 2, topTrailingRadius: 2, style: .continuous)
                .fill(accent)
                .frame(width: compact ? 8 : 14)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(t.clock)
                    .font(.system(size: timeSize, weight: .heavy).width(.condensed).monospacedDigit())
                    .foregroundStyle(.primary)
                if let p = t.period {
                    Text(p).font(.system(compact ? .caption2 : .caption, design: .default, weight: .heavy).width(.condensed))
                        .foregroundStyle(accent)
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .layoutPriority(1)
            if compact {
                Spacer(minLength: 0)
            } else {
                Capsule().fill(accent.opacity(0.55)).frame(height: 6).frame(maxWidth: .infinity)
                if let n = openCount {
                    Text("\(n) OPEN").font(.system(.caption2, design: .default, weight: .heavy).width(.condensed).monospacedDigit())
                        .foregroundStyle(accent)
                        .fixedSize()
                }
            }
            dateBlock
        }
        .frame(maxHeight: .infinity)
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
            Text(ConsoleClock.day(entry.date))
                .font(.system(compact ? .caption2 : .subheadline, design: .default, weight: .heavy).width(.condensed).monospacedDigit())
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .foregroundStyle(inkColor(on: accent))
        .padding(.horizontal, compact ? 6 : 10)
        .frame(maxHeight: .infinity)
        .background(UnevenRoundedRectangle(topLeadingRadius: 2, bottomLeadingRadius: 2,
                                           bottomTrailingRadius: compact ? 10 : 14, topTrailingRadius: compact ? 10 : 14,
                                           style: .continuous).fill(accent))
        .fixedSize(horizontal: true, vertical: false)
        if compact {
            label
        } else {
            Link(destination: WidgetLink.calendar(entry.date)) { label }
        }
    }
}
