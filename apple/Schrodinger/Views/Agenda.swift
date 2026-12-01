import SwiftUI
import SwiftData

// Calendaring: an item is calendared when it has a date (the calendar button in its field). Calendared items are
// listed in a box at the bottom of the outline, and mirrored to a calendar if one is chosen in Settings.

/// The box at the bottom of the outline: calendared items, soonest first. Tap one to go to it. Dragging its header
/// down pushes the box off the bottom of the screen, where `AgendaTab` stands in for it; swiping it up opens the
/// full view: every calendared item, by day (`AgendaFullView`). On iOS a grip of two ridges at the top of the box
/// says so; on the Mac two chevron buttons do the same.
struct RidgedGrip: View {
    var body: some View {
        VStack(spacing: 3) {
            Capsule().frame(width: 36, height: 2)
            Capsule().frame(width: 36, height: 2)
        }
        .foregroundStyle(Color.ink.opacity(0.35))
        .frame(maxWidth: .infinity)
        .padding(.top, 7).padding(.bottom, 2)
        .accessibilityHidden(true)
    }
}

/// The calendar box (see `RidgedGrip` above for how it opens and hides).
struct AgendaBox: View {
    let items: [Node]
    let onOpen: (UUID) -> Void
    let onPush: () -> Void
    var onExpand: () -> Void = {}
    private let rowHeight: CGFloat = 30
    /// How far the box has been dragged: down (positive) toward off screen, or up (negative, a short way) toward
    /// the full view.
    @GestureState private var pull: CGFloat = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(spacing: 0) {
                #if os(iOS)
                // The grip: swipe up on it (or anywhere on this header) for the full view, down to hide the box.
                // (The box is padded 14 on the left and 4 on the right: the 10 here puts the grip in its middle.)
                RidgedGrip().padding(.trailing, 10)
                #endif
                HStack(spacing: 6) {
                    Image(systemName: "calendar").font(.system(size: 11, weight: .semibold))
                    Text("CALENDAR").font(PanelPalette.label(.caption2))
                    Text("\(items.count)").font(PanelPalette.label(.caption2)).opacity(0.6)
                    Spacer(minLength: 0)
                    #if os(macOS)
                    FieldIcon(systemImage: "chevron.up", width: 34, action: onExpand).help("Open the full calendar view").accessibilityLabel("Open full calendar view")
                    FieldIcon(systemImage: "chevron.down", width: 34, action: onPush).help("Push off screen").accessibilityLabel("Hide calendar box")
                    #endif
                }
                #if os(iOS)
                .frame(minHeight: 24)
                #endif
            }
            #if os(iOS)
            // No buttons on iOS: VoiceOver gets the two swipes as actions.
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Calendar, \(items.count)")
            .accessibilityHint("Swipe up for the full view, down to hide")
            .accessibilityAction(named: "Open full calendar view", onExpand)
            .accessibilityAction(named: "Hide calendar box", onPush)
            #endif
            .foregroundStyle(Color.ink.opacity(0.55))
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 6)
                // Down: the box follows the finger. Up: it gives a little (it is about to open in full).
                .updating($pull) { v, s, _ in let h = v.translation.height; s = h < 0 ? max(-18, h * 0.35) : h }
                .onEnded { v in
                    switch AgendaBox.swipe(dy: v.translation.height, predicted: v.predictedEndTranslation.height) {
                    case .push: onPush()
                    case .expand: onExpand()
                    case .none: break
                    }
                })
            // Up to three rows show; more scroll.
            ScrollView {
                VStack(spacing: 0) { ForEach(items) { row($0) } }
            }
            .frame(height: CGFloat(min(items.count, 3)) * rowHeight)
        }
        .padding(.leading, 14).padding(.trailing, 4).padding(.bottom, 8)
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: 16).fill(Color.canvas)
                RoundedRectangle(cornerRadius: 16).fill(PanelPalette.field)
            }
            .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
        }
        .padding(.horizontal, 12).padding(.bottom, 8)
        .offset(y: pull)
        .animation(.snappy(duration: 0.22), value: pull == 0)
    }

    enum Swipe { case push, expand }
    /// What a drag on the header means when it ends: far enough (or fast enough) down pushes the box off screen; up
    /// opens the full view.
    nonisolated static func swipe(dy: CGFloat, predicted: CGFloat) -> Swipe? {
        if dy > 30 || predicted > 120 { return .push }
        if dy < -24 || predicted < -100 { return .expand }
        return nil
    }

    @ViewBuilder private func row(_ n: Node) -> some View {
        // Reading a deleted model traps; the box can render once more after an item is deleted.
        if n.isDeleted || n.modelContext == nil || n.due == nil { EmptyView() } else {
            let due = n.due!
            let late = due < (due.hasTime ? Date() : Calendar.current.startOfDay(for: Date()))
            Button { onOpen(n.id) } label: {
                HStack(spacing: 10) {
                    Text(due.agendaLabel).font(Appearance.shared.font.font(.caption, weight: .semibold))
                        .foregroundStyle(late ? Color.red : Color.ink.opacity(0.6))
                        .frame(width: 84, alignment: .leading).lineLimit(1).minimumScaleFactor(0.8)
                    Text(n.title.isEmpty ? "New item" : n.title).font(Appearance.shared.font.font(.footnote))
                        .foregroundStyle(Color.ink).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .frame(height: rowHeight)
                .padding(.trailing, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
}

/// The calendar box opened in full: every calendared item, soonest first, under a heading for each day. Tap one to go
/// to it. A sheet over the outline; swipe it down (or Done) to close.
struct AgendaFullView: View {
    let items: [Node]
    let onOpen: (UUID) -> Void
    @Environment(\.dismiss) private var dismiss

    struct Day: Identifiable { let id: Date; var items: [Node] }
    /// The items by calendar day, earliest day first, each day's items soonest first. Items with no date are left out.
    static func days(_ items: [Node], calendar: Calendar = .current) -> [Day] {
        var out: [Day] = []
        let dated = items.compactMap { n in n.due.map { (n, $0) } }.sorted { $0.1 < $1.1 }
        for (n, due) in dated {
            let day = calendar.startOfDay(for: due)
            if let last = out.indices.last, out[last].id == day { out[last].items.append(n) } else { out.append(Day(id: day, items: [n])) }
        }
        return out
    }
    /// A day's heading: "Today", "Tomorrow", "Yesterday", or the weekday and date.
    static func title(_ day: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let n = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: day)).day ?? 0
        let date = day.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
        switch n { case 0: return "Today \u{00B7} " + date; case 1: return "Tomorrow \u{00B7} " + date; case -1: return "Yesterday \u{00B7} " + date; default: return date }
    }

    /// In a window of its own (the Mac): just the list, which fills the window. Otherwise a sheet with a title and Done.
    var windowed = false

    var body: some View {
        if windowed {
            list
        } else {
            NavigationStack {
                list
                    .navigationTitle("Calendar")
                    #if os(iOS)
                    .navigationBarTitleDisplayMode(.inline)
                    #endif
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.fontWeight(.semibold) } }
            }
            .font(Appearance.shared.font.font(.body))
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
            #if os(macOS)
            .frame(minWidth: 420, idealWidth: 520, minHeight: 420, idealHeight: 600)
            #endif
        }
    }

    private var list: some View {
        // Reading a deleted model traps; the view can render once more after an item is deleted.
        let live = items.filter { !$0.isDeleted && $0.modelContext != nil }
        let today = Calendar.current.startOfDay(for: Date())
        return List {
            if live.isEmpty { Text("Nothing is on the calendar.").foregroundStyle(.secondary) }
            ForEach(AgendaFullView.days(live)) { d in
                Section {
                    ForEach(d.items) { n in row(n) }
                } header: {
                    Text(AgendaFullView.title(d.id)).foregroundStyle(d.id < today ? Color.red : Color.secondary)
                }
            }
        }
    }

    @ViewBuilder private func row(_ n: Node) -> some View {
        if let due = n.due {
            let late = due < (due.hasTime ? Date() : Calendar.current.startOfDay(for: Date()))
            Button { onOpen(n.id) } label: {
                HStack(spacing: 10) {
                    Text(due.hasTime ? due.formatted(date: .omitted, time: .shortened) : "All day")
                        .font(Appearance.shared.font.font(.caption, weight: .semibold))
                        .foregroundStyle(late ? Color.red : Color.ink.opacity(0.6))
                        .frame(width: 72, alignment: .leading).lineLimit(1).minimumScaleFactor(0.8)
                    Text(n.title.isEmpty ? "New item" : n.title).font(Appearance.shared.font.font(.body))
                        .foregroundStyle(Color.ink).lineLimit(2)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel((n.title.isEmpty ? "New item" : n.title) + ", " + due.agendaLabel)
        }
    }
}

#if os(macOS)
/// The Mac's calendar window: the full calendar view in a standard window of its own, which can be resized, zoomed
/// (green button) and put in full screen, and stays open beside the outline. Opened from the calendar box's up
/// chevron (or a swipe up on its header), and listed in the Window menu. Choosing an item shows it in the outline.
struct AgendaWindow: View {
    static let id = "calendar"
    @Query private var all: [Node]

    var body: some View {
        // The same items as the calendar box: dated and not done.
        let items = all.filter { !$0.isDeleted && $0.due != nil && $0.state != .done }
        AgendaFullView(items: items, onOpen: { id in
            ReminderRouter.shared.openID = id   // the outline opens the item (as for a tapped notification)
            NSApp.windows.first { $0.isVisible && $0.title == "Schrodinger" }?.makeKeyAndOrderFront(nil)
        }, windowed: true)
        .font(Appearance.shared.font.font(.body))
        .frame(minWidth: 300, minHeight: 240)
        .navigationTitle("Calendar")
    }
}
#endif

/// What is left on screen once the calendar box has been pushed off: a small tab at the bottom edge with the number
/// of calendared items. Tap it, or drag it up, to bring the box back.
struct AgendaTab: View {
    let count: Int
    let onPull: () -> Void

    var body: some View {
        Button(action: onPull) {
            HStack(spacing: 5) {
                Image(systemName: "calendar").font(.system(size: 11, weight: .semibold))
                Text("\(count)").font(PanelPalette.label(.caption2))
                Image(systemName: "chevron.up").font(.system(size: 9, weight: .bold)).opacity(0.6)
            }
            .foregroundStyle(Color.ink.opacity(0.6))
            .padding(.horizontal, 12).frame(height: 30)
            .background {
                ZStack { Capsule().fill(Color.canvas); Capsule().fill(PanelPalette.field) }
                    .shadow(color: .black.opacity(0.12), radius: 4, y: 1)
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .simultaneousGesture(DragGesture(minimumDistance: 6).onEnded { v in if v.translation.height < -12 { onPull() } })
        .padding(.leading, 12).padding(.bottom, 8)
        .help("Show calendared items").accessibilityLabel("Show calendared items, \(count)")
    }
}

/// Pick the item's date, and a time if it has one. "Remove Date" (shown when the item has one) clears it and takes the
/// item off the calendar.
struct DateSheet: View {
    let onSet: (Date?) -> Void
    private let had: Bool
    @State private var day: Date
    @State private var timed: Bool
    @Environment(\.dismiss) private var dismiss

    init(date: Date?, onSet: @escaping (Date?) -> Void) {
        self.onSet = onSet
        had = date != nil
        _day = State(initialValue: date ?? Calendar.current.startOfDay(for: Date()))
        _timed = State(initialValue: date?.hasTime ?? false)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 4) {
                DatePicker("Date", selection: $day, displayedComponents: .date).datePickerStyle(.graphical)
                Toggle("Time", isOn: $timed.animation(.snappy(duration: 0.2)))
                if timed { DatePicker("At", selection: $day, displayedComponents: .hourAndMinute) }
                if had {
                    Button(role: .destructive) { onSet(nil); dismiss() } label: {
                        Label("Remove Date", systemImage: "calendar.badge.minus").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .padding(.top, 12)
                    .accessibilityHint("Clears the item's date")
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { onSet(timed ? day : Calendar.current.startOfDay(for: day)); dismiss() }.fontWeight(.semibold)
                }
            }
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
        }
        .presentationDetents([.fraction(0.7), .large])
        #if os(macOS)
        .frame(minWidth: 340, minHeight: 420)
        #endif
    }
}
