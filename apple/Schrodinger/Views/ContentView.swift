import SwiftUI
import SwiftData
#if canImport(CoreSpotlight)
import CoreSpotlight
#endif
#if canImport(UIKit)
import UIKit
#endif

enum Panel: String, CaseIterable, Identifiable {
    case outline, batch, inbox, results, people, calendar, digest, activity, settings
    var id: String { rawValue }
    var label: String { rawValue.capitalized }
    // The outline is the app; the others open as a sheet over it (from the header's menu: Inbox, and Settings on
    // iPhone/iPad). Batch, Calendar, Digest and Activity are kept in code but not reachable from the menu.
    var icon: String {
        switch self {
        case .outline: "list.bullet.indent"; case .batch: "square.stack.3d.up"
        case .inbox: "tray"; case .results: "sparkles"; case .people: "person.2"; case .calendar: "calendar"; case .digest: "doc.text"; case .activity: "clock"; case .settings: "gear"
        }
    }
}

@MainActor
@Observable
final class Selection {
    var nodeID: UUID? = nil
    var panel: Panel = .outline
    /// Item whose info (action strip + drafts, context, details) is open under its row in the outline.
    var infoID: UUID? = nil
    /// Set when another screen asks the outline to show an item: the outline expands its parents and scrolls to it.
    var revealID: UUID? = nil
    /// An item with children whose Delete was tapped: the outline asks whether its children go too.
    var deleteAskID: UUID? = nil
    /// Item whose AI result is shown over the whole window (see ResultViewer).
    var resultID: UUID? = nil
    /// Item a prompt is being applied to from outside its own row (a Console tile's menu): the outline shows the
    /// prompt sheet for it.
    var promptID: UUID? = nil
    /// Counts up each time the outline's OK is tapped: the open item's row then saves everything typed in it (its
    /// text and its notes, in that order) and closes. See `OutlineView.finishItem`.
    var saveRequest = 0
    /// Set when something outside the outline (the widget's +) asks for a new quick note: the outline makes one, opens
    /// it for typing (as its own + does) and clears this. Seen also when the app was launched by the request.
    var quickNoteRequested = false
    /// A person to show when the People sheet opens (a person's chip on an item was tapped). The sheet clears it.
    var personHandle: String? = nil
    /// Opens the People sheet at a person.
    func openPerson(_ handle: String) { personHandle = handle; panel = .people }
    /// Show an item from anywhere in the app: switch to the outline and open its info.
    func open(_ id: UUID) { panel = .outline; collectionTag = nil; nodeID = id; infoID = id; revealID = id }
    /// Set by a breadcrumb: the outline zooms into this item, so it is the top item on screen whatever was zoomed
    /// before (List or Console), with its Control Strip showing. The outline clears it.
    var zoomRequest: UUID? = nil
    /// Go to an item's place in the hierarchy, as a breadcrumb does: zoom into it .
    func goTo(_ id: UUID) { panel = .outline; collectionTag = nil; zoomRequest = id }
    /// Tag whose page (every item with it) is shown over the whole window (see CollectionPage).
    var collectionTag: String? = nil
    /// Goes where a tag's link leads: a hashtag's page, or the person (whose page in People lists their items).
    func openTag(_ tag: String) {
        resultID = nil
        if tag.hasPrefix("@") { collectionTag = nil; openPerson(String(tag.dropFirst())) }
        else { panel = .outline; collectionTag = tag }
    }
}

struct ContentView: View {
    @State private var sel = Selection()
    @State private var router = ReminderRouter.shared
    @Environment(\.scenePhase) private var scenePhase
    /// Why a file shared to the app could not be taken in (see SharedFiles).
    @State private var shareProblem: String? = nil

    var body: some View {
        // The same on every platform: no sidebar or tab bar, the outline is the app. Inbox (and, on iPhone/iPad,
        // Settings) open from the header's menu as a sheet; on the Mac, Settings is its own window (⌘,).
        NavigationStack { OutlineView(sel: sel) }
            #if os(iOS)
            .shakeToUndo()
            #endif
            // An AI result or a tag's page, full-window. The outline underneath takes no keys or taps meanwhile.
            .disabled(sel.resultID != nil || sel.collectionTag != nil)
            .overlay {
                if let id = sel.resultID { ResultViewer(nodeID: id, sel: sel).transition(.opacity) }
                else if let tag = sel.collectionTag { CollectionPage(tag: tag, sel: sel).transition(.opacity) }
            }
            .animation(.snappy(duration: 0.2), value: sel.resultID)
            .animation(.snappy(duration: 0.2), value: sel.collectionTag)
            .sheet(item: Binding(get: { sel.panel == .outline ? nil : sel.panel }, set: { sel.panel = $0 ?? .outline })) { p in
                NavigationStack {
                    panelView(p)
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { sel.panel = .outline }.fontWeight(.semibold) } }
                }
                #if os(macOS)
                .frame(minWidth: 520, idealWidth: 620, minHeight: 480, idealHeight: 640)
                #endif
                .environment(sel)
                .font(Appearance.shared.font.font(.body))
            }
        .environment(sel)
        .font(Appearance.shared.font.font(.body))
        // A tag in an item's text opens its page. A link in a woven piece that leads to an item (item:…) opens that item
        // in the outline. Other links open as usual.
        .environment(\.openURL, OpenURLAction { url in
            if let tag = TagLink.tag(of: url) { sel.openTag(tag); return .handled }
            guard WeaveLinks.ref(in: url) != nil else { return .systemAction }
            let ids = Store(AppData.container.mainContext).allNodes().map(\.id)
            if let id = WeaveLinks.target(of: url, among: ids) { sel.resultID = nil; sel.open(id) }
            return .handled
        })
        // A file shared to the app (iOS share sheet, Open in…; on the Mac, Open With or the Dock icon) becomes a
        // quick note with the file attached, and opens.
        .onOpenURL { url in
            if let tag = TagLink.tag(of: url) { sel.openTag(tag); return }
            // A tap on the widget: an item to show, or + for a new quick note.
            if let target = WidgetLink.target(of: url) {
                sel.resultID = nil; sel.collectionTag = nil
                switch target {
                case .item(let id): sel.open(id)
                case .newNote: sel.panel = .outline; sel.quickNoteRequested = true
                case .app: break
                case .calendar(let day):
                    // The Console Clock widget's date: on to the system's Calendar app at that day.
                    #if canImport(UIKit)
                    UIApplication.shared.open(WidgetLink.calendarApp(day))
                    #endif
                }
                return
            }
            guard SharedFiles.isIncomingFile(url) else { return }
            let store = Store(AppData.container.mainContext)
            let got = SharedFiles.receive(url, store: store)
            store.save()
            if let id = got.noteID { sel.open(id) } else if let p = got.problem { shareProblem = p }
        }
        #if os(macOS)
        // Files opened from Finder go to the window that is already open, not a new one.
        .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
        #endif
        .alert("Could not add the file", isPresented: Binding(get: { shareProblem != nil }, set: { if !$0 { shareProblem = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(shareProblem ?? "") }
        // A tapped notification opens its item.
        .onChange(of: router.openID, initial: true) { _, id in if let id { sel.open(id); router.openID = nil } }
        #if canImport(CoreSpotlight)
        // An item chosen in the system's search (Spotlight) opens in the outline.
        .onContinueUserActivity(CSSearchableItemActionType) { activity in if let id = SpotlightIndex.itemID(from: activity) { sel.open(id) } }
        #endif
        // Back in the foreground: time has passed, so the badge and the next notifications are brought up to date.
        .onChange(of: scenePhase) { _, p in
            if p == .active {
                Appearance.shared.refreshHearts()
                Appearance.shared.refreshDay()
                Task { await Appearance.shared.loadWebPalettes() }
            }
            if p == .active { Task { await Reminders.syncAll(container: AppData.container) } }
            // The widget: bring in what was checked off on it, and leave it showing the outline as it is now.
            if p == .active || p == .background { WidgetPublisher.applyPendingAndPublish() }
        }
        // No global Run button: an item is handed to the AI from its own row or field (see NodeRow).
    }

    @ViewBuilder
    private func panelView(_ p: Panel) -> some View {
        switch p {
        case .outline: OutlineView(sel: sel)
        case .batch: BatchView(sel: sel)
        case .inbox: InboxView(sel: sel)
        case .results: ResultsView(sel: sel)
        case .people: PeopleView(sel: sel)
        case .calendar: CalendarView(sel: sel)
        case .digest: DigestView(sel: sel)
        case .activity: ActivityView()
        case .settings: SettingsView()
        }
    }
}
