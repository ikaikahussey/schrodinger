import SwiftUI
import WidgetKit
import AppIntents

// The Lock Screen widget (and StandBy): what is next. The open dated items, soonest first; with none, the first open
// items of the outline. Tapping it opens the first one in the app.

struct NextUpEntry: TimelineEntry {
    let date: Date
    let rows: [WidgetSnapshot.Row]
    let openDated: Int
    let hasData: Bool
}

/// Next Up has nothing to set; an intent configuration still gives it the async provider.
struct NextUpSetup: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Next Up"
    static let description = IntentDescription("Your next dated items.")
    init() {}
}

struct NextUpProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> NextUpEntry { make(WidgetSnapshot.sample) }
    func snapshot(for configuration: NextUpSetup, in context: Context) async -> NextUpEntry {
        make(WidgetVault.snapshot() ?? (context.isPreview ? WidgetSnapshot.sample : nil))
    }
    func timeline(for configuration: NextUpSetup, in context: Context) async -> Timeline<NextUpEntry> {
        Timeline(entries: [make(WidgetVault.snapshot())], policy: .after(Date().addingTimeInterval(3600)))
    }
    private func make(_ s: WidgetSnapshot?) -> NextUpEntry {
        guard let s else { return NextUpEntry(date: Date(), rows: [], openDated: 0, hasData: false) }
        let dated = s.upcomingRows()
        let rows = dated.isEmpty ? s.outlineRows(root: nil, depth: 3, showDone: false).filter { $0.item.childCount == 0 } : dated
        return NextUpEntry(date: Date(), rows: Array(rows.prefix(3)), openDated: dated.count, hasData: true)
    }
}

struct NextUpWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "NextUpWidget", intent: NextUpSetup.self, provider: NextUpProvider()) { entry in
            NextUpView(entry: entry).containerBackground(.background, for: .widget)
        }
        .configurationDisplayName("Next Up")
        .description("Your next dated items.")
        .supportedFamilies([.accessoryRectangular, .accessoryInline, .accessoryCircular])
    }
}

struct NextUpView: View {
    let entry: NextUpEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        content.widgetURL(entry.rows.first.map { WidgetLink.item($0.item.id) } ?? WidgetLink.app)
    }

    @ViewBuilder private var content: some View {
        switch family {
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 0) {
                    Text("\(entry.openDated)").font(.title3.weight(.bold).monospacedDigit())
                    Image(systemName: "calendar").font(.caption2)
                }
            }
        case .accessoryInline:
            if let first = entry.rows.first {
                Text(first.item.title)
            } else {
                Text(entry.hasData ? "Nothing dated" : "Schrodinger's Tasks")
            }
        default:
            VStack(alignment: .leading, spacing: 1) {
                if entry.rows.isEmpty {
                    Text("Schrodinger's Tasks").font(.headline).lineLimit(1).minimumScaleFactor(0.7)
                    Text(entry.hasData ? "Nothing open." : "Open the app once.").font(.caption)
                } else {
                    ForEach(entry.rows) { r in
                        HStack(spacing: 4) {
                            if r.item.isTodo {
                                Button(intent: ToggleItemDoneIntent(itemID: r.item.id, done: true)) {
                                    Image(systemName: "square").font(.system(size: 11, weight: .bold)).contentShape(Rectangle().inset(by: -4))
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Check off")
                            } else {
                                Image(systemName: "circle.fill").font(.system(size: 4)).frame(width: 11)
                            }
                            Text(r.item.title.isEmpty ? "Untitled" : r.item.title).font(.caption).lineLimit(1)
                            Spacer(minLength: 0)
                            if let due = r.item.due { DueLabel(due: due, done: false) }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

@main
struct SchrodingerWidgets: WidgetBundle {
    var body: some Widget {
        OutlineWidget()
        ConsoleClockWidget()
        NextUpWidget()
    }
}
