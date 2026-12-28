import SwiftUI
import SwiftData
import PhotosUI
import UniformTypeIdentifiers

/// One continuous outline. Depth is shown by black bars at the left (one per level). The item's own bar carries
/// its status and who holds it; tapping the bars opens the item's menu. Everything else stays out of the
/// way of the text. Top-level items are projects. Tasks the AI recommends show as dimmed rows where they would go.
struct OutlineView: View {
    @Environment(\.modelContext) private var ctx
    @Bindable var sel: Selection
    @Query(sort: [SortDescriptor(\Node.position), SortDescriptor(\Node.createdAt)]) private var all: [Node]
    /// AI proposals waiting in the Inbox (shown as a count in the header menu).
    @Query(filter: #Predicate<Proposal> { $0.statusRaw == "open" }) private var openProposals: [Proposal]
    /// Photos and links on items, oldest first; grouped by item in `body`.
    @Query(sort: [SortDescriptor(\Attachment.createdAt)]) private var attachments: [Attachment]
    /// Workspace files; the saved views are the ones on their reserved shelf (see `SavedView`).
    @Query(sort: [SortDescriptor(\WorkspaceFile.path)]) private var workspaceFiles: [WorkspaceFile]
    /// Saved views: the name prompt is up; the name being typed; and the view being renamed (nil: saving a new one).
    @State private var namingView = false
    @State private var viewName = ""
    @State private var renamingView: SavedView? = nil
    @State private var filter: Filter = .all
    /// Show only items with this tag (nil: any).
    @State private var tagFilter: String? = nil
    /// History mode: the outline shows what changed lately, in place (added items marked, deleted items struck
    /// through where they were, with a button to bring each back). Off until chosen from the header menu.
    @State private var historyOn = false
    /// Console grid: each tile's place in the grid (for dragging tiles over one another).
    @State private var tileFrames: [UUID: CGRect] = [:]
    /// Console grid: how wide a level is drawn (an item's page, which sets how its items are arranged).
    @State private var consoleWidth: CGFloat = 340
    /// Console grid: how tall the page's visible part is (without the keyboard, see `PageHeight`), and how
    /// far down it the tiles start. The tiles fill what is between.
    @State private var viewHeight: CGFloat = 0
    @State private var consoleTop: CGFloat = 0
    /// Console grid: where the levels on screen are in the zoom that is running (ConsoleZoom.swift).
    @State private var camera = ConsoleCamera()
    /// Console grid: the tile being dragged to a new place, and the tile whose corner is being dragged.
    @State private var tileDrag: TileDragState? = nil
    /// Where the steps of the path are, and where the grid starts, both in `ConsolePath.space`: a tile can be dropped
    /// on a step.
    @State private var pathFrames: [PathDrop: CGRect] = [:]
    @State private var gridOrigin: CGPoint = .zero
    @State private var tileResize: TileResizeState? = nil
    /// The wait, while a dragged tile rests on another tile's edge, before the tiles make room.
    @State private var tileBesideWait: Task<Void, Never>? = nil
    /// The tile the pointer is over (its resize handle shows).
    @State private var hoveredTile: UUID? = nil
    /// When the last tile drag or resize ended: the tap and the page's swipe that the same drag made are ignored.
    @State private var tileGestureEnded = Date.distantPast
    /// The item the Move To sheet (the whole outline, pick a new place) is open for.
    @State private var moveSheetID: UUID? = nil
    @AppStorage("historyPeriod") private var historyPeriod: HistoryPeriod = .week
    /// Header search: words match an item's text; `#tag` words match its tags.
    @State private var search = ""
    @FocusState private var searchFocused: Bool
    /// The search field is out (the nav's magnifying glass was tapped). It stays out while it has focus or text.
    @State private var searchOpen = false
    /// Width of the system's strip down the right edge (a phone whose status and dock run down the side), 0 where
    /// there is none. The nav column sits in that strip, under the system's own elements.
    @State private var sideStrip: CGFloat = 0
    /// The on-screen keyboard is showing (iPhone/iPad).
    @State private var keyboardUp = false
    /// Import: the file picker is up; and what went wrong with the last import, if anything.
    @State private var importing = false
    @State private var exportingCSV = false
    @State private var importFailure: String?
    /// Outline files: the open panel is up; the save panel is up (see `OutlineFilePanels`).
    @State private var openingOutline = false
    @State private var savingOutline = false
    @FocusState private var focused: UUID?
    /// Row that should switch to its text field and take focus. Focus can't be set on a field that isn't on screen yet,
    /// so the row shows its field first, then claims focus (see NodeRow.claimEdit).
    @State private var editRequest: UUID?
    /// The new item being written, wherever it was started (see `newItem`). While it is open it is drawn over the
    /// outline, above the keyboard, so it is on screen however long the outline is. Closed, it takes its place.
    @State private var floatingID: UUID?
    /// The new item is still only a blinking oval: it has not been tapped or typed in yet, so its card and its
    /// controls are not shown.
    @State private var floatingBare = false
    @State private var drag = OutlineDrag()
    /// Where the outline is zoomed, kept while a search is on, to return to when it ends. Read `zoomID` for what is on screen.
    @State private var zoomPlace: UUID? = nil
    /// Item the outline is zoomed into (shown at the top with its children), or nil for the whole outline. A search or
    /// a filter always shows the whole outline, so its results are the same wherever it is started.
    private var zoomID: UUID? {
        get { Self.shownZoom(place: zoomPlace, limited: limited) }
        nonmutating set { zoomPlace = newValue }
    }
    nonisolated static func shownZoom(place: UUID?, limited: Bool) -> UUID? { limited ? nil : place }
    /// A search or a filter is on.
    private var limited: Bool { searching || filtering }
    /// Where the outline has been zoomed, for Back and Forward (ZoomHistory.swift).
    @State private var zoomHistory = ZoomHistory()
    /// How far a back swipe has gone (points to the right), for the arrow at the left edge. 0 when not swiping.
    @State private var backPull: CGFloat = 0
    /// Where the zoom animation grows from, and which way it runs. Read by the transition when it runs.
    @State private var balloon = ZoomBalloon()
    /// Every item's searchable text and tags, rebuilt whenever items change (see `body`). Search, filters and the
    /// counts in the search bar read it.
    @State private var searchIndex = SearchIndex()
    /// The calendar box is open in full (swiped up): every calendared item, by day, in a sheet (iPhone/iPad).
    @State private var agendaFull = false
    #if os(macOS)
    @Environment(\.openWindow) private var openWindow
    #endif
    /// The app's own light or dark appearance (`pageScheme` is the one for an item's screen).
    @Environment(\.colorScheme) private var appScheme
    /// The full calendar view: on the Mac a window of its own, which can be resized and expanded; elsewhere a sheet.
    private func openAgenda() {
        #if os(macOS)
        openWindow(id: AgendaWindow.id)
        #else
        agendaFull = true
        #endif
    }
    /// The nav can no longer be put away (there is no bottom bar or grip); kept for `showsNav`.
    private let bottomBarHidden = false
    /// Which of the nav's boxes (calendar, results to review, flagged items) is open beside it, if any.
    @State private var navBox: NavBox? = nil
    enum NavBox: Hashable { case calendar, review, flagged }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Xylophone mode (long press the hide/show-all button): the outline holds still, its text goes away and each
    /// item's oval becomes a key of a keyboard laid on its side; touching or running a finger across the keys plays them.
    @State private var harp = false
    /// The keys are laid out as the keyboard (false: each sits on its item's oval). Animated, so the ovals travel
    /// between the outline and the keyboard.
    @State private var harpOpen = false
    /// How far the outline was scrolled when the mode was entered: the keyboard starts at the top of what is on screen.
    @State private var harpTop: CGFloat = 0
    /// Counts mode changes, so a delayed step of an earlier change does not run after a later one.
    @State private var harpGen = 0
    @State private var harpLast: CGPoint? = nil
    @State private var harpLastKey: UUID? = nil
    @State private var plucked: UUID? = nil
    @State private var plucks = 0

    enum Filter: String, CaseIterable, Identifiable { case all, mine, ai, review, blocked, week, done; var id: String { rawValue }
        var label: String { switch self { case .all: "All"; case .mine: "Mine"; case .ai: "AI"; case .review: "Review"; case .blocked: "Blocked"; case .week: "This week"; case .done: "Done" } }
        /// The filter's glyph: the same one the item's own controls use for that holder, status or date.
        var icon: String {
            switch self {
            case .all: "circle.grid.2x2"
            case .mine: Assignee.human.icon
            case .ai: Assignee.ai.icon
            case .review: TaskState.review.icon
            case .blocked: TaskState.blocked.icon
            case .week: MarkIndicator.date.symbol
            case .done: TaskState.done.icon
            }
        }
        /// Whether the filter shows this item. `.all` shows everything. The one definition, used for the outline
        /// and for the counts in the search bar.
        func includes(_ n: Node, now: Date = Date()) -> Bool {
            switch self {
            case .all: true
            case .mine: (n.assignee == .human || n.isYourTurn) && n.state != .done
            case .ai: (n.assignee == .ai || (n.assignee == .shared && n.aiStatus == .pending)) && n.state != .done && n.state != .review
            // One meaning everywhere (this filter, the box at the bottom, the item's Approve): the AI has returned
            // its result and the owner has not approved it yet. A shared item at "your turn" is under Mine.
            case .review: n.state == .review
            case .blocked: n.state == .blocked
            case .week: (n.due.map { $0 < now.addingTimeInterval(7 * 86400) } ?? false) && n.state != .done
            // Completed items, in place in the outline (checked-off dated items stay until they are pruned, a week on).
            case .done: n.state == .done
            }
        }
        /// What the filter shows, in a few words (the line under its title).
        var blurb: String {
            switch self {
            case .all: "Everything"
            case .mine: "Items that are yours to do"
            case .ai: "Items the AI holds and has not returned"
            case .review: "AI results waiting for your approval"
            case .blocked: "Items that are blocked"
            case .week: "Items due within seven days"
            case .done: "To-dos that are checked off"
            }
        } }

    private var store: Store { Store(ctx) }
    private var look: Appearance { Appearance.shared }
    /// Items with a date that are not done, soonest first.
    private var calendared: [Node] { all.filter { $0.due != nil && $0.state != .done }.sorted { $0.due! < $1.due! } }
    /// Items in review (the AI returned a result the owner has not approved yet), newest first. The same set as the
    /// Review filter.
    private var toReview: [Node] { ReviewBox.items(in: all) }
    /// Behind everything: the page color. Inside an item (either display mode) the whole screen is the color the
    /// item's tile has on the level above: the page color, then one translucent layer for each item from the top
    /// level down to this one, exactly as the tiles were laid over one another on the way in. The nav's
    /// buttons are one color (`nav`), so they read on any item's color.
    private var pageBackdrop: some View {
        let kids = childrenMap
        let layers: [Node] = path(to: zoomID).compactMap { store.node($0) }
        return ZStack {
            Color.canvas
            ForEach(layers) { n in pageColor(n, kids: kids).opacity(TileNest.opacity).transition(.opacity) }
        }
        .ignoresSafeArea()
    }

    /// The color `pageBackdrop` shows.
    private func screenColor(kids: [UUID?: [Node]]) -> Color {
        TileNest.screen(path(to: zoomID).compactMap { store.node($0) }.map { pageColor($0, kids: kids) }, canvas: .canvas, dark: appScheme == .dark)
    }
    /// Light or dark, whichever reads on the screen's color inside an item; nil on the whole outline (the app's own).
    private func pageScheme(kids: [UUID?: [Node]]) -> ColorScheme? {
        zoomID == nil ? nil : PanelPalette.scheme(on: screenColor(kids: kids))
    }

    /// Each item's children, in order. The new item being written is left out: it is drawn over the outline.
    private var childrenMap: [UUID?: [Node]] { let new = floatingNote?.id; return Dictionary(grouping: all.filter { $0.id != new }, by: { $0.parentID }).mapValues { $0.sorted { ($0.position, $0.createdAt) < ($1.position, $1.createdAt) } } }

    /// The items each item is linked to. A link is one record and shows on both of its items.
    private var linkMap: [UUID: [ItemLink]] {
        let pairs = attachments.filter { $0.kind == .item }
        guard !pairs.isEmpty else { return [:] }
        let byID = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var out: [UUID: [ItemLink]] = [:]
        for l in pairs {
            guard let other = l.linkedID, let a = byID[l.nodeID], let b = byID[other] else { continue }
            out[a.id, default: []].append(ItemLink(link: l, item: b))
            out[b.id, default: []].append(ItemLink(link: l, item: a))
        }
        return out
    }

    var body: some View {
        // The search index is rebuilt here, before anything reads it, whenever an item's text changed or an item
        // was added or removed since the last pass. Nothing changed: nothing is rebuilt.
        let _ = searchIndex.refresh(all)
        // The colors picked for items, read once for the whole pass.
        let _ = pickedColors.refresh(workspaceFiles)
        let kids = childrenMap
        let roots = kids[nil] ?? []
        let files = Dictionary(grouping: attachments.filter { $0.kind != .item }, by: \.nodeID)
        let links = linkMap
        // The AI's open suggestions, by the item they are about (shown in that item's field).
        let advice = Dictionary(grouping: openProposals.filter { $0.nodeID != nil && $0.type != .delete }.sorted { $0.createdAt < $1.createdAt }, by: { $0.nodeID! })
        // Tasks the AI recommends, by the item they would go under (shown there as dimmed rows). Not while filtering
        // or searching: those views show what is in the outline.
        let ghosts: [UUID: [Proposal]] = filtering || searching || historyOn ? [:] : Dictionary(grouping: openProposals.filter { $0.type == .new_task }.sorted { $0.createdAt < $1.createdAt }, by: { store.suggestionParent(of: $0) })
        let zoomed = zoomID.flatMap { store.node($0) }
        // History mode: what changed in the period, to mark on the rows below.
        let history: OutlineHistory? = historyOn ? OutlineHistory(store.history(since: historyPeriod.start())) : nil
        ScrollViewReader { proxy in
        // The list, then three groups of modifiers, each a function of its own (see the note below `body`).
        withRequests(proxy, withPanels(withPage(
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                outlineRows(zoomed: zoomed, roots: roots, kids: kids, files: files, links: links, advice: advice, ghosts: ghosts, history: history)
            }
            // Xylophone mode: the ovals are drawn by the keyboard (so they can travel), and everything else fades out.
            .environment(\.xylophone, harp)
            .opacity(harpOpen ? 0 : 1)
            // Squares start at the first pixel on the left; text keeps its margin on the right.
            .padding(.trailing, 16 + (Self.hasSideStrip(sideStrip) ? 0 : Self.navColumnWidth)).padding(.top, 8)
            .coordinateSpace(name: "outline")
            .onPreferenceChange(RowFrameKey.self) { v in Task { @MainActor in drag.frames = v } }
            .onPreferenceChange(MarkFrameKey.self) { v in Task { @MainActor in drag.marks = v } }
            .overlay(alignment: .topLeading) {
                if let t = drag.target, drag.id != nil {
                    Rectangle().fill(Color.ink).frame(height: 2)
                        .padding(.leading, StatusBar.textStart(OutlineView.shownDepth(t.depth, zoomBase: zoomBase))).padding(.trailing, 16)
                        .offset(y: t.y - 1)
                        .allowsHitTesting(false)
                }
            }
            .overlay(alignment: .topLeading) { if harp { harpBoard } }
            // Text on an item's color: white on a dark one, black on a light one.
            .modifier(PageScheme(scheme: pageScheme(kids: kids)))
        }
        .scrollDisabled(drag.id != nil || harp)
        // The nav: a column of round buttons at the right edge, low on the screen, the logo at its foot (see `navColumn`).
        .overlay(alignment: .bottomTrailing) { navColumnPlaced }
        // The system strip down the right edge, if any, measured here, where the safe area is still seen: the nav
        // column ignores it to reach the edge, so it reads 0 there. With a strip the nav sits in it and the outline
        // runs to the strip (the full width it has); without one the outline leaves room for the nav.
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.trailing } action: { sideStrip = $0 }
        // How far the list is scrolled, so the balloon can start at the held row's place on screen. Not view state:
        // scrolling must not redraw the outline.
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, y in balloon.scrollY = y }
        // The last quick note is gone: the page is shorter, and is not left scrolled past its end.
        .modifier(NotesGoneScroll(balloon: balloon, empty: (kids[Node.quickNotesID] ?? []).isEmpty) { proxy.scrollTo(Self.pageRows, anchor: .bottom) })
        .sensoryFeedback(.selection, trigger: plucks)   // the list holds still while an item is lifted
        // The filter's title and the History bar, so what the outline is showing is always said at its top.
        .safeAreaInset(edge: .top, spacing: 0) { topInset(zoomed: zoomed, history: history) }
        // Dragging the list also puts the keyboard away (which ends editing).
        .scrollDismissesKeyboard(.interactively)
        #if os(iOS)
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { keyboardUp = Self.showsKeyboard($0.userInfo) }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in keyboardUp = false }
        #endif
        // The bottom bar: its two ridges on top, the tabs and the corner button, the boxes (see `bottomBar`).
        .safeAreaInset(edge: .bottom, alignment: .trailing, spacing: 0) { bottomBar(kids: kids, files: files, links: links, advice: advice, ghosts: ghosts) }
        // The height the Console's tiles fill. Measured outside the bottom bar, so a note being written does not count.
        .modifier(PageHeight(height: $viewHeight))
        // The floating note was closed: if nothing was put in it, it goes; if not, it is now listed below the outline.
        // Bring it into view there, unless the user has gone on to type in another item.
        .onChange(of: floatingNote?.id) { was, now in
            if let was, was != now { discardIfEmpty(was) }
            // Not when + has already put another note in its place.
            guard now == nil, let old = floatingID, old == was else { return }
            floatingID = nil
            guard focused == nil, editRequest == nil, store.node(old)?.isQuickNote == true else { return }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(150))
                guard let n = store.node(old), !store.isEmptyNote(n) else { return }
                withAnimation(.snappy(duration: 0.3)) { proxy.scrollTo(old, anchor: .center) }
            }
        }
        )))
        }
    }

    // The parts of `body` below are functions of their own: each is type-checked by itself, which keeps the body
    // (one long expression) quick to compile.

    /// The page around the list: the calendar sheet, the work done when items change, the swipes, dropped files, and
    /// what is behind it all.
    private func withPage(_ content: some View) -> some View {
        content
        // The calendar box in full. Choosing an item closes the sheet and goes to it in the outline.
        .sheet(isPresented: $agendaFull) {
            AgendaFullView(items: calendared) { id in agendaFull = false; sel.open(id) }
        }
        // Calendared items are mirrored to the calendar chosen in Settings (if any) whenever one of them changes.
        .task(id: CalendarSync.signature(all) + AppSettings.shared.syncCalendarID) { await CalendarSync.syncAll(container: ctx.container) }
        // Notifications for dated items are rescheduled whenever one of them (or the notification settings) changes.
        .task(id: Reminders.signature(all)) { await Reminders.syncAll(container: ctx.container) }
        // Empty quick notes left from before (the app was closed on one, say) are cleared out.
        .task { store.deleteEmptyNotes(untouchedSince: Date().addingTimeInterval(-3600), except: sel.infoID) }
        // The system search index (Spotlight) is brought up to date whenever items change.
        .task(id: SpotlightIndex.signature(all)) { await SpotlightIndex.sync(container: ctx.container) }
        // Zoomed in: a quick swipe left anywhere on the page goes up one level (to the zoomed item's parent; from a
        // top-level item, to the whole outline). A left caret at the right edge follows the finger. In the grid, where
        // a sideways drag does nothing else, a slow long swipe works too; in the list a slow drag on a row outdents it.
        // On iPhone/iPad a swipe in from the left edge of the screen goes up one level as well, in both.
        // (One modifier, so the body's long chain stays quick to type-check on the Mac.)
        .modifier(BackSwipe(allowSlow: gridShown, canGoBack: zoomID != nil,
                            changed: { t in backSwipeChanged(t) }, ended: { isBack in backSwipeEnded(isBack) },
                            back: { backOneLevel() }, arrow: AnyView(backArrow.modifier(PageScheme(scheme: pageScheme(kids: childrenMap))))))
        #if os(macOS)
        .modifier(HistoryNavigation(canGoBack: zoomHistory.canGoBack, canGoForward: zoomHistory.canGoForward, typing: typingText,
                                    back: { historyBack() }, forward: { historyForward() }))
        // A two-finger trackpad swipe left goes up one level, as the swipe left does on iPhone/iPad.
        .modifier(TrackpadSwipeUp(enabled: zoomID != nil && drag.id == nil && tileDrag == nil && tileResize == nil && !harp, up: { backOneLevel() }))
        #endif
        // Files, photos and links dropped on the page (not on a row) go on the zoomed item; with nothing zoomed, each
        // becomes a quick note with it attached, which opens.
        .modifier(FileDrop(nodeID: zoomID, onQuickNote: { id in sel.open(id) }))
        // The people on file, for the avatars on the rows (people only tagged so far get initials from their tag).
        .environment(\.peopleDirectory, peopleDirectory)
        .background { pageBackdrop }
        #if os(iOS)
        // The clock and battery sit on the item's color too (a full-window result covers it with the page color).
        .background { StatusBarInk(scheme: sel.resultID == nil ? pageScheme(kids: childrenMap) : nil) }
        #endif
        #if os(macOS)
        .navigationTitle("Schrodinger's Tasks")   // the window's title bar
        #else
        .navigationTitle("")
        #endif
    }

    /// The panels: import and export, outline files, the name of a saved view.
    private func withPanels(_ content: some View) -> some View {
        content
        .fileImporter(isPresented: $importing, allowedContentTypes: Importer.fileTypes, allowsMultipleSelection: true) { result in importFiles(result) }
        .fileExporter(isPresented: $exportingCSV, item: csvExport, contentTypes: [.commaSeparatedText], defaultFilename: exportName) { result in
            if case .failure(let e) = result { importFailure = e.localizedDescription }
        }
        .alert(viewPromptTitle, isPresented: $namingView) {
            TextField("Name", text: $viewName)
            Button(viewPromptButton) { commitViewName() }
            Button("Cancel", role: .cancel) { renamingView = nil }
        } message: {
            Text(viewPromptMessage)
        }
        // Open / save outline: their panels sit on a view of their own, apart from the import and CSV panels above.
        .background {
            OutlineFilePanels(opening: $openingOutline, saving: $savingOutline) {
                // Another outline is on screen now: nothing from the old one is zoomed into, open or filtered.
                zoomID = nil; search = ""; filter = .all; tagFilter = nil; historyOn = false
                sel.nodeID = nil; sel.infoID = nil; sel.revealID = nil
            }
        }
        .alert("Import failed", isPresented: importFailed) { Button("OK") {} } message: { Text(importFailure ?? "") }
        // iPhone/iPad: the breadcrumb bar is the header (logo, path, filter); the system navigation bar is not shown.
        // Mac: a standard title bar above it. The one Done is the check in the open item's field (Escape on a keyboard).
        #if os(iOS)
        .toolbar(.hidden, for: .navigationBar)
        #endif
    }

    /// What other screens ask of the outline (show an item, zoom, a new quick note), and the sheets and question they open.
    private func withRequests(_ proxy: ScrollViewProxy, _ content: some View) -> some View {
        content
        // Another screen (Inbox, Calendar) asked to show an item: make it visible and scroll to it.
        .onChange(of: sel.revealID) { _, id in reveal(id, proxy) }
        // A breadcrumb (in a full-screen result): zoom into that item.
        .onChange(of: sel.zoomRequest) { _, id in goTo(id) }
        // The widget's + : a new quick note, open for typing.
        .onChange(of: sel.quickNoteRequested, initial: true) { _, asked in
            if asked { sel.quickNoteRequested = false; newItem(under: Node.quickNotesID) }
        }
        .sheet(isPresented: moveSheetShown) {
            if let id = moveSheetID { MovePicker(nodeID: id) }
        }
        .sheet(isPresented: promptShown) {
            if let id = sel.promptID { PromptSheet(nodeID: id) }
        }
        .confirmationDialog(deleteAskTitle, isPresented: deleteAsked, titleVisibility: .visible) {
            Button("Delete All of These", role: .destructive) { confirmDelete(keepChildren: false) }
            Button("Delete Only This One") { confirmDelete(keepChildren: true) }
            Button("Cancel", role: .cancel) { sel.deleteAskID = nil }
        } message: {
            Text(deleteAskMessage)
        }
    }

    /// The page above the quick notes, to scroll to.
    private static let pageRows = "page-rows"

    /// The rows of the outline: the grid, the zoomed item, or every top-level item; then the quick notes.
    @ViewBuilder
    private func outlineRows(zoomed: Node?, roots: [Node], kids: [UUID?: [Node]], files: [UUID: [Attachment]], links: [UUID: [ItemLink]], advice: [UUID: [Proposal]], ghosts: [UUID: [Proposal]], history: OutlineHistory?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            let grid = Self.usesGrid(mode: look.displayMode, searching: searching, filtering: filtering, history: historyOn, harp: harp)
            // The path, with the logo at its start: on every page, the top level included, and in the one place. It
            // is not part of the pages under it, so a zoom or a switch of display mode leaves it where it is (only
            // the steps after the logo come and go). Not over the xylophone's keys.
            if !harp {
                consolePath(path(to: zoomed?.id), zoomed: zoomed, kids: kids)
                    .padding(.leading, Self.gridIndent)
                    .padding(.top, 6)
                    .padding(.bottom, 10)
                    .zIndex(1)   // read over a page as it inflates, and over the outer level's tiles as they go by
                    .transition(.opacity)
            }
            if grid || zoomed != nil {
                // Console display mode: the current level as a grid of tiles (ConsoleGrid.swift).
                // It moves between levels itself (ConsoleZoom.swift).
                // Inside an item, the Outline is drawn here too: the path and the title card are the same views in
                // both modes, so switching mode leaves them where they are and only what is under the item changes.
                consoleGrid(zoomed: zoomed, roots: roots, kids: kids, files: files, links: links, advice: advice, ghosts: ghosts, grid: grid, history: history)
                    .transition(grid || zoomed == nil ? AnyTransition.opacity : AnyTransition(BalloonTransition(balloon: balloon)))
            } else {
                listRows(zoomed: zoomed, roots: roots, kids: kids, files: files, links: links, advice: advice, ghosts: ghosts, history: history)
            }
        }
        .coordinateSpace(name: ConsolePath.space)
        .id(Self.pageRows)
        // Quick notes: jotted down, not placed yet. Listed after the outline (zoomed in or not), each ready to
        // be dragged into position.
        quickNotesSection(kids: kids, files: files, links: links, advice: advice, ghosts: ghosts, history: history)
    }

    /// The outline as a list, at the top level: every top-level item. (Inside an item, see `consoleGrid`.)
    private func listRows(zoomed: Node?, roots: [Node], kids: [UUID?: [Node]], files: [UUID: [Attachment]], links: [UUID: [ItemLink]], advice: [UUID: [Proposal]], ghosts: [UUID: [Proposal]], history: OutlineHistory?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(roots.enumerated()), id: \.element.id) { i, p in nodeTree(p, depth: 0, kids: kids, files: files, links: links, advice: advice, ghosts: ghosts, history: history, trail: [], context: look.contextColor(i), active: p.projectStatus == .active) }
            // Deleted top-level items, after the current ones.
            if let h = history { ForEach(h.tombs[nil] ?? []) { t in tombTree(t, depth: 0, history: h) } }
        }
        // Zooming in, the item inflates like a balloon from where it was held until it fills the page.
        .transition(BalloonTransition(balloon: balloon))
    }

    /// The rows under a zoomed item, one level in: what the Outline shows where the Console shows tiles.
    @ViewBuilder
    private func childRows(of z: Node, kids: [UUID?: [Node]], files: [UUID: [Attachment]], links: [UUID: [ItemLink]], advice: [UUID: [Proposal]], ghosts: [UUID: [Proposal]], history: OutlineHistory?, active: Bool) -> some View {
        let children = kids[z.id] ?? []
        let rail = [pageColor(z, kids: kids)]
        VStack(alignment: .leading, spacing: 0) {
            if let h = history {
                // Deleted items sit among the current ones, where they were.
                ForEach(h.entries(under: z.id, children: children)) { e in
                    switch e {
                    case .node(let c): nodeTree(c, depth: 1, kids: kids, files: files, links: links, advice: advice, ghosts: ghosts, history: h, trail: rail, context: look.contextColor(0), active: active)
                    case .tomb(let t): tombTree(t, depth: 1, history: h, trail: rail)
                    }
                }
            } else {
                ForEach(children) { c in nodeTree(c, depth: 1, kids: kids, files: files, links: links, advice: advice, ghosts: ghosts, trail: rail, context: look.contextColor(0), active: active) }
            }
        }
    }

    /// What is fixed above the outline: the filter's title and the History bar. (The nav is at the bottom right,
    /// on every device: see `navRow`.)
    private func topInset(zoomed: Node?, history: OutlineHistory?) -> some View {
        VStack(spacing: 0) {
            filterTitle
            if let h = history {
                HistoryBar(period: $historyPeriod, summary: h.summary, typing: typingText) { finishTyping(); withAnimation(.snappy(duration: 0.22)) { historyOn = false } }
                    .transition(.opacity)
            }
        }
    }

    /// The files chosen in the import panel are read in, under the zoomed item.
    private func importFiles(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let e): importFailure = e.localizedDescription
        case .success(let urls):
            var last: UUID?
            for url in urls {
                do { last = try Importer.importFile(url, under: zoomID, store: store) }
                catch { importFailure = "\(url.lastPathComponent): \(error.localizedDescription)" }
            }
            if let last { sel.open(last) }
        }
    }
    /// What the CSV panel saves: the outline (or the zoomed item) as CSV, made only while the panel is up.
    private var csvExport: CSVExport {
        let text: String = exportingCSV ? Exporter.csv(zoomID, store: store) : ""
        return CSVExport(text: text)
    }
    private var importFailed: Binding<Bool> { Binding(get: { importFailure != nil }, set: { if !$0 { importFailure = nil } }) }
    private var promptShown: Binding<Bool> { Binding(get: { sel.promptID != nil }, set: { if !$0 { sel.promptID = nil } }) }
    private var deleteAsked: Binding<Bool> { Binding(get: { sel.deleteAskID != nil }, set: { if !$0 { sel.deleteAskID = nil } }) }
    /// What sits along the bottom of the screen: the quick note being written, and the search field when it is out.
    /// There is no bar or grip: the calendar, review and flagged boxes open from the nav column (see `navBoxButtons`).
    private func bottomBar(kids: [UUID?: [Node]], files: [UUID: [Attachment]], links: [UUID: [ItemLink]], advice: [UUID: [Proposal]], ghosts: [UUID: [Proposal]]) -> some View {
        VStack(alignment: .trailing, spacing: 0) {
            // The new item, floating over the outline (and above the keyboard) while it is being written.
            if let n = floatingNote {
                floatingCard(n, kids: kids, files: files, links: links, advice: advice, ghosts: ghosts)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            // The search field, when it is out (the nav itself is the column down the right edge).
            navRow
            // (The calendar, review and flagged boxes are in the nav column, each behind a button of its own.)
        }
        .animation(.snappy(duration: 0.22), value: floatingNote?.id)
        .animation(.snappy(duration: 0.18), value: Self.showsOK(focused: focused, editRequest: editRequest, open: sel.infoID))
        .animation(.snappy(duration: 0.22), value: searchShown)
        .onChange(of: searchFocused) { _, now in if !now && search.isEmpty { withAnimation(.snappy(duration: 0.22)) { searchOpen = false } } }
    }

    /// The search field is out: opened from the nav, being typed in, or holding a search or a filter.
    private var searchShown: Bool { searchOpen || searchFocused || !search.isEmpty || filtering }

    /// The search, when it is out: a bar across the bottom of the screen, riding above the keyboard. (The rest of the nav
    /// is the column down the right edge: see `navColumn`.)
    @ViewBuilder
    private var navRow: some View {
        let shown = Self.showsNav(hidden: bottomBarHidden, searching: searchFocused || searching || filtering)
        VStack(alignment: .trailing, spacing: 6) {
            // Not while an item is being typed in: the keyboard needs the room.
            if searchShown && shown && !(keyboardUp && !searchFocused) {
                HStack(alignment: .bottom, spacing: 8) {
                    searchField
                    Group {
                        if searchFocused {
                            smallNavButton("checkmark", label: "Done", help: "Finish searching") { finishTyping() }
                        } else {
                            filterMenu
                        }
                    }
                    .padding(.bottom, (SearchBar.height - Self.navButtonSize) / 2)   // level with the field when the bar is taller
                }
                .padding(.leading, 12)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .padding(.trailing, 16).padding(.bottom, Self.bottomBarPadding)
        .animation(.snappy(duration: 0.25), value: zoomID)
    }

    /// Space the bottom bar keeps under it, also with nothing in it: the page ends above this.
    private static let bottomBarPadding: CGFloat = 12
    /// Size of every round button in the nav column.
    private static let navButtonSize: CGFloat = 36
    /// Space between them.
    private static let navSpacing: CGFloat = 8
    /// Space between the end buttons and the ends of the block they stand on.
    private static let navBlockPadding: CGFloat = 10
    /// Room the outline leaves at its right for the nav column, where there is no system strip to put it in.
    private static let navColumnWidth: CGFloat = 56
    /// The right-edge inset is a system strip (status and dock down the side), wide enough to hold the column.
    nonisolated static func hasSideStrip(_ trailingInset: CGFloat) -> Bool { trailingInset >= 40 }
    /// The nav column, placed: at the right edge, justified to the bottom (just above the bottom bar), in the
    /// system strip down the right edge where there is one.
    private var navColumnPlaced: some View {
        GeometryReader { _ in
            // `sideStrip` is measured on the outline: inside this reader, which ignores the trailing safe area, the
            // strip always reads 0.
            let strip = Self.hasSideStrip(sideStrip)
            navColumn(zoomed: zoomID.flatMap { store.node($0) })
                .frame(width: strip ? sideStrip : Self.navColumnWidth)
                .padding(.bottom, 8)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        }
        .ignoresSafeArea(.container, edges: .trailing)
    }

    /// The one nav, the same on every device: round buttons one above another, all of one look (see `navDisc`),
    /// justified to the bottom. In lists, fold all (hold: xylophone) at the very top; then the main button (+, or the
    /// checkmark while an item is open); under it the Outline/Console switch, search, the menu and up a level (zoomed in). All of it stands on one block of color, rounded on
    /// the left and running out to the right edge of the screen (see `navBlock`). Put away with the bottom bar, except the checkmark. While the search is out its
    /// field is at the bottom, above the keyboard.
    @ViewBuilder
    private func navColumn(zoomed z: Node?) -> some View {
        let editing = Self.showsOK(focused: focused, editRequest: editRequest, open: sel.infoID)
        let shown = Self.showsNav(hidden: bottomBarHidden, searching: searchFocused || searching || filtering)
        VStack(spacing: Self.navSpacing) {
            if !searchFocused && (shown || editing) {
                // Fold all is for lists only (the grid shows one level, with nothing to fold; it also leaves
                // xylophone mode, which the menu turns on). It sits at the top of the column, which is justified to
                // the bottom, so that it comes and goes with the mode without moving any other button.
                // Not over the keyboard: the column is short of room there, and would run up into the system's strip.
                if shown && !gridShown && !keyboardUp { foldAllButton.transition(.scale(scale: 0.6).combined(with: .opacity)) }
                cornerControl(barShown: shown)
                if shown {
                    navBoxButtons.transition(.move(edge: .trailing).combined(with: .opacity))
                    navCluster(z).transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
        }
        .padding(.vertical, Self.navBlockPadding)
        .frame(maxWidth: .infinity)
        .background { navBlock }
        // Command-[ goes to the whole outline (on screen, the path's cat does).
        .background {
            Button("All items") { zoom(to: nil) }
                .keyboardShortcut("[", modifiers: .command)
                .disabled(z == nil)
                .opacity(0).allowsHitTesting(false).accessibilityHidden(true)
        }
        .animation(.snappy(duration: 0.22), value: shown)
        .animation(.snappy(duration: 0.22), value: searchShown)
        .animation(.snappy(duration: 0.18), value: editing)
        .animation(.snappy(duration: 0.25), value: zoomID)
    }

    /// The boxes that used to sit along the bottom of the screen, each a round button in the nav with its count:
    /// the calendar (dated items), results to review, items the AI flagged for deletion. A button shows only while
    /// its box has something in it; tap it and the box opens beside the nav (its own push-off button closes it).
    @ViewBuilder private var navBoxButtons: some View {
        let reviewing = toReview
        let flagged = FlaggedItem.items(from: openProposals, store: store)
        if !calendared.isEmpty || !reviewing.isEmpty || !flagged.isEmpty {
            VStack(spacing: Self.navSpacing) {
                if !flagged.isEmpty {
                    navBoxButton(.flagged, systemImage: "flag", count: flagged.count, needsAction: true, label: "Flagged for deletion") {
                        FlagBox(items: flagged, onOpen: { id in navBox = nil; sel.open(id) }, onDelete: { deleteFlagged($0) }, onKeep: { keepFlagged($0) },
                                onPush: { navBox = nil })
                    }
                }
                if !reviewing.isEmpty {
                    navBoxButton(.review, systemImage: TaskState.review.icon, count: reviewing.count, needsAction: true, label: "Results to review") {
                        ReviewBox(items: reviewing, fresh: JobQueue.shared.unseen, onOpen: { id in navBox = nil; sel.open(id) }, onPush: { navBox = nil })
                    }
                }
                if !calendared.isEmpty {
                    let due = Self.dueByToday(calendared.compactMap(\.due))
                    navBoxButton(.calendar, systemImage: "calendar", count: calendared.count, needsAction: due > 0,
                                 label: due > 0 ? "Calendar, \(due) due today or overdue" : "Calendar") {
                        AgendaBox(items: calendared, onOpen: { id in navBox = nil; sel.open(id) }, onPush: { navBox = nil },
                                  onExpand: { navBox = nil; finishTyping(); openAgenda() })
                    }
                }
            }
        }
    }

    /// How many of these dates are today or past: what makes the calendar's button say there is something to do.
    nonisolated static func dueByToday(_ dates: [Date], now: Date = Date(), calendar: Calendar = .current) -> Int {
        dates.filter { calendar.startOfDay(for: $0) <= now }.count
    }

    /// One of the nav's box buttons: the box's glyph with its count under it, both inside the circle. Its colors are
    /// reversed while something in the box needs action. The box opens in a popover beside it (a popover on iPhone
    /// too, not a sheet).
    private func navBoxButton<Box: View>(_ box: NavBox, systemImage: String, count: Int, needsAction: Bool, label: String, @ViewBuilder content: @escaping () -> Box) -> some View {
        let open = Binding(get: { navBox == box }, set: { if !$0, navBox == box { navBox = nil } })
        return Button { finishTyping(); navBox = navBox == box ? nil : box } label: {
            navDisc(on: needsAction) {
                VStack(spacing: 0) {
                    Image(systemName: systemImage).font(.system(size: 11, weight: .bold)).frame(height: 13)
                    Text(count > 99 ? "99+" : "\(count)").font(.system(size: 11, weight: .heavy)).monospacedDigit().frame(height: 12)
                }
            }
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel("\(label), \(count) in all")
        .popover(isPresented: open, arrowEdge: .trailing) {
            content()
                .frame(width: 340)
                .frame(maxHeight: 480)
                .environment(sel)
                .font(Appearance.shared.font.font(.body))
                .presentationCompactAdaptation(.popover)
        }
    }

    /// The nav's controls, one above another: Outline/Console, search, menu, up a level.
    private func navCluster(_ z: Node?) -> some View {
        VStack(spacing: Self.navSpacing) {
            // Not over the keyboard: the column is short of room there (see the fold button), and the display is not
            // changed in the middle of typing. It stays while a search or filter is on: it is the way back to the grid.
            if !keyboardUp { modeSwitch }
            if !searchShown {
                smallNavButton("magnifyingglass", label: "Search", help: "Search and filter (\u{2318}F)") { openSearch() }
                    .keyboardShortcut("f", modifiers: .command)
            }
            if !searchShown { filterMenu }
            navPlace(z)
        }
    }

    /// Outline or Console, one or the other: a single button that is a coin with the outline's glyph on one side and
    /// the grid's on the other. The side facing out is the mode on screen; tap it and it turns over to the other. The
    /// arrow around the rim of each side says that it turns.
    private var modeSwitch: some View {
        let shown: DisplayMode = gridShown ? .console : .list
        let other: DisplayMode = shown == .console ? .list : .console
        return Button { show(other) } label: {
            FlipCoin(angle: shown == .console ? 180 : 0) { modeFace(.list) } back: { modeFace(.console) }
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.45), value: shown)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help("\(shown.label). Switch to \(other.label)")
        .accessibilityLabel("Display")
        .accessibilityValue(shown.label)
        .accessibilityHint("Switches to \(other.label)")
    }

    /// One side of the switch: the mode's glyph, a little smaller than the other buttons', inside an arrow that runs
    /// around the button's edge.
    private func modeFace(_ mode: DisplayMode) -> some View {
        navDisc {
            Image(systemName: mode.symbol).font(.system(size: 12, weight: .bold))
                .frame(width: Self.navButtonSize, height: Self.navButtonSize)
                .overlay { RimArrow().fill(Color.ink) }
        }
    }

    #if os(iOS)
    /// A "keyboard will show" notice is about a keyboard that is really there. Once the keyboard has been used, turning
    /// an open iPhone Duo sends the notice with a keyboard of no height, and no "will hide" after it.
    nonisolated static func showsKeyboard(_ info: [AnyHashable: Any]?) -> Bool {
        guard let end = info?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return true }
        return end.height > 0
    }
    #endif

    /// Moves to the outline or the Console grid. Xylophone mode ends either way; a search, a filter and
    /// History are lists, so they end when the grid is asked for.
    private func show(_ mode: DisplayMode) {
        finishTyping()
        if harp { setHarp(false) }
        crossFade()
        withAnimation(.snappy(duration: 0.3)) {
            if mode == .console { filter = .all; tagFilter = nil; search = ""; searchOpen = false; historyOn = false }
            look.displayMode = mode
        }
    }

    /// What is on screen is about to be swapped without a zoom (Outline/Console, a search or filter turned on or off):
    /// the tiles, the card and the rows fade, and don't replay the last zoom.
    private func crossFade() {
        camera.fade(zoomPlace, nil)
        balloon.paging = false
        balloon.still = true
    }

    /// Zoomed in: a left caret (back up one level; from a top-level item, the whole outline).
    @ViewBuilder
    private func navPlace(_ z: Node?) -> some View {
        if let z {
            smallNavButton("chevron.left", label: "Up one level",
                           help: "Up one level, out of \u{201C}\((z.title.isEmpty ? "Untitled" : z.title))\u{201D}") { backOneLevel() }
        }
    }

    /// What the nav stands on: a block of color rounded on the left, its right side running off the screen. It is the
    /// page color with a wash of the text color, so it shows on the plain page as well as on an item's color. Nothing
    /// is drawn while the column has no buttons in it.
    private var navBlock: some View {
        GeometryReader { geo in
            if geo.size.height > 2 * Self.navBlockPadding {
                let shape = UnevenRoundedRectangle(topLeadingRadius: 20, bottomLeadingRadius: 20)
                shape.fill(Color.canvas).overlay { shape.fill(Color.ink.opacity(0.1)) }
            }
        }
    }

    /// A round button of the nav (see `navDisc`).
    private func smallNavButton(_ systemImage: String, label: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { navGlyph(systemImage) }
            .buttonStyle(.plain)
            .help(help)
            .accessibilityLabel(label)
    }
    /// A nav button's face with a symbol on it.
    private func navGlyph(_ systemImage: String, on: Bool = false) -> some View {
        navDisc(on: on) { Image(systemName: systemImage).font(.system(size: 15, weight: .bold)) }
    }
    /// The one look of the nav's round buttons: a disc in the page color with its glyph in the text color, so it
    /// reads on any item's color. A filter that is on, or a box with something to act on, swaps the two.
    private func navDisc<Glyph: View>(on: Bool = false, @ViewBuilder glyph: () -> Glyph) -> some View {
        glyph()
            .foregroundStyle(on ? Color.canvas : Color.ink)
            .frame(width: Self.navButtonSize, height: Self.navButtonSize)
            .background {
                Circle().fill(on ? Color.ink : Color.canvas)
                    .overlay { Circle().strokeBorder(Color.ink.opacity(0.12), lineWidth: 1) }
                    .shadow(color: .black.opacity(0.18), radius: 4, y: 2)
            }
            .contentShape(Circle())
    }

    /// Brings out the search field and puts the cursor in it (once it is on screen: a field that is not there yet
    /// cannot take focus).
    private func openSearch() {
        endEdit()
        withAnimation(.snappy(duration: 0.22)) { searchOpen = true }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(60))
            searchFocused = true
        }
    }

    /// The corner button, bottom right, over the outline and just above the bar: "+"; while searching it becomes
    /// "DONE", which puts the keyboard away. While an item is open there is a checkmark here: it sits above the
    /// keyboard, so it is on screen however far the item's own Done (the check in its field) has scrolled away or
    /// been crowded out of its row.
    @ViewBuilder
    private func cornerControl(barShown: Bool) -> some View {
        if Self.navShowsOK(focused: focused, editRequest: editRequest, open: floatingBare && sel.infoID == floatingID ? nil : sel.infoID) {
            okButton { finishItem() }
                .transition(.scale(scale: 0.6).combined(with: .opacity))
        }
        if barShown && focused == nil && editRequest == nil && !searchFocused {
            // + jots a quick note: it floats over the outline while it is written, then goes below the outline,
            // to be dragged into position. (An item is made in place from an open item's own controls, or with Command-Return.)
            newItemButton { newItem(under: Node.quickNotesID) }
        }
    }

    private func reveal(_ id: UUID?, _ proxy: ScrollViewProxy) {
        guard let id, let n = store.node(id) else { return }
        sel.revealID = nil
        if !matches(n) { endLimits() }
        // Zoom so the item is on screen: in the grid, into the item itself, where its controls and notes are.
        if !store.isInQuickNotes(n), case .some(let place) = Self.revealZoom(target: id, zoomed: zoomID, grid: gridShown,
                                                                               inZoomedSubtree: zoomID.map { isInSubtree(id, of: $0) } ?? true) {
            zoom(to: place)
        }
        var p = n.parentID
        while let pid = p, let x = store.node(pid) { if x.collapsed { store.update(x) { $0.collapsed = false } }; p = x.parentID }
        store.save()
        // The item focused on shows its controls as it is; any other is opened.
        sel.nodeID = id; sel.infoID = id == zoomID ? nil : id
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(200))
            withAnimation(.snappy(duration: 0.3)) { proxy.scrollTo(id, anchor: .top) }
        }
    }

    /// A breadcrumb was tapped: zoom into its item, so it is the top item on screen (the breadcrumb's item, not
    /// wherever the outline was before), its controls showing. A quick note has no place to zoom into: it is shown.
    private func goTo(_ id: UUID?) {
        guard let id else { return }
        sel.zoomRequest = nil
        guard let n = store.node(id) else { return }
        if id == Node.quickNotesID || store.isInQuickNotes(n) { sel.open(id); return }
        if id != zoomID { zoom(to: id) }
    }

    /// Where the outline must zoom to show an item: `.some(place)` (`.some(nil)` = the whole outline), or nil to
    /// stay put. The grid shows an item's controls and notes on its own page, so the item itself is zoomed into;
    /// the list shows everything under the zoomed item, so it zooms out only when the item is elsewhere.
    nonisolated static func revealZoom(target: UUID, zoomed: UUID?, grid: Bool, inZoomedSubtree: Bool) -> UUID?? {
        if grid { return zoomed == target ? nil : .some(target) }
        guard zoomed != nil, !inZoomedSubtree else { return nil }
        return .some(nil)
    }

    private var deleteAskTitle: String {
        let t = sel.deleteAskID.flatMap { store.node($0)?.title } ?? ""
        return t.isEmpty ? "Delete this item?" : "Delete \u{201C}\(t)\u{201D}?"
    }
    /// Everything under the item, indented by level, and what keeping them does.
    private var deleteAskMessage: String {
        guard let id = sel.deleteAskID else { return "" }
        var lines: [String] = []
        func walk(_ parent: UUID, _ depth: Int) {
            for c in store.children(of: parent) {
                lines.append(String(repeating: "    ", count: depth) + "\u{2022} " + (c.title.isEmpty ? "Untitled" : c.title))
                walk(c.id, depth + 1)
            }
        }
        walk(id, 0)
        return "Under it:\n" + lines.joined(separator: "\n") + "\n\nDelete only this one and these move up a level, into its place."
    }
    private func confirmDelete(keepChildren: Bool) {
        guard let id = sel.deleteAskID, let n = store.node(id) else { return }
        sel.deleteAskID = nil
        if sel.nodeID == id { sel.nodeID = nil }
        if sel.infoID == id { sel.infoID = nil }
        if focused == id { focused = nil }
        if editRequest == id { editRequest = nil }
        store.delete(n, keepChildren: keepChildren); store.save()
    }

    /// The owner deletes items the AI flagged (see FlagBox), one or several at once: each item and what is under it
    /// go, and their flags close.
    private func deleteFlagged(_ flagIDs: [UUID]) {
        let flags = openProposals.filter { flagIDs.contains($0.id) }
        for p in flags {
            // Closed already: its item went with one deleted just before it.
            guard p.status == .open, let id = p.nodeID, store.node(id) != nil else { continue }
            let gone = Set([id] + store.descendants(of: id).map(\.id))
            if let x = sel.nodeID, gone.contains(x) { sel.nodeID = nil }
            if let x = sel.infoID, gone.contains(x) { sel.infoID = nil }
            if let x = focused, gone.contains(x) { focused = nil }
            if let x = editRequest, gone.contains(x) { editRequest = nil }
            store.deleteFlagged(p)
        }
        store.save()
    }
    /// The owner keeps flagged items: the flags close and the items stay as they are.
    private func keepFlagged(_ flagIDs: [UUID]) {
        for p in openProposals where flagIDs.contains(p.id) { store.keepFlagged(p) }
        store.save()
    }

    /// Name for an export: the zoomed item's title, or the app's name for everything.
    private var exportName: String { zoomID.flatMap { store.node($0)?.title }.flatMap { $0.isEmpty ? nil : $0 } ?? "Schrodinger's Tasks" }
    private var filtering: Bool { filter != .all || tagFilter != nil }

    /// Items whose children can be hidden (in view: the zoomed item's subtree, or everything).
    private var foldable: [Node] {
        let parents = Set(all.compactMap(\.parentID))
        // Not the zoomed item itself: its children always show, so it would never count as folded.
        return all.filter { parents.contains($0.id) && (zoomID == nil || ($0.id != zoomID && isInSubtree($0.id, of: zoomID!))) }
    }
    /// Every item with children has them hidden.
    private var allFolded: Bool { let f = foldable; return !f.isEmpty && f.allSatisfy(\.collapsed) }
    /// Hide or show every item's children, in the oval motif: a single oval while children are showing, a stack of two
    /// (like an item whose children are hidden) once they are all folded away. Tap to switch.
    /// Long press: xylophone mode (the icon becomes a harp; tap it to leave).
    private var foldAllButton: some View {
        let folded = allFolded
        return navDisc {
            ZStack {
                if harp {
                    HarpIcon().stroke(Color.ink, style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
                        .frame(width: 16, height: 18)
                        .transition(.scale.combined(with: .opacity))
                } else {
                    Capsule().fill(Color.ink.opacity(folded ? 0.5 : 0)).frame(width: 16, height: 8).offset(x: 1.5, y: 2.5)
                    Capsule().fill(Color.ink).frame(width: 16, height: 8).offset(y: folded ? -1.5 : 0)
                }
            }
            .opacity(!harp && foldable.isEmpty ? 0.4 : 1)
        }
        .contentShape(Circle())
        .animation(.snappy(duration: 0.2), value: folded)
        .animation(.snappy(duration: 0.2), value: harp)
        .onTapGesture { harp ? setHarp(false) : foldAll(!folded) }
        .onLongPressGesture(minimumDuration: 0.45) { setHarp(!harp) }
        .help(harp ? "Leave xylophone mode" : folded ? "Show all items (hold for xylophone mode)" : "Hide all children (hold for xylophone mode)")
        .accessibilityElement()
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(harp ? "Leave xylophone mode" : folded ? "Show all items" : "Hide all children")
        .accessibilityAction(named: harp ? "Leave xylophone mode" : "Xylophone mode") { setHarp(!harp) }
    }

    private func foldAll(_ target: Bool) {
        guard !foldable.isEmpty else { return }
        finishTyping()
        withAnimation(.snappy(duration: 0.25)) {
            for n in foldable where n.collapsed != target { store.update(n) { $0.collapsed = target } }
            store.save()
        }
    }

    /// Into the mode: the keys take the ovals' places, then travel to the keyboard (one after another, top first)
    /// while the rest of the outline fades out. Out of it: the keys travel back to their items and the outline
    /// fades back in.
    private func setHarp(_ on: Bool) {
        harpLast = nil; harpLastKey = nil; plucked = nil
        harpGen += 1
        let gen = harpGen
        if on {
            // Every item is shown, so every item is a key.
            let unfolding = foldable.contains { $0.collapsed }
            finishTyping(); foldAll(false)
            harpTop = balloon.scrollY
            harpOpen = false
            harp = true
            Xylophone.shared.warmUp()
            Task { @MainActor in
                // Hidden items unfold first, so their ovals are in place to leave from.
                try? await Task.sleep(for: .milliseconds(unfolding ? 320 : 30))
                guard gen == harpGen else { return }
                withAnimation(.easeOut(duration: 0.25)) { harpOpen = true }
            }
        } else {
            guard harp else { return }
            let travel = 520 + min(drag.marks.count, Self.harpStagger) * 12
            withAnimation(.easeIn(duration: 0.25).delay(0.2)) { harpOpen = false }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(travel))
                guard gen == harpGen else { return }
                harp = false
            }
        }
    }

    // MARK: Xylophone

    /// One key of the keyboard: the item it stands for, its note, where its oval sits in the outline and where the
    /// key sits in the keyboard.
    struct HarpKey: Identifiable { let id: UUID; let index: Int; let note: Int; let sharp: Bool; let color: Color; let oval: CGRect; let key: CGRect }

    /// Keys leave one after another; after this many they leave together.
    private static let harpStagger = 40

    /// One key per item on screen, top to bottom: a chromatic scale, one semitone per item, from C4 (four octaves,
    /// then it starts again). Laid out as XyloKeyboard does, from the top of what is on screen.
    private func harpKeys(width: CGFloat) -> [HarpKey] {
        let rows = drag.marks.compactMap { id, f -> (node: Node, oval: CGRect)? in
            guard f.maxY > harpTop, let n = store.node(id) else { return nil }
            return (n, f)
        }
        .sorted { $0.oval.minY < $1.oval.minY }
        guard let first = rows.first else { return [] }
        let origin = CGPoint(x: StatusBar.margin, y: max(first.oval.minY - 4, harpTop + 8))
        let layout = XyloKeyboard.keys(count: rows.count, origin: origin, length: max(StatusBar.length, width - StatusBar.margin - 16))
        return rows.enumerated().map { i, r -> HarpKey in
            let n = r.node
            let color = look.itemColor(depth: shownDepth(n), state: n.isProject ? .todo : n.state, assignee: n.isProject ? .human : n.assignee, picked: pickedColors[n.id])
            return HarpKey(id: n.id, index: i, note: layout[i].note, sharp: layout[i].sharp, color: color, oval: r.oval, key: layout[i].frame)
        }
    }

    /// Over the outline in xylophone mode: the keyboard, and the touch that plays it. Rows underneath don't react.
    private var harpBoard: some View {
        GeometryReader { geo in
            let keys = harpKeys(width: geo.size.width)
            ZStack(alignment: .topLeading) {
                Color.canvas.opacity(0.001)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0)
                        .onChanged { v in harpMove(to: v.location, keys) }
                        .onEnded { _ in harpLast = nil; harpLastKey = nil })
                ForEach(keys) { k in harpKey(k) }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
        }
    }

    /// A key is the item's oval. In the outline it is the oval as the row draws it (same place, size and color). In
    /// the keyboard a natural is a long oval in the scheme's light key color; a sharp or flat is a short one in its dark
    /// key color lying over the gap between two naturals, as on a keyboard. The key being played lights up.
    private func harpKey(_ k: HarpKey) -> some View {
        let f = harpOpen ? k.key : k.oval
        let dark = harpOpen && k.sharp
        let lit = k.id == plucked
        // In the keyboard every key takes one of two colors from the scheme: one for naturals, one for sharps.
        let keyColors = look.xyloColors
        let fill = !harpOpen ? k.color : k.sharp ? keyColors.sharp : keyColors.natural
        return Capsule()
            .fill(fill)
            .overlay { Capsule().strokeBorder(Color.canvas, lineWidth: dark ? 1.5 : 0) }
            .overlay { Capsule().fill(Color.canvas.opacity(lit ? 0.5 : 0)) }
            .frame(width: f.width, height: f.height)
            .offset(x: f.minX, y: f.minY)
            .zIndex(k.sharp ? 1 : 0)
            .animation(.spring(response: 0.42, dampingFraction: 0.8).delay(Double(min(k.index, Self.harpStagger)) * 0.012), value: harpOpen)
            .animation(.easeOut(duration: lit ? 0.02 : 0.35), value: lit)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    /// Touching a key plays it; moving onto another key plays that one, and every key passed over on the way, in
    /// order.
    private func harpMove(to p: CGPoint, _ keys: [HarpKey]) {
        guard harpOpen, !keys.isEmpty else { return }
        let layout = keys.map { XyloKeyboard.Key(note: $0.note, sharp: $0.sharp, frame: $0.key) }
        let from = harpLast ?? p
        var last = harpLastKey
        let steps = max(1, min(60, Int((hypot(p.x - from.x, p.y - from.y) / 6).rounded(.up))))
        for s in 1...steps {
            let t = CGFloat(s) / CGFloat(steps)
            let q = CGPoint(x: from.x + (p.x - from.x) * t, y: from.y + (p.y - from.y) * t)
            guard let i = XyloKeyboard.hit(q, in: layout) else { last = nil; continue }
            if keys[i].id != last { last = keys[i].id; strike(keys[i]) }
        }
        harpLast = p; harpLastKey = last
    }

    private func strike(_ k: HarpKey) {
        Xylophone.shared.play(k.note, force: true)
        let id = k.id
        plucked = id; plucks += 1
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(160))
            if plucked == id { plucked = nil }
        }
    }

    /// The nav is drawn: the bar is not put away, or a search is on or being typed (what narrows the outline is
    /// never out of sight).
    nonisolated static func showsNav(hidden: Bool, searching: Bool) -> Bool { !hidden || searching }
    /// An upward drag that is clear enough to count: clearly upward, and more up than sideways. (Turned over, it
    /// puts the bottom bar away.)
    nonisolated static func isBarDismissSwipe(dx: CGFloat, dy: CGFloat) -> Bool { dy < -24 && abs(dy) > abs(dx) * 1.5 }
    /// A drag on the bottom row that puts it away: clearly downward, and more down than sideways.
    nonisolated static func isBottomBarDismissSwipe(dx: CGFloat, dy: CGFloat) -> Bool { isBarDismissSwipe(dx: dx, dy: -dy) }

    /// The header menu: saved views, import and export, and the rest of the app. Its colors are reversed while a filter
    /// is on (filters themselves are picked by typing their names in the search bar).
    private var filterMenu: some View {
        Menu {
            // What to show (Mine, AI, Review…) and the tags are picked in the search bar, by name.
            if filtering {
                Button(role: .destructive) { withAnimation(.snappy(duration: 0.25)) { filter = .all; tagFilter = nil } } label: { Label("Clear filters", systemImage: "xmark") }
                Divider()
            }
            // Saved views: a search and filter, or an item zoomed into, kept under a name. Tap one to return to it.
            let views = savedViews
            if !views.isEmpty {
                Section("Saved views") {
                    ForEach(views) { v in
                        Button { apply(v) } label: { if isCurrent(v) { Label(v.name, systemImage: "checkmark") } else { Text(v.name) } }
                    }
                }
            }
            Button { beginSaveView() } label: { Label("Save this view\u{2026}", systemImage: "bookmark") }
                .disabled(!canSaveView)
            if !views.isEmpty {
                Menu {
                    ForEach(views) { v in
                        Menu(v.name) {
                            Button { beginRename(v) } label: { Label("Rename\u{2026}", systemImage: "pencil") }
                            Button(role: .destructive) { deleteView(v) } label: { Label("Delete", systemImage: "trash") }
                        }
                    }
                } label: { Label("Edit saved views", systemImage: "bookmark.slash") }
            }
            Divider()
            // The whole outline as one file: save the one on screen, or open another in its place.
            Button { finishTyping(); openingOutline = true } label: { Label("Open outline\u{2026}", systemImage: "folder") }
            Button { finishTyping(); savingOutline = true } label: { Label("Save outline\u{2026}", systemImage: "tray.and.arrow.down") }
                .disabled(all.isEmpty)
            // Import a CSV, text or Markdown file (a note exported from Notes, say): it becomes a new item, with the
            // file's lines as its children. Zoomed in, it goes under the zoomed item.
            Button { finishTyping(); importing = true } label: { Label("Import…", systemImage: "square.and.arrow.down") }
            // Export everything (or, zoomed in, the zoomed item): as text, to share to Notes or anywhere; or as a CSV file.
            Menu {
                ShareLink(item: OutlineText(rootID: zoomID), preview: SharePreview(exportName)) { Label("Share as text (Notes…)", systemImage: "note.text") }
                Button { finishTyping(); exportingCSV = true } label: { Label("Save as CSV…", systemImage: "tablecells") }
            } label: { Label("Export", systemImage: "square.and.arrow.up") }
            // The rest of the app (there is no tab bar or sidebar): Inbox opens as a sheet over the outline. Settings
            // does too on iPhone/iPad; on the Mac it is the Settings window (⌘,).
            Divider()
            // What was handed to the AI and what came back.
            Button { finishTyping(); sel.panel = .results } label: {
                let n = JobQueue.shared.unseen.count
                Label(n == 0 ? "Results" : "Results (\(n))", systemImage: "sparkles")
            }
            // Have the AI look over the outline now and recommend tasks (they appear in place, dimmed).
            Button { finishTyping(); JobQueue.shared.suggest() } label: {
                Label(JobQueue.shared.suggesting ? "Recommending tasks\u{2026}" : "Recommend tasks", systemImage: "lightbulb")
            }
            .disabled(JobQueue.shared.suggesting)
            // Everyone tagged on items, with their details and avatars; people are attached to items from an open item.
            Button { finishTyping(); sel.panel = .people } label: { Label("People", systemImage: "person.2") }
            Button { finishTyping(); sel.panel = .inbox } label: {
                let notices = openProposals.filter { $0.type != .new_task && $0.type != .delete }.count
                Label(notices == 0 ? "Inbox" : "Inbox (\(notices))", systemImage: "tray")
            }
            // List or Console grid: the same choice as the switch in the nav.
            Button { finishTyping(); withAnimation(.snappy(duration: 0.3)) { look.displayMode = look.displayMode == .console ? .list : .console } } label: {
                let other: DisplayMode = look.displayMode == .console ? .list : .console
                Label("Show as \(other.label)", systemImage: other.symbol)
            }
            // What was added and deleted lately, shown on the outline itself; deleted items can be brought back.
            // Not listed while it is on: the × in the History bar is the way out.
            if !historyOn {
                Button { finishTyping(); withAnimation(.snappy(duration: 0.22)) { historyOn = true } } label: { Label("History", systemImage: "clock.arrow.circlepath") }
            }
            // The fold button's hold, for where that button is not shown (the Console grid) or a hold is no use.
            Button { finishTyping(); setHarp(!harp) } label: { Label(harp ? "Leave Xylophone Mode" : "Xylophone Mode", systemImage: "pianokeys") }
            #if os(macOS)
            SettingsLink { Label("Settings…", systemImage: "gear") }
            #else
            Button { finishTyping(); sel.panel = .settings } label: { Label("Settings", systemImage: "gear") }
            #endif
        } label: {
            // One of the nav's buttons, with an ellipsis; reversed while a filter is on.
            navGlyph("ellipsis", on: filtering)
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .help(filtering ? "Menu (a filter is on)" : "Menu")
        .accessibilityLabel(filtering ? "Menu, a filter is on" : "Menu")
    }

    /// A quick, mostly horizontal swipe to the left: the "up a level" gesture. Distinct from the slower row pull that outdents.
    nonisolated static func isBackSwipe(_ v: DragGesture.Value) -> Bool {
        let dx = -v.translation.width, dy = v.translation.height
        return dx > 60 && abs(dy) < max(50, dx * 0.5) && v.predictedEndTranslation.width - v.translation.width < -80
    }
    /// Same test from a translation and horizontal velocity (points/s), for the UIKit pan on iPhone/iPad.
    /// `allowSlow`: a long, level swipe counts at any speed (the grid, where a sideways drag means nothing else).
    /// Leftward: `dx` and `vx` are negative for a swipe that counts.
    nonisolated static func isBackSwipe(dx: CGFloat, dy: CGFloat, vx: CGFloat, allowSlow: Bool = false) -> Bool {
        let left = -dx, speed = -vx
        let level = abs(dy) < max(50, left * 0.5)
        return (left > 60 && level && speed > 300) || (allowSlow && left > Self.slowBackDistance && level)
    }
    /// A swipe in from the left edge (Outline and Console): rightward and level, far enough or quick enough.
    nonisolated static func isEdgeSwipeUp(dx: CGFloat, dy: CGFloat, vx: CGFloat) -> Bool {
        dx > 0 && abs(dy) < max(50, dx * 0.6) && (dx > 80 || (dx > 30 && vx > 300))
    }
    /// How far a slow swipe must go to count as back, where slow swipes count.
    nonisolated static let slowBackDistance: CGFloat = 110
    /// The item to go back to from the zoomed one: its parent (nil = the whole outline).
    nonisolated static func backTarget(zoomedParent: UUID?) -> UUID? { zoomedParent }

    /// The grid is on screen (Console theme, no search, filter, History or xylophone).
    private var gridShown: Bool { Self.usesGrid(mode: look.displayMode, searching: searching, filtering: filtering, history: historyOn, harp: harp) }
    /// Back and Forward through where the outline has been zoomed.
    private func historyBack() {
        if case .some(let place) = zoomHistory.goBack(from: zoomPlace, exists: { store.node($0) != nil }) { zoom(to: place, recording: false) }
    }
    private func historyForward() {
        if case .some(let place) = zoomHistory.goForward(from: zoomPlace, exists: { store.node($0) != nil }) { zoom(to: place, recording: false) }
    }
    /// Text is being typed (an item's text or notes, or the search): ⌘← and ⌘→ move in the text then.
    private var typingText: Bool { focused != nil || editRequest != nil || searchFocused || sel.infoID != nil }

    /// Back one level: to the zoomed item's parent, or the whole outline from a top-level item.
    private func backOneLevel() {
        guard let z = zoomID else { return }
        zoom(to: Self.backTarget(zoomedParent: store.node(z)?.parentID))
    }
    private func backSwipeChanged(_ t: CGSize) {
        // The arrow shows in the grid only: in the list a slow drag left on a row outdents it (its own arrow shows).
        guard gridShown, zoomID != nil, drag.id == nil, !tileGestureActive, !harp, t.width < 0, abs(t.width) > abs(t.height) * 1.2 else { if backPull != 0 { backPull = 0 }; return }
        backPull = -t.width
    }
    private func backSwipeEnded(_ isBack: Bool) {
        withAnimation(.snappy(duration: 0.2)) { backPull = 0 }
        if isBack && zoomID != nil && drag.id == nil && !tileGestureActive && !harp { backOneLevel() }
    }
    /// At the right edge while swiping left (up a level): an arrow that slides in with the finger and fills in once far enough.
    @ViewBuilder private var backArrow: some View {
        if backPull > 8 {
            let progress = min(1, backPull / Self.slowBackDistance)
            Image(systemName: "chevron.left")
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(progress >= 1 ? Color.reverseInk : Color.ink)
                .frame(width: 40, height: 40)
                .background(Circle().fill(progress >= 1 ? Color.ink : Color.ink.opacity(0.12)))
                .scaleEffect(0.6 + 0.4 * progress)
                .opacity(Double(progress))
                .offset(x: 40 - 52 * progress)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .animation(.snappy(duration: 0.15), value: progress >= 1)
        }
    }

    /// Zoom into an item (nil = whole outline), animated. A search or filter that is on ends: it shows the whole outline.
    /// `recording`: remember where this came from, for Back (Back and Forward themselves don't).
    private func zoom(to id: UUID?, recording: Bool = true) {
        // Quick notes are not in the outline yet: there is nothing to zoom into there, or out to.
        if let id, id == Node.quickNotesID || (store.node(id).map { store.isInQuickNotes($0) } ?? false) { return }
        if recording { zoomHistory.visit(from: zoomPlace, to: id) }
        endEdit()
        if gridShown { aimCamera(from: zoomID, to: id) } else { camera.fade(zoomPlace, id) }
        let inward = id.map { target in zoomID.map { isInSubtree(target, of: $0) && target != $0 } ?? true } ?? false
        balloon.zoomingIn = inward
        balloon.paging = !gridShown
        balloon.still = false
        // Inward: grow from the item's mark, where it sits on screen now. Outward (or no row on screen): the top mark.
        if inward, let id, let f = drag.frames[id] {
            balloon.origin = CGPoint(x: f.minX + StatusBar.margin + StatusBar.w / 2, y: max(ZoomBalloon.top.y, f.midY - balloon.scrollY - 8))
        } else { balloon.origin = ZoomBalloon.top }
        // Inward overshoots and settles, as a balloon does when it fills; outward lets the air out quickly.
        // In the grid the page moves into the tile, or back out of it, with no bounce.
        withAnimation(Self.zoomAnimation(inward: inward, grid: gridShown)) { endLimits(); zoomID = id; sel.nodeID = nil; sel.infoID = nil }
    }
    /// The + button: a circle with a plus. It makes a quick note.
    private func newItemButton(_ action: @escaping () -> Void) -> some View {
        smallNavButton("plus", label: "Quick Note", help: "Quick note: jot it down now, drag it into the outline later (\u{21E7}\u{2318}N)", action: action)
            .keyboardShortcut("n", modifiers: [.command, .shift])
    }

    /// A new item with the keyboard in it, floating over the outline (see `floatingID`): a quick note, made with +, or
    /// the first item of an empty one. It is a blinking oval until it is tapped or typed in; `tapped`: it was already.
    private func newItem(under parentID: UUID, assignee: Assignee? = nil, tapped: Bool = false) {
        let n = store.create(parentID: parentID, assignee: assignee)
        store.save()
        withAnimation(.snappy(duration: 0.22)) { floatingID = n.id; floatingBare = !tapped; beginEdit(n.id) }
    }
    /// The new item was tapped or typed in: its card and its controls come up around the oval.
    private func openNewItem() { withAnimation(.snappy(duration: 0.22)) { floatingBare = false } }
    /// Deletes a new item that was closed with nothing in it. The outline does this, not the note's row: the row in
    /// the floating card goes away as the note closes, before it can.
    private func discardIfEmpty(_ id: UUID) {
        Task { @MainActor in
            // After the row, on its way out, has saved what was typed and not saved yet.
            try? await Task.sleep(for: .milliseconds(150))
            guard sel.infoID != id, focused != id, editRequest != id, zoomID != id, let n = store.node(id), store.isEmptyItem(n) else { return }
            withAnimation(.snappy(duration: 0.22)) { store.delete(n); store.save() }
        }
    }
    /// The new item: its ordinary row (so everything an open item offers is there), on a raised card once it is tapped
    /// or typed in. Before that, its blinking oval alone.
    private func floatingCard(_ n: Node, kids: [UUID?: [Node]], files: [UUID: [Attachment]], links: [UUID: [ItemLink]], advice: [UUID: [Proposal]], ghosts: [UUID: [Proposal]]) -> some View {
        nodeTree(n, depth: 0, kids: kids, files: files, links: links, advice: advice, ghosts: ghosts, trail: [], context: look.contextColor(0), active: true, tint: floatingBare ? Color.ink : nil)
            .padding(.trailing, 12).padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background { RoundedRectangle(cornerRadius: 16).fill(Color.canvas).opacity(floatingBare ? 0 : 1) }
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(Color.ink.opacity(floatingBare ? 0 : 0.18), lineWidth: 1) }
            .shadow(color: .black.opacity(floatingBare ? 0 : 0.28), radius: 12, y: 4)
            .overlay {
                if floatingBare {
                    Color.clear.contentShape(Rectangle()).onTapGesture { openNewItem() }
                        .accessibilityElement()
                        .accessibilityLabel("New item")
                        .accessibilityHint("Shows its controls")
                        .accessibilityAddTraits(.isButton)
                        .accessibilityAction { openNewItem() }
                }
            }
            .padding(.horizontal, 8).padding(.bottom, 8)
    }
    /// The new item that is floating over the outline now, for as long as it is open.
    private var floatingNote: Node? { floatingID.flatMap { $0 == zoomID ? nil : store.node($0) }.flatMap { pinnedNote($0) ? $0 : nil } }

    /// A quick note or a new item that is open or being typed stays on screen whatever the search and the filters say (a new one
    /// has no text to match yet).
    private func pinnedNote(_ n: Node) -> Bool { (n.isQuickNote || n.id == floatingID) && (sel.infoID == n.id || editRequest == n.id || focused == n.id) }

    /// The quick notes, below the outline, under a rule: items jotted down that have no place yet. Each one's mark
    /// blinks like a cursor until it is placed. Each is an ordinary row, so it
    /// is placed the way any item is moved: hold it and drag it into the outline (how far right picks the level). A
    /// pull to the left, or "Move into Outline" in its menu, sends it to the end of the outline. Search and filters
    /// apply to them as to the outline. In History mode, deleted notes show here and can be brought back.
    @ViewBuilder private func quickNotesSection(kids: [UUID?: [Node]], files: [UUID: [Attachment]], links: [UUID: [ItemLink]], advice: [UUID: [Proposal]], ghosts: [UUID: [Proposal]], history: OutlineHistory?) -> some View {
        let notes = (kids[Node.quickNotesID] ?? []).filter { !limited || pinnedNote($0) || subtreeMatches($0, kids: kids) }
        let tombs = history?.tombs[Node.quickNotesID] ?? []
        if !notes.isEmpty || !tombs.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                // A rule sets the notes apart from the outline above. No label: their blinking marks say what they are.
                Rectangle().fill(Color.ink.opacity(0.12)).frame(height: 1)
                    .padding(.leading, StatusBar.margin).padding(.bottom, 6)
                    .accessibilityElement()
                    .accessibilityLabel("Quick notes, \(notes.count). Hold and drag a note into the outline.")
                    .accessibilityAddTraits(.isHeader)
                if let h = history {
                    ForEach(h.entries(under: Node.quickNotesID, children: notes)) { e in
                        switch e {
                        case .node(let n): nodeTree(n, depth: 0, kids: kids, files: files, links: links, advice: advice, ghosts: ghosts, history: h, trail: [], context: look.contextColor(0), active: true)
                        case .tomb(let t): tombTree(t, depth: 0, history: h)
                        }
                    }
                } else {
                    ForEach(notes) { n in nodeTree(n, depth: 0, kids: kids, files: files, links: links, advice: advice, ghosts: ghosts, trail: [], context: look.contextColor(0), active: true) }
                }
            }
            .padding(.top, 18)
        }
    }

    /// The corner OK: saves all the text on screen, then closes the open item and puts the keyboard away.
    /// The open item's row holds what is being typed (its text and its notes), so the row is asked to save: it
    /// commits the text, then the notes (list lines become child items), then closes itself, in that order, exactly
    /// as its own Done does. Then anything still open is closed here (a row that had scrolled out of view), and the
    /// store is saved.
    private func finishItem() {
        let wasOpen = sel.infoID
        sel.saveRequest += 1
        Task { @MainActor in
            // After the row has answered the request (it does so in the next view update).
            try? await Task.sleep(for: .milliseconds(120))
            // Not if another item has been opened in the meantime.
            if sel.infoID == nil || sel.infoID == wasOpen { finishTyping() }
            store.save()
        }
    }
    /// Nothing at all has been typed into an item: no text and no notes, counting what is in its fields now and not
    /// yet saved. Only such an item is removed when the keyboard leaves it.
    nonisolated static func nothingTyped(title: String, note: String, storedNote: String) -> Bool {
        title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && storedNote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Ends whatever is being typed and puts the keyboard away.
    private func finishTyping() {
        endEdit(); searchFocused = false
        #if os(iOS)
        // Also covers fields this view does not track (an item's notes).
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        #endif
    }

    /// An item is open (its field is showing) or being typed in: the corner "OK" is there to finish with it.
    nonisolated static func showsOK(focused: UUID?, editRequest: UUID?, open: UUID?) -> Bool {
        focused != nil || editRequest != nil || open != nil
    }
    /// The nav's own checkmark: only while something is typed in with no item open. An open item has its OK at the
    /// end of its controls (the nav column can be pushed up under a system strip by the keyboard).
    nonisolated static func navShowsOK(focused: UUID?, editRequest: UUID?, open: UUID?) -> Bool {
        open == nil && (focused != nil || editRequest != nil)
    }
    /// A checkmark ("OK"), bottom right: saves what was typed and closes the open item. Same place and size as the + button.
    private func okButton(_ action: @escaping () -> Void) -> some View {
        smallNavButton("checkmark", label: "Done", help: "Done typing", action: action)
            .accessibilityHint("Saves the text and puts the keyboard away")
    }

    /// The search bar (`SearchBar`), given what is on and what the word being typed could stand for. Type words to match
    /// text, #tag or @person to match tags; the name of a saved view, tag or filter (Mine, AI, Review…) offers it.
    private var searchField: some View {
        SearchBar(text: $search, focused: $searchFocused, prompt: "Search, #tag or view",
                  tokens: searchTokens, choices: searchFocused ? searchChoices : [], clear: closeSearch)
    }
    /// What is on besides the text: the filter, and a saved view's tag.
    private var searchTokens: [SearchBar.Token] {
        var out: [SearchBar.Token] = []
        if filter != .all {
            out.append(.init(id: "filter", icon: filter.icon, label: filter.label) { crossFade(); withAnimation(.snappy(duration: 0.25)) { filter = .all } })
        }
        if let t = tagFilter {
            out.append(.init(id: "tag", label: Tags.label(t)) { crossFade(); withAnimation(.snappy(duration: 0.25)) { tagFilter = nil } })
        }
        return out
    }
    /// The saved views, tags and filters the word being typed begins to name. Views and filters carry the number of
    /// items they show.
    private var searchChoices: [SearchBar.Choice] {
        SearchSuggestion.all(for: search, views: savedViews, tags: allTags, filter: filter).map { s -> SearchBar.Choice in
            switch s {
            case .view(let v):
                let n = count(v)
                return .init(id: s.id, icon: "bookmark", label: v.name, count: n, spoken: "Saved view: \(v.name), \(n) \(n == 1 ? "item" : "items")",
                             pick: { apply(v) }, rename: { beginRename(v) }, delete: { deleteView(v) })
            case .tag(let t):
                return .init(id: s.id, label: Tags.label(t), spoken: "Tag: \(Tags.label(t))",
                             pick: { crossFade(); withAnimation(.snappy(duration: 0.25)) { search = SearchSuggestion.completing(search, with: t) } })
            case .filter(let f):
                let n = count(f, zoom: nil)
                return .init(id: s.id, icon: f.icon, label: f.label, count: n, spoken: "Show: \(f.label), \(n) \(n == 1 ? "item" : "items")",
                             pick: { crossFade(); withAnimation(.snappy(duration: 0.25)) { filter = f; search = SearchSuggestion.droppingWord(search) } })
            }
        }
    }
    /// Turns off everything in the search bar (text, filter, tag) and puts it away: back to where the outline was zoomed.
    private func closeSearch() {
        crossFade()
        withAnimation(.snappy(duration: 0.25)) { endLimits(); searchOpen = false }
        searchFocused = false
    }
    /// Turns off the search text, the filter and the tag.
    private func endLimits() {
        guard limited || !search.isEmpty else { return }
        filter = .all; tagFilter = nil; search = ""; searchOpen = false
    }
    /// The title of the filter that is on, above the outline: its glyph, its name and what it shows. It says what
    /// the glyph on the filter's token means, and what the list below is limited to.
    @ViewBuilder private var filterTitle: some View {
        if filter != .all {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: filter.icon).font(.system(size: 15, weight: .heavy)).foregroundStyle(Color.ink.opacity(0.7))
                Text(filter.label).font(Appearance.shared.font.font(.title3, weight: .bold)).foregroundStyle(Color.ink)
                Text(filter.blurb).font(Appearance.shared.font.font(.footnote)).foregroundStyle(Color.ink.opacity(0.55)).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.leading, StatusBar.margin).padding(.trailing, 12).padding(.top, 2).padding(.bottom, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.canvas)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            .transition(.opacity)
        }
    }

    // MARK: Saved views

    private var savedViews: [SavedView] { SavedView.all(in: workspaceFiles) }
    /// The people on file (avatars on rows and tiles). People only tagged so far are filled in from their tag.
    private var peopleDirectory: PeopleDirectory { peopleCache.directory(files: workspaceFiles) }
    @State private var peopleCache = PeopleCache()
    /// The colors picked for items in their Control Strip (refreshed at the start of `body`).
    @State private var pickedColors = ItemColorCache()
    /// There is something to save: a search, a filter, a tag, or a zoom.
    private var canSaveView: Bool { !SavedView.isPlain(search: search, filter: filter.rawValue, tag: tagFilter, zoomID: zoomID) }
    /// The outline is showing exactly this saved view. A view whose zoomed item is gone counts as not zoomed.
    private func isCurrent(_ v: SavedView) -> Bool {
        var e = v
        e.zoomID = place(of: v)
        return canSaveView && e.matches(search: search, filter: filter.rawValue, tag: tagFilter, zoomID: zoomID)
    }
    /// The item a saved view zooms into, if it is still there. None for a view with a search or filter, which shows the
    /// whole outline (one saved by an earlier version may name an item all the same).
    private func place(of v: SavedView) -> UUID? { v.isLimited ? nil : v.zoomID.flatMap { store.node($0)?.id } }
    private var viewPromptTitle: String { renamingView == nil ? "Save this view" : "Rename saved view" }
    private var viewPromptButton: String { renamingView == nil ? "Save" : "Rename" }
    private var viewPromptMessage: String {
        renamingView == nil ? "Saves the current search and filter, or the item you are in. A view already saved under this name is replaced."
                            : "Another saved view can't have the same name."
    }
    /// Go to a saved view: its search, filter and tag replace the current ones, or it zooms into its item.
    private func apply(_ v: SavedView) {
        finishTyping()
        // An item deleted since the view was saved: the whole outline.
        guard v.isLimited else { zoom(to: place(of: v)); return }
        crossFade()
        withAnimation(.snappy(duration: 0.25)) {
            filter = Filter(rawValue: v.filter) ?? .all
            tagFilter = v.tag
            search = v.search
        }
    }
    private func beginSaveView() {
        finishTyping()
        renamingView = nil
        // Saving again while on a saved view offers its name (which updates it).
        viewName = savedViews.first(where: isCurrent)?.name ?? SavedView.suggestedName(
            search: search, filterLabel: filter == .all ? nil : filter.label, tag: tagFilter,
            zoomTitle: zoomID.flatMap { store.node($0) }.map { $0.title.isEmpty ? "Untitled" : $0.title })
        namingView = true
    }
    private func beginRename(_ v: SavedView) {
        finishTyping()
        renamingView = v; viewName = v.name; namingView = true
    }
    private func commitViewName() {
        if let v = renamingView { store.renameView(v.id, to: viewName) }
        else { store.saveView(name: viewName, search: search, filter: filter.rawValue, tag: tagFilter, zoomID: zoomID) }
        renamingView = nil
        store.save()
    }
    private func deleteView(_ v: SavedView) { store.deleteView(v.id); store.save() }

    /// Puts the keyboard in an item's text, where the item is: in its row, or in the grid in its tile.
    private func beginEdit(_ id: UUID) { sel.nodeID = id; sel.infoID = isTile(id) ? nil : id; editRequest = id }
    /// The item is a tile now: the grid is on screen, and the item is not the one focused on, a new one or a quick note.
    private func isTile(_ id: UUID) -> Bool {
        guard gridShown, id != zoomID, id != floatingID, let n = store.node(id) else { return false }
        return !store.isInQuickNotes(n)
    }
    /// Done: put the keyboard away and close the open item.
    private func endEdit() { editRequest = nil; focused = nil; sel.infoID = nil; sel.nodeID = nil }

    /// Search terms: lowercase words; a leading # or @ means "has this tag" (@ for a person).
    private var searchTerms: [String] { search.lowercased().split(whereSeparator: { $0.isWhitespace }).map(String.init).filter { $0 != "#" && $0 != "@" } }
    private var searching: Bool { !searchTerms.isEmpty }
    private func searchMatches(_ n: Node) -> Bool { searchIndex.matches(n, terms: searchTerms) }
    /// The item has every term: a word in its text, or (for #tag) among its tags. Reads the item directly; the
    /// outline asks the search index (which gives the same answer without lowercasing the text again).
    static func textMatches(_ n: Node, terms: [String]) -> Bool { terms.isEmpty || SearchIndex.Entry(n).matches(terms) }
    /// How many items a filter, tag and search show, under `zoom` (nil = the whole outline). The number on a filter
    /// or a saved view offered in the search bar.
    private func count(_ f: Filter, tag: String? = nil, terms: [String] = [], zoom: UUID?) -> Int {
        let now = Date()
        return all.reduce(0) { c, n in
            if let z = zoom, n.id == z || !isInSubtree(n.id, of: z) { return c }
            if let t = tag, !searchIndex.tags(n).contains(t) { return c }
            return f.includes(n, now: now) && searchIndex.matches(n, terms: terms) ? c + 1 : c
        }
    }
    /// The count for a saved view: what it would show. A view whose zoomed item is gone counts the whole outline.
    private func count(_ v: SavedView) -> Int {
        count(Filter(rawValue: v.filter) ?? .all, tag: v.tag, terms: SavedView.terms(v.search), zoom: place(of: v))
    }
    /// Tags in use across the outline, most used first.
    private var allTags: [String] {
        var count: [String: Int] = [:]
        for n in all { for t in searchIndex.tags(n) { count[t, default: 0] += 1 } }
        return count.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.map(\.key)
    }
    private func matches(_ n: Node) -> Bool {
        if !searchMatches(n) { return false }
        if n.isProject { return true }
        if let t = tagFilter, !searchIndex.tags(n).contains(t) { return false }
        if filter == .all { return tagFilter == nil || n.state != .done }
        return filter.includes(n)
    }
    private func subtreeMatches(_ n: Node, kids: [UUID?: [Node]]) -> Bool { matches(n) || (kids[n.id] ?? []).contains { subtreeMatches($0, kids: kids) } }

    /// `active`: the item's project is active (paused and archived projects don't run).
    /// A deleted item (History mode) and the deleted items that were under it.
    private func tombTree(_ t: HistoryRow, depth: Int, history: OutlineHistory, trail: [Color] = []) -> AnyView {
        AnyView(VStack(alignment: .leading, spacing: 0) {
            TombRow(row: t, depth: depth) { withAnimation(.snappy(duration: 0.22)) { store.reinstate(t.id); store.save() } }
                .background { RailLines(trail: trail) }
            ForEach(history.tombs[t.id] ?? []) { c in tombTree(c, depth: depth + 1, history: history, trail: trail) }
        })
    }

    /// The outline is a grid of tiles: in the Console display mode (whatever the colors), unless a search, a filter,
    /// History or xylophone mode is on (those show matches at every level, as a list).
    nonisolated static func usesGrid(mode: DisplayMode, searching: Bool, filtering: Bool, history: Bool, harp: Bool) -> Bool {
        mode == .console && !searching && !filtering && !history && !harp
    }
    private var moveSheetShown: Binding<Bool> {
        Binding(get: { moveSheetID != nil }, set: { if !$0 { moveSheetID = nil } })
    }
    /// One step of the Move controls, animated, with the outline's sound for it.
    private func stepMove(_ n: Node, _ step: StepMove) {
        withAnimation(.snappy(duration: 0.28)) { if store.step(n, step) { store.save() } }
        Xylophone.shared.play(OutlinePitch.depth(step == .out ? 0 : step == .into ? 2 : 1))
    }
    /// The item's text is being typed in, or is about to be: in the grid, its tile's title is a field.
    private func isTyped(_ id: UUID) -> Bool { focused == id || editRequest == id }
    /// Command-Return in a tile: a new item after it, ready to type in its own tile.
    private func addTile(after n: Node) {
        let created = store.create(parentID: n.parentID, assignee: n.isProject ? nil : n.assignee, position: n.position + 1)
        store.save()
        withAnimation(.snappy(duration: 0.22)) { beginEdit(created.id) }
    }

    /// How a zoom moves. Into an item: a balloon's overshoot in the list, none in the grid. Out: quick, no bounce.
    nonisolated static func zoomAnimation(inward: Bool, grid: Bool) -> Animation {
        grid ? .smooth(duration: 0.55) : inward ? .bouncy(duration: 0.5, extraBounce: 0.18) : .snappy(duration: 0.32)
    }
    /// Whether that zoom bounces (for tests).
    nonisolated static func zoomBounces(inward: Bool, grid: Bool) -> Bool { inward && !grid }

    /// Where the grid starts, from the left edge: the same at every level, so a level's page takes the grid's place.
    /// Under a focused item its tiles are further in, inside the item's page.
    nonisolated static let gridIndent: CGFloat = 16

    /// The Console theme's outline: the zoomed item (if any) as its own row at the top, then the items at this level
    /// as tiles. Tap a tile to move into it. A new item is typed in its own tile.
    /// `grid` false (the Outline, inside an item): the same path and title card, with the item's rows under them in
    /// place of the tiles. Switching mode swaps only that part.
    @ViewBuilder private func consoleGrid(zoomed: Node?, roots: [Node], kids: [UUID?: [Node]], files: [UUID: [Attachment]], links: [UUID: [ItemLink]], advice: [UUID: [Proposal]], ghosts: [UUID: [Proposal]], grid: Bool = true, history: OutlineHistory? = nil) -> some View {
        let items = zoomed.map { kids[$0.id] ?? [] } ?? roots
        let level = zoomed == nil ? 0 : 1
        // Paused and archived projects don't run.
        let zoomActive = zoomed.map { store.project(of: $0).projectStatus == .active }
        // (The path is above this, in `outlineRows`: it is the same on every page.)
        VStack(alignment: .leading, spacing: 10) {
            if let z = zoomed {
                // The item's page, apart from its tiles: its own card (title, then date, notes and files; the path above
                // stops at its parent) and, in the Outline, its rows. One piece, so that a zoom between an item and one
                // inside it moves it as one: the balloon in the Outline, a fade over the Console's tiles.
                VStack(alignment: .leading, spacing: 10) {
                    nodeTree(z, depth: 0, kids: kids, files: files, links: links, advice: advice, ghosts: ghosts, history: history, trail: [], context: look.contextColor(0), active: zoomActive ?? true, showChildren: false, focusCard: true, tint: pageColor(z, kids: kids))
                    if !grid {
                        // Outline <-> Console: only the children change, so only they move.
                        childRows(of: z, kids: kids, files: files, links: links, advice: advice, ghosts: ghosts, history: history, active: zoomActive ?? true)
                            .transition(Self.modeSwap)
                    }
                }
                .id("page-\(z.id)")
                .transition(ZoomOrSwap(balloon: balloon))
                .zIndex(1)   // read over the outer level's tiles as they go by
            }
            if grid || zoomed == nil {
            // The level's tiles. A zoom swaps one level for another; both are drawn while it runs, in the same place
            // and moving as one (ConsoleZoom.swift), the deeper one in front.
            ZStack(alignment: .topLeading) {
                consoleLevel(zoomed: zoomed, items: items, kids: kids, files: files, links: links, suggested: zoomed.map { ghosts[$0.id]?.count ?? 0 } ?? 0)
                    .id("level-\(zoomed?.id.uuidString ?? "top")")
                    .transition(ConsoleZoomTransition(camera: camera, level: zoomed?.id))
                    .zIndex(Double(zoomBase + level))
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .geometryGroup()   // the level on its way out moves with this place, not where it was
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { w in
                guard w > 0, abs(w - consoleWidth) > 0.5 else { return }
                consoleWidth = w
                // The places of tiles not on screen now were for the old width.
                tileFrames = tileFrames.filter { store.node($0.key)?.parentID == zoomID }
            }
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named("outline")).minY } action: { y in
                if abs(y - consoleTop) > 0.5 { consoleTop = y }
            }
            .contentShape(Rectangle())
            .modifier(ConsolePinch { spread, at in consolePinched(spread: spread, at: at) })
            .onGeometryChange(for: CGPoint.self) { $0.frame(in: .named(ConsolePath.space)).origin } action: { gridOrigin = $0 }
            .padding(.leading, Self.gridIndent)
            .transition(Self.modeSwap)
            }
            // Tasks the AI recommends here, after the tiles: keep one or dismiss it.
            if let z = zoomed {
                ForEach(ghosts[z.id] ?? []) { g in
                    GhostRow(proposal: g, depth: 1,
                             onAccept: { withAnimation(.snappy(duration: 0.22)) { try? store.accept(g); store.save() } },
                             onDismiss: { withAnimation(.snappy(duration: 0.22)) { store.dismiss(g); store.save() } })
                }
            }
        }
        // Coming from the list with a row open: a tile has no open state, so nothing is left marked as open.
        .onAppear { if grid, let id = sel.infoID, isTile(id) { sel.infoID = nil } }
        .onChange(of: grid) { _, tiles in if tiles, let id = sel.infoID, isTile(id) { sel.infoID = nil } }
    }

    /// Outline to Console and back, inside an item: what is under the item fades and settles into place. The path,
    /// the title card, the screen's color and the nav are the same in both modes and don't move.
    static var modeSwap: AnyTransition { .opacity.combined(with: .scale(scale: 0.97, anchor: .top)) }

    /// The height left on screen for a level's tiles, under the path and the title card.
    private var consoleRoom: CGFloat { max(0, viewHeight - Self.bottomBarPadding - consoleTop) }

    /// The place an item's page is arranged for: about what is left under its path and title. Not `consoleRoom`, which
    /// differs from item to item: the page and the miniature in the item's tile must come out the same.
    private var consolePlace: CGSize { CGSize(width: consoleWidth, height: viewHeight > 0 ? max(200, viewHeight - 130) : 0) }

    /// The tiles of one level. At the top they are a grid; inside an item they are the pieces that were drawn in its
    /// tile, in the same arrangement, on a page of the tile's shape and color, each now in a color of its own.
    private func consoleLevel(zoomed: Node?, items: [Node], kids: [UUID?: [Node]], files: [UUID: [Attachment]], links: [UUID: [ItemLink]], suggested: Int = 0) -> some View {
        // Sized by what is under each item (the item with the most under it here is the biggest tile), unless sized
        // by hand. A tile being dragged shows as an empty slot where it would land, the others making room, and
        // the tile itself floats over the grid under the pointer.
        let tiles = Array(items.enumerated())
        let most = tiles.map { Self.childCount(of: $0.element.id, kids: kids) }.max() ?? 0
        let shape = look.tileShape
        let byID = Dictionary(tiles.map { ($0.element.id, $0) }, uniquingKeysWith: { a, _ in a })
        let baseOrder = tiles.map(\.element.id)
        let order = tileDrag.map { d in d.order.filter { byID[$0] != nil } + baseOrder.filter { !d.order.contains($0) } } ?? baseOrder
        let shown = order.compactMap { byID[$0] }
        let sizing = shown.map { tileSpan($0.element.id, kids: kids, most: most) }
        let weights = shown.map { Treemap.weight(count: Self.childCount(of: $0.element.id, kids: kids)) * tileWeight($0.element.id) }
        let page: Color? = zoomed.map { _ in screenColor(kids: kids) }
        let pageSlot: Int? = zoomed.map { colorSlot($0, kids: kids) }
        let plan = ConsoleDepth.page(weights, in: consolePlace)
        // The tiles fill the screen on every page. Quick notes are listed below them, a scroll away: they never
        // change the tiles' size.
        let room = consoleRoom
        let height = plan.height(filling: room)
        let corners: [UUID: TileNest.Radii] = page == nil ? [:] : Dictionary(zip(shown, plan.units).map { ($0.element.id, ConsoleDepth.radii($1, page: shape.radii)) }, uniquingKeysWith: { a, _ in a })
        let layout: AnyLayout = page != nil
            ? AnyLayout(ConsolePageLayout(units: plan.units, height: height))
            : shape == .rectangle ? AnyLayout(ConsolePageLayout(units: plan.units, height: height, gutter: 2)) : AnyLayout(MosaicLayout(room: room))
        return layout {
            ForEach(shown, id: \.element.id) { i, n in
                placedTile(n, fill: tileColor(n, slot: childSlot(n, of: pageSlot, index: i)), kids: kids, info: tileInfo(n, kids: kids, files: files, links: links), shape: shape, radii: corners[n.id], page: page, order: baseOrder, most: most)
            }
        }
        .animation(.snappy(duration: 0.3), value: tiles.map { Self.childCount(of: $0.element.id, kids: kids) })
        .animation(TileMotion.reflow, value: order)
        .animation(TileMotion.resize, value: sizing)
        .animation(TileMotion.resize, value: tileResize?.weight)
        // The item's own layer of color: the tile that was moved into, now the size of the page.
        // The item's own layer of color is the whole screen's (`pageBackdrop`). An item with nothing at all behind its
        // title shows a new item's blinking oval where its first item would go, until that item is being written.
        .overlay(alignment: .topLeading) {
            if let zoomed, floatingNote?.parentID != zoomed.id, Self.showsEmptyCursor(children: items.count, notes: zoomed.isProject ? zoomed.goal : zoomed.notes,
                                                 files: files[zoomed.id]?.count ?? 0, links: links[zoomed.id]?.count ?? 0,
                                                 hasResult: zoomed.artifact != nil, suggested: suggested) {
                emptyCursor(under: zoomed)
            }
        }
        .coordinateSpace(name: Self.tileSpace)
        .overlay(alignment: .topLeading) {
            if let d = tileDrag, let t = byID[d.id] { floatingTile(t.element, fill: tileColor(t.element, slot: childSlot(t.element, of: pageSlot, index: t.offset)), drag: d, kids: kids, info: tileInfo(t.element, kids: kids, files: files, links: links), most: most, shape: shape, radii: corners[d.id], page: page) }
        }
        .sensoryFeedback(.selection, trigger: tileDrag?.order)
        .sensoryFeedback(.impact(weight: .light), trigger: tileDrag?.into) { _, new in new != nil }
        .sensoryFeedback(.selection, trigger: tileResize.map { [$0.span, Int($0.weight * 20)] })
    }

    /// The cursor is for an item with really nothing behind its title: no items under it, and no notes, files, links,
    /// result from the AI or suggestions either. With any of those the page is not empty, and says so by itself.
    nonisolated static func showsEmptyCursor(children: Int, notes: String, files: Int, links: Int, hasResult: Bool, suggested: Int) -> Bool {
        children == 0 && files == 0 && links == 0 && !hasResult && suggested == 0
            && notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// The page of an item with nothing under it: a new item's oval, blinking. Tap it to write the first item here.
    private func emptyCursor(under z: Node) -> some View {
        Button {
            guard !tileGestureActive else { return }
            newItem(under: z.id, assignee: z.isProject ? nil : z.assignee, tapped: true)
        } label: {
            StatusBar(state: .unset, assignee: .unassigned, isProject: false)
                .modifier(CursorBlink())
                .padding(.top, 4)
                .frame(width: 60, height: 44, alignment: .topLeading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Nothing here yet: add an item")
        .accessibilityLabel("Nothing here yet. Add an item")
    }

    /// A tile in its place in the level: its size for the layout, its frame for drags and the zoom.
    private func placedTile(_ n: Node, fill: Color, kids: [UUID?: [Node]], info: ConsoleTileInfo, shape: ConsoleTileShape, radii: TileNest.Radii?, page: Color?, order: [UUID], most: Int) -> some View {
        let span = tileSpan(n.id, kids: kids, most: most)
        // The dragged tile stays in place (hidden, so its drag goes on) behind its slot.
        let lifted = tileDrag?.id == n.id
        return consoleTile(n, fill: fill, kids: kids, info: info, span: span, shape: shape, radii: radii, page: page, order: order, most: most)
            .opacity(lifted ? 0 : 1)
            .overlay { if lifted { TileSlot(outline: ConsoleTileShape.outline(radii ?? shape.radii)) } }
            .layoutValue(key: TileSpanKey.self, value: span)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.tileSpace)) } action: { tileFrames[n.id] = $0 }
    }

    /// The header's path as drawn: each step in its item's own color.
    private func consolePath(_ trail: [UUID], zoomed: Node?, kids: [UUID?: [Node]]) -> some View {
        // The steps above the item on screen; the item itself is the card under the path.
        let steps: [ConsolePath.Step] = trail.dropLast().compactMap { id in
            store.node(id).map { ConsolePath.Step(id: id, title: $0.title, done: $0.isChecked, color: pageColor($0, kids: kids)) }
        }
        return ConsolePath(steps: steps, go: { id in if !tileGestureActive, id != zoomID { zoom(to: id) } }, target: tileDrag.flatMap { $0.landing == nil ? $0.path : nil }, placed: { pathFrames[$0] = $1 })
        .sensoryFeedback(.impact(weight: .light), trigger: tileDrag?.path) { _, new in new != nil }
    }

    /// The items from the top level down to `id`, `id` last. Empty for the whole outline.
    private func path(to id: UUID?) -> [UUID] {
        var path: [UUID] = []
        var next = id
        while let x = next, path.count < 64 { path.insert(x, at: 0); next = store.node(x)?.parentID }
        return path
    }

    /// The color of a zoomed item's page: the item's own, as its tile had on the level above.
    private func pageColor(_ z: Node, kids: [UUID?: [Node]]) -> Color { tileColor(z, slot: colorSlot(z, kids: kids)) }

    /// Which of the scheme's colors an item has in the Console, the same as a tile and as a page. At the top level,
    /// by position; below, by position too, counted on from its parent's, so an item's tiles are an assortment and
    /// none has the color of the page it is on. A color picked for an item takes the place of the one by position.
    private func colorSlot(_ n: Node, kids: [UUID?: [Node]]) -> Int {
        var path: [Node] = [n]
        while let id = path[0].parentID, let up = store.node(id), path.count < 64 { path.insert(up, at: 0) }
        var slot: Int? = nil
        for x in path {
            let index = kids[x.parentID]?.firstIndex { $0.id == x.id } ?? 0
            slot = childSlot(x, of: slot, index: index)
        }
        return slot ?? 0
    }
    /// One item's slot, given its parent's: the one of the color picked for it, else by position.
    private func childSlot(_ n: Node, of parent: Int?, index: Int) -> Int {
        if let picked = pickedColors[n.id] { return look.colorSlot(showing: picked) }
        return ConsoleDepth.colorSlot(parent: parent, index: index, colors: look.contextCount)
    }
    /// A tile's color: the scheme's color for its slot, strength by status, darkness by holder.
    private func tileColor(_ n: Node, slot: Int) -> Color {
        look.itemColor(depth: slot, state: n.isProject ? .todo : n.state, assignee: n.isProject ? .human : n.assignee)
    }

    /// Two fingers on the grid: spread on a tile to move into it, pinch to move out a level.
    private func consolePinched(spread: Bool, at p: CGPoint) {
        guard drag.id == nil, !harp, tileDrag == nil, tileResize == nil else { return }
        if spread {
            guard let hit = store.children(of: zoomID).first(where: { tileFrames[$0.id]?.contains(p) == true }) else { return }
            zoom(to: hit.id)
        } else if zoomID != nil { backOneLevel() }
    }

    /// Tells the camera where the inner level's page sits on the outer one, for a zoom from `from` to `to`.
    private func aimCamera(from: UUID?, to: UUID?) {
        guard !reduceMotion, from != to else { camera.fade(from, to); return }
        let inner: UUID, outer: UUID?
        if let to, from.map({ isInSubtree(to, of: $0) }) ?? true { inner = to; outer = from }
        else if let from, to.map({ isInSubtree(from, of: $0) }) ?? true { inner = from; outer = to }
        else { camera.fade(from, to); return }   // neither is inside the other
        // From the outer level down to the inner item.
        var path: [UUID] = []
        var next: UUID? = inner
        while let id = next, id != outer, path.count < 64 { path.insert(id, at: 0); next = store.node(id)?.parentID }
        let kids = childrenMap
        let scale: (UUID) -> Double = { TileSizes.shared.weight($0) ?? 1 }
        func page(_ id: UUID) -> CGRect {
            CGRect(x: 0, y: 0, width: consoleWidth, height: ConsoleDepth.page(TileNest.weights(under: id, kids: kids, scale: scale), in: consolePlace).height(filling: consoleRoom))
        }
        /// Where `child` sits in its parent, drawn in `container`.
        func piece(_ child: UUID, of parent: UUID, in container: CGRect, gutter: CGFloat) -> CGRect? {
            guard let i = kids[parent]?.firstIndex(where: { $0.id == child }) else { return nil }
            let w = TileNest.weights(under: parent, kids: kids, scale: scale)
            return ConsoleDepth.place(ConsoleDepth.page(w, in: consolePlace).units[i], in: container, gutter: gutter)
        }
        // The first step is a tile on the outer level; each one after it is a piece inside the last.
        var far: CGRect? = nil
        for (i, id) in path.enumerated() {
            if i > 0 { far = far.flatMap { piece(id, of: path[i - 1], in: $0, gutter: TileNest.gutter) } }
            else if let outer { far = piece(id, of: outer, in: page(outer), gutter: ConsoleDepth.gutter) }
            else { far = tileFrames[id] }
        }
        camera.set(outer: outer, inner: inner, near: page(inner), far: far)
    }

    /// One tile, in its color (`fill`, see `tileColor`). `page`: the color of the zoomed item's page it is on, if any.
    private func consoleTile(_ n: Node, fill: Color, kids: [UUID?: [Node]], info: ConsoleTileInfo = ConsoleTileInfo(), span: Int = 1, shape: ConsoleTileShape = .rounded, radii: TileNest.Radii? = nil, page: Color? = nil, order: [UUID] = [], most: Int = 0) -> some View {
        let done = n.isChecked
        let grip = hoveredTile == n.id || tileResize?.id == n.id
        let typed = isTyped(n.id)
        let holdsMore = n.due != nil || n.artifact != nil || info.attachments > 0 || info.links > 0
        let tile = ConsoleTile(title: n.title, count: Self.childCount(of: n.id, kids: kids), done: done, ai: n.assignee == .ai, due: n.due, fill: fill, span: span, shape: shape, radii: radii, page: page, info: info,
                        people: peopleDirectory.people(on: n),
                        editor: typed ? AnyView(TileTitleField(node: n, store: store, focused: $focused, editRequest: $editRequest, saveRequest: sel.saveRequest,
                                                               holdsMore: holdsMore, onDone: { endEdit() }, onNew: { addTile(after: n) })) : nil,
                        offersTitleFor: n.id)
        return Group {
            if typed { tile } else {
                Button { if !tileGestureActive { zoom(to: n.id) } } label: { tile }.buttonStyle(ConsoleTileButtonStyle())
            }
        }
        // The title does not fit: a shorter one is offered on the tile (Views/TileTitle.swift).
        .overlayPreferenceValue(TileTitleOfferKey.self) { offer in
            if let offer {
                GeometryReader { g in
                    let r = g[offer.bounds]
                    TileTitleBar(text: offer.text) {
                        guard !tileGestureActive else { return }
                        withAnimation(.snappy(duration: 0.22)) { store.shorten(n, from: offer.title, to: offer.text) }
                    } dismiss: {
                        guard !tileGestureActive else { return }
                        withAnimation(.snappy(duration: 0.22)) { TitleSuggestions.shared.dismiss(n.id, title: offer.title) }
                    }
                    .frame(width: r.width, height: r.height)
                    .offset(x: r.minX, y: r.minY)
                }
            }
        }
        // The tile a dragged tile would go into if let go now: ringed, a little bigger.
        .overlay { if intoTarget == n.id { TileIntoMark(outline: ConsoleTileShape.outline(radii ?? shape.radii), ink: PanelPalette.text(on: fill)).transition(.opacity) } }
        .scaleEffect(intoTarget == n.id ? 1.04 : 1)
        .animation(TileMotion.lift, value: intoTarget == n.id)
        // Drag a tile to put it somewhere else among the tiles or into another (a finger holds a moment first).
        .modifier(TilePan(touch: false, began: { if !typed { tileDragBegan(n.id, at: $0, order: order) } },
                          changed: { tileDragChanged($0) }, ended: { tileDragEnded(n, cancelled: $0) }))
        // A to-do's check box, in the tile's bottom left corner: its own button, so checking it does not open the tile.
        .overlay(alignment: .bottomLeading) {
            if n.isTodo {
                Button {
                    guard !tileGestureActive else { return }
                    withAnimation(.snappy(duration: 0.2)) { _ = store.setChecked(n, !done) }
                    store.save()
                } label: { Color.clear.frame(width: ConsoleTile.checkTouch, height: ConsoleTile.checkTouch).contentShape(Rectangle()) }
                    .buttonStyle(.plain)
                    .help(done ? "Uncheck" : "Check off")
                    .accessibilityLabel(TodoBox.label(done) + ": " + n.title)
                    .accessibilityHint(done ? "Clears the check box" : "Checks the item off")
            }
        }
        // Its bottom-right corner: drag to make it bigger or smaller.
        .overlay(alignment: .bottomTrailing) {
            if grip && tileDrag == nil {
                TileResizeGrip(ink: PanelPalette.text(on: fill))
                    .modifier(TilePan(touch: true, first: true, began: { _ in tileResizeBegan(n.id, kids: kids, most: most) },
                                      changed: { tileResizeChanged($0) }, ended: { _ in tileResizeEnded() }))
                    .transition(.opacity)
            }
        }
        .onHover { inside in
            withAnimation(.easeOut(duration: 0.15)) { hoveredTile = inside ? n.id : (hoveredTile == n.id ? nil : hoveredTile) }
        }
        .modifier(FileDrop(nodeID: n.id))   // files, photos and links dropped on a tile go on its item
        .contextMenu {
            Button { zoom(to: n.id) } label: { Label("Open", systemImage: "arrow.up.left.and.arrow.down.right") }
            Menu {
                ForEach(StepMove.allCases, id: \.self) { step in
                    Button { stepMove(n, step) } label: { Label(step.label, systemImage: step.symbol) }
                        .disabled(store.stepTarget(n, step) == nil)
                }
                Divider()
                Button { finishTyping(); moveSheetID = n.id } label: { Label("Move To\u{2026}", systemImage: MovePicker.symbol) }
            } label: { Label("Move", systemImage: MovePicker.symbol) }
            if TileSizes.shared.hasSize(n.id) {
                Button { withAnimation(TileMotion.resize) { TileSizes.shared.reset(n.id) } } label: {
                    Label("Automatic Size", systemImage: "arrow.up.left.and.down.right.magnifyingglass")
                }
            }
            Button { beginEdit(n.id) } label: { Label("Rename", systemImage: "character.cursor.ibeam") }
            Button { sel.promptID = n.id } label: { Label("Apply a Prompt\u{2026}", systemImage: PromptBrief.symbol) }
                .disabled(n.title.trimmingCharacters(in: .whitespaces).isEmpty || JobQueue.shared.isLive(n.id))
            Button { toggleTodo(n) } label: { Label(!n.isTodo ? "Make a To-Do" : n.due == nil ? "Not a To-Do" : "Not a To-Do (Removes Its Date)", systemImage: Store.todoSymbol) }
            Button(role: .destructive) {
                if (kids[n.id] ?? []).isEmpty { store.delete(n, keepChildren: false); store.save() } else { sel.deleteAskID = n.id }
            } label: { Label("Delete", systemImage: "trash") }
        }
        .id(n.id)   // scroll target for reveal()
    }

    /// Makes a tile's item a to-do, or an ordinary item again.
    private func toggleTodo(_ n: Node) {
        withAnimation(.snappy(duration: 0.2)) { store.setTodo(n, !n.isTodo) }
        store.save()
    }

    /// What a tile shows about its item: attachments, links, notes, status, and the items under it for its nest.
    private func tileInfo(_ n: Node, kids: [UUID?: [Node]], files: [UUID: [Attachment]], links: [UUID: [ItemLink]]) -> ConsoleTileInfo {
        let under = kids[n.id] ?? []
        return ConsoleTileInfo(attachments: files[n.id]?.count ?? 0, links: links[n.id]?.count ?? 0,
                               notes: !n.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                               state: n.isProject ? .unset : n.state, todo: n.isTodo, needsYou: n.isYourTurn,
                               doneKids: under.filter { $0.state == .done }.count,
                               openTodos: Self.openTodos(under: n.id, kids: kids),
                               nest: TileNest.items(under: n.id, kids: kids, page: consolePlace, scale: { tileWeight($0) }),
                               nestPage: consolePlace)
    }

    /// The coordinate space of the Console grid's tiles.
    nonisolated static let tileSpace = "consoleTiles"
    /// A tile drag or resize is going on, or just ended (its tap and the page's swipe are not acted on).
    private var tileGestureActive: Bool {
        tileDrag != nil || tileResize != nil || Date().timeIntervalSince(tileGestureEnded) < 0.35
    }
    /// The tile the dragged tile would go into if let go now (none once it has been let go).
    private var intoTarget: UUID? { tileDrag.flatMap { $0.landing == nil ? $0.into : nil } }
    /// A tile's span: as its corner is being dragged, as set by hand, or by what is under it.
    private func tileSpan(_ id: UUID, kids: [UUID?: [Node]], most: Int) -> Int {
        if let r = tileResize, r.id == id { return r.span }
        return TileSizes.shared.span(id) ?? TileMosaic.span(count: Self.childCount(of: id, kids: kids), maxCount: most, columns: TileMosaic.maxSpan)
    }
    /// A tessellation tile's area scale: as its corner is being dragged, as set by hand, or 1.
    private func tileWeight(_ id: UUID) -> Double {
        if let r = tileResize, r.id == id { return r.weight }
        return TileSizes.shared.weight(id) ?? 1
    }

    /// The dragged tile, over the grid: it follows the pointer, lifted (a little bigger, with a shadow), and settles
    /// into its slot when let go.
    private func floatingTile(_ n: Node, fill: Color, drag d: TileDragState, kids: [UUID?: [Node]], info: ConsoleTileInfo, most: Int, shape: ConsoleTileShape, radii: TileNest.Radii?, page: Color?) -> some View {
        let frame = d.landing ?? d.start.offsetBy(dx: d.translation.width, dy: d.translation.height)
        return ConsoleTile(title: n.title, count: Self.childCount(of: n.id, kids: kids), done: n.isChecked,
                           ai: n.assignee == .ai, due: n.due, fill: fill, span: tileSpan(n.id, kids: kids, most: most), shape: shape, radii: radii, page: page, info: info,
                           people: peopleDirectory.people(on: n))
            .frame(width: frame.width, height: frame.height)
            .scaleEffect(d.lifted ? 1.05 : 1)
            .rotationEffect(.degrees(d.lifted ? min(2, max(-2, d.translation.width / 80)) : 0))
            .shadow(color: .black.opacity(d.lifted ? 0.28 : 0), radius: d.lifted ? 18 : 0, y: d.lifted ? 10 : 0)
            .opacity(d.landing != nil && (d.into != nil || d.path != nil) ? 0 : 1)   // dropped into a tile or on the path: it shrinks into it and fades
            .offset(x: frame.minX, y: frame.minY)
            .allowsHitTesting(false)
    }

    private func tileDragBegan(_ id: UUID, at grab: CGPoint, order: [UUID]) {
        guard tileDrag == nil, tileResize == nil, let start = tileFrames[id] else { return }
        finishTyping()
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t) { tileDrag = TileDragState(id: id, start: start, grab: grab, order: order) }
        withAnimation(TileMotion.lift) { tileDrag?.lifted = true }
        Xylophone.shared.play(OutlinePitch.depth(1))
    }
    private func tileDragChanged(_ translation: CGSize) {
        guard var d = tileDrag, d.landing == nil else { return }
        d.translation = translation
        let center = CGPoint(x: d.start.midX + translation.width, y: d.start.midY + translation.height)
        // The finger or pointer on a step of the path above: it would go to that level, whatever tile it is over.
        d.path = pathStep(at: d.pointer)
        // Over another tile's middle: it would go into that tile. Resting on another tile's edge: after a moment
        // the tiles make room for it there (a drag passing over on its way elsewhere moves nothing).
        switch d.path != nil ? nil : TileArrange.drop(for: center, dragged: d.id, order: d.order, frames: tileFrames) {
        case .into(let id):
            d.into = id; d.beside = nil
        case .beside(let id):
            d.into = nil
            if d.beside != id { d.beside = id; waitToMakeRoom(beside: id) }
        case nil:
            d.into = nil; d.beside = nil
        }
        if d.beside == nil { tileBesideWait?.cancel(); tileBesideWait = nil }
        var t = Transaction(); t.disablesAnimations = true   // the tile follows the pointer exactly; the others ease
        withTransaction(t) { tileDrag = d }
    }
    /// The step of the path at `p` (in the grid) that a tile here can be dropped on: any but the last, the item the
    /// tiles are already in.
    private func pathStep(at p: CGPoint) -> PathDrop? {
        guard zoomID != nil else { return nil }
        let steps = [PathDrop.top] + path(to: zoomID).dropLast().map { PathDrop.item($0) }
        return TileArrange.pathDrop(at: CGPoint(x: p.x + gridOrigin.x, y: p.y + gridOrigin.y), steps: steps, frames: pathFrames)
    }
    /// After the dragged tile has rested on tile `id`'s edge a moment, it takes that tile's place (the others ease
    /// over to make room), unless it has moved off by then.
    private func waitToMakeRoom(beside id: UUID) {
        tileBesideWait?.cancel()
        tileBesideWait = Task { @MainActor in
            try? await Task.sleep(for: TileArrange.besideDelay)
            guard !Task.isCancelled, var d = tileDrag, d.landing == nil, d.beside == id,
                  let i = d.order.firstIndex(of: id) else { return }
            // `beside` stays this tile, so the two don't trade back while the pointer is still over it.
            d.order = TileArrange.moving(d.id, to: i, in: d.order)
            tileDrag = d
        }
    }
    /// Let go: the tile settles into its slot, then the item takes that place among its siblings (undoable).
    private func tileDragEnded(_ n: Node, cancelled: Bool) {
        guard let d = tileDrag, d.landing == nil else { return }
        tileGestureEnded = Date()
        tileBesideWait?.cancel(); tileBesideWait = nil
        if !cancelled, let step = d.path, let frame = pathFrames[step] {
            // On a step of the path: it shrinks into that step, then the item becomes the last one at that level.
            let landing = frame.offsetBy(dx: -gridOrigin.x, dy: -gridOrigin.y).insetBy(dx: frame.width * 0.3, dy: frame.height * 0.3)
            withAnimation(TileMotion.drop, completionCriteria: .logicallyComplete) {
                tileDrag?.landing = landing
                tileDrag?.lifted = false
            } completion: {
                var t = Transaction(); t.disablesAnimations = true
                withTransaction(t) {
                    if let node = store.node(d.id), store.moveToEnd(node, under: step.parentID) { store.save() }
                    tileDrag = nil
                }
                tileGestureEnded = Date()
            }
            return
        }
        let into = cancelled ? nil : d.into.flatMap { id in tileFrames[id].map { (id, $0) } }
        if case let (target, frame)? = into {
            // Into another tile: it shrinks into that tile's middle, then the item becomes that item's last child.
            let landing = frame.insetBy(dx: frame.width * 0.4, dy: frame.height * 0.4)
            withAnimation(TileMotion.drop, completionCriteria: .logicallyComplete) {
                tileDrag?.landing = landing
                tileDrag?.lifted = false
            } completion: {
                var t = Transaction(); t.disablesAnimations = true
                withTransaction(t) {
                    if let node = store.node(d.id) {
                        try? store.move(node, to: target, position: store.children(of: target).count)
                        store.save()
                    }
                    tileDrag = nil
                }
                tileGestureEnded = Date()
            }
            return
        }
        let order = cancelled ? [] : d.order
        let landing = cancelled ? d.start : (tileFrames[d.id] ?? d.start)
        withAnimation(TileMotion.drop, completionCriteria: .logicallyComplete) {
            tileDrag?.landing = landing
            tileDrag?.lifted = false
        } completion: {
            var t = Transaction(); t.disablesAnimations = true
            withTransaction(t) {
                if !order.isEmpty, let node = store.node(d.id) {
                    let siblings = store.children(of: node.parentID).map(\.id)
                    let position = TileArrange.siblingPosition(of: d.id, order: order, siblings: siblings)
                    if position != siblings.firstIndex(of: d.id) {
                        try? store.move(node, to: node.parentID, position: position)
                        store.save()
                    }
                }
                tileDrag = nil
            }
            tileGestureEnded = Date()
        }
    }

    /// Tiles here are sized by area, not in grid cells: rectangles, or a zoomed item's page.
    private var sizedByArea: Bool { zoomID != nil || look.tileShape == .rectangle }
    private func tileResizeBegan(_ id: UUID, kids: [UUID?: [Node]], most: Int) {
        guard tileDrag == nil, tileResize == nil, let start = tileFrames[id] else { return }
        let span = tileSpan(id, kids: kids, most: most), weight = tileWeight(id)
        tileResize = TileResizeState(id: id, start: start, baseSpan: span, baseWeight: weight, span: span, weight: weight)
    }
    private func tileResizeChanged(_ translation: CGSize) {
        guard var r = tileResize else { return }
        if sizedByArea {
            r.weight = TileArrange.weight(base: r.baseWeight, size: r.start.size, translation: translation)
        } else {
            r.span = TileArrange.span(base: r.baseSpan, size: r.start.size, translation: translation)
        }
        if r != tileResize { withAnimation(TileMotion.resize) { tileResize = r } }
    }
    /// Let go: the new size is kept (on this device) and the tile settles at it.
    private func tileResizeEnded() {
        guard let r = tileResize else { return }
        tileGestureEnded = Date()
        withAnimation(TileMotion.resize) {
            if sizedByArea {
                if r.weight != r.baseWeight { TileSizes.shared.setWeight(r.weight, for: r.id) }
            } else if r.span != r.baseSpan {
                TileSizes.shared.setSpan(r.span, for: r.id)
            }
            tileResize = nil
        }
    }

    private func nodeTree(_ n: Node, depth: Int, kids: [UUID?: [Node]], files: [UUID: [Attachment]], links: [UUID: [ItemLink]], advice: [UUID: [Proposal]], ghosts: [UUID: [Proposal]], history: OutlineHistory? = nil, trail: [Color], context: Color, active: Bool, showChildren: Bool = true, focusCard: Bool = false, showsMark: Bool = true, tint: Color? = nil) -> AnyView {
        let children = kids[n.id] ?? []
        // Own color: hue by level (the same in every project), strength by status, darkness by holder (Appearance.itemColor).
        let sibling = look.varied ? ((kids[n.parentID] ?? []).firstIndex { $0.id == n.id } ?? 0) : 0
        let own = tint ?? look.itemColor(depth: depth, state: n.isProject ? .todo : n.state, assignee: n.isProject ? .human : n.assignee, sibling: sibling, picked: pickedColors[n.id])
        // Filters hide non-matching items below the top level; a search hides non-matching top-level items too.
        let hidden = ((filter != .all || tagFilter != nil) && depth > 0 && n.id != zoomID || searching) && !subtreeMatches(n, kids: kids) && !pinnedNote(n)
        if hidden { return AnyView(EmptyView()) }
        let mark = history?.marks[n.id]
        // History mode looks inside collapsed items (as a search does), so every change shows.
        let open = !n.collapsed || n.id == zoomID || searching || history != nil
        return AnyView(VStack(alignment: .leading, spacing: 0) {
            if let old = mark?.oldTitle { OldTitleRow(text: old, depth: depth).background { RailLines(trail: trail) } }
            NodeRow(node: n, depth: depth, trail: trail, color: own, hasChildren: !children.isEmpty, childCount: Self.childCount(of: n.id, kids: kids), leafCount: leafCount(n, kids: kids), sel: sel, focused: $focused, editRequest: $editRequest, drag: drag,
                    onKey: { key in handleKey(key, n, kids: kids) },
                    onDragChanged: { dx, dy in updateDropTarget(n, dx: dx, dy: dy) },
                    onDrop: { performDrop(n) },
                    onZoom: { zoom(to: n.id == zoomID ? n.parentID : n.id) },
                    onPinch: { spread in
                        // Spread two fingers on an item: zoom into it. Pinch in: back out one level.
                        if spread { if n.id != zoomID { zoom(to: n.id) } }
                        else if let z = zoomID { zoom(to: store.node(z)?.parentID) }
                    },
                    swipeBack: zoomID != nil,
                    childrenShown: open,
                    zoomed: n.id == zoomID,
                    attachments: files[n.id] ?? [],
                    links: links[n.id] ?? [],
                    suggestions: advice[n.id] ?? [],
                    focusCard: focusCard, showsMark: showsMark && !focusCard, isNew: n.id == floatingID, bare: n.id == floatingID && floatingBare, onType: { openNewItem() },
                    pickedColor: pickedColors[n.id])
                // Rails: one per ancestor, and the item's own from under its mark while its children are on screen.
                .background { RailLines(trail: trail, own: open && !children.isEmpty && !focusCard && showsMark ? own : nil) }
                .modifier(AddedMark(on: mark?.changes.contains(.added) ?? false))
                .id(n.id)   // scroll target for reveal()
            if open && showChildren {   // a search looks inside collapsed items
                if let h = history {
                    // Deleted items sit among the current ones, where they were.
                    ForEach(h.entries(under: n.id, children: children)) { e in
                        switch e {
                        case .node(let c): nodeTree(c, depth: depth + 1, kids: kids, files: files, links: links, advice: advice, ghosts: ghosts, history: h, trail: trail + [own], context: context, active: active)
                        case .tomb(let t): tombTree(t, depth: depth + 1, history: h, trail: trail + [own])
                        }
                    }
                } else {
                    ForEach(children) { c in nodeTree(c, depth: depth + 1, kids: kids, files: files, links: links, advice: advice, ghosts: ghosts, trail: trail + [own], context: context, active: active) }
                }
                // Recommended tasks for this item, after its children: keep one (it becomes an item here) or dismiss it.
                ForEach(ghosts[n.id] ?? []) { g in
                    GhostRow(proposal: g, depth: depth + 1,
                             onAccept: { withAnimation(.snappy(duration: 0.22)) { try? store.accept(g); store.save() } },
                             onDismiss: { withAnimation(.snappy(duration: 0.22)) { store.dismiss(g); store.save() } })
                        .background { RailLines(trail: trail + [own]) }
                }
            }
        }
        // A little air above each top-level item sets the projects apart.
        .padding(.top, depth == 0 ? 6 : 0))
    }

    /// The items directly under this one: its children only, nothing further down. This is the count in an item's mark.
    static func childCount(of id: UUID, kids: [UUID?: [Node]]) -> Int { kids[id]?.count ?? 0 }
    /// The to-dos under this one whose box is not checked, at every level below it.
    static func openTodos(under id: UUID, kids: [UUID?: [Node]]) -> Int {
        TodoPips.open(under: id, kids: kids, id: { $0.id }, isOpen: { $0.isTodo && !$0.isChecked })
    }
    private func leafCount(_ n: Node, kids: [UUID?: [Node]]) -> (done: Int, total: Int) {
        let c = kids[n.id] ?? []
        if c.isEmpty { return (n.state == .done ? 1 : 0, 1) }
        return c.map { leafCount($0, kids: kids) }.reduce((0, 0)) { ($0.0 + $1.done, $0.1 + $1.total) }
    }

    // MARK: Drag anywhere

    private func depthOf(_ n: Node) -> Int { var d = 0; var p = n.parentID; while let id = p, let x = store.node(id) { d += 1; p = x.parentID }; return d }
    /// The zoomed item's real depth: what is subtracted from an item's depth to get the level it is drawn at
    /// (the zoomed item is drawn as a top-level item). 0 when not zoomed.
    private var zoomBase: Int { zoomID.flatMap { store.node($0) }.map(depthOf) ?? 0 }
    /// The level an item is drawn at: its depth below the zoomed item, or its real depth when not zoomed.
    private func shownDepth(_ n: Node) -> Int { OutlineView.shownDepth(depthOf(n), zoomBase: zoomBase) }
    nonisolated static func shownDepth(_ depth: Int, zoomBase: Int) -> Int { max(0, depth - zoomBase) }
    private func isInSubtree(_ id: UUID, of root: UUID) -> Bool { var p: UUID? = id; while let x = p { if x == root { return true }; p = store.node(x)?.parentID }; return false }

    /// Rows currently laid out, top to bottom, excluding the dragged item and its descendants.
    private func visibleOrder(excluding root: UUID) -> [(node: Node, frame: CGRect, depth: Int)] {
        drag.frames.compactMap { id, f in store.node(id).map { ($0, f, 0) } }
            .filter { !isInSubtree($0.0.id, of: root) }
            .sorted { $0.1.minY < $1.1.minY }
            .map { ($0.0, $0.1, depthOf($0.0)) }
    }

    private func updateDropTarget(_ n: Node, dx: CGFloat, dy: CGFloat) {
        if n.id == zoomID { drag.target = nil; return }   // the zoomed item stays put
        guard let own = drag.origin ?? drag.frames[n.id] else { return }
        // Reference point: the item's own line, not the middle of the row (an open action strip makes the row taller).
        let y = own.minY + min(own.height, 40) / 2 + dy
        let rows = visibleOrder(excluding: n.id)
        // Insertion point: before the first row whose middle is below the finger.
        var idx = rows.firstIndex { $0.frame.minY + min($0.frame.height, 40) / 2 > y } ?? rows.count
        if zoomID != nil { idx = max(idx, 1) }   // zoomed: nothing can go above the zoomed item
        let above = idx > 0 && idx <= rows.count ? rows[idx - 1] : nil
        let below = idx < rows.count ? rows[idx] : nil
        let lineY = above.map { $0.frame.maxY } ?? below.map { $0.frame.minY } ?? own.minY
        let maxD = (above?.depth ?? -1) + 1
        let minD = below?.depth ?? 0
        let want = (above?.depth ?? 0) + Int((dx / 44).rounded())
        var depth = max(min(minD, maxD), min(maxD, want))
        // Zoomed in: an item dropped in the outline stays under the zoomed item. Dropped among the quick notes (below
        // the outline) it is a quick note, at their level.
        let amongNotes = above.map { store.isInQuickNotes($0.node) } ?? false
        if !amongNotes, let z = zoomID.flatMap({ store.node($0) }) { depth = max(depth, depthOf(z) + 1) }
        let target = OutlineDrag.Target(y: lineY, depth: depth, aboveID: above?.node.id)
        if let old = drag.target {
            if old.depth != depth { Xylophone.shared.play(OutlinePitch.depth(OutlineView.shownDepth(depth, zoomBase: zoomBase))) }
            else if old.aboveID != target.aboveID { Xylophone.shared.play(OutlinePitch.row(idx)) }
        }
        drag.target = target
    }

    private func performDrop(_ n: Node) {
        defer { drag.target = nil; drag.id = nil; drag.origin = nil }
        guard let t = drag.target else { return }
        let s = store
        guard let aboveID = t.aboveID, let above = s.node(aboveID) else { try? s.move(n, to: nil, position: 0); s.save(); return }
        let aboveDepth = depthOf(above)
        if t.depth > aboveDepth {
            try? s.move(n, to: above.id, position: 0)
            if above.collapsed { s.update(above) { $0.collapsed = false } }
        } else {
            var anc = above
            for _ in 0..<(aboveDepth - t.depth) { guard let pid = anc.parentID, let p = s.node(pid) else { break }; anc = p }
            let sibs = s.children(of: anc.parentID).filter { $0.id != n.id }
            let idx = (sibs.firstIndex(where: { $0.id == anc.id }) ?? (sibs.count - 1)) + 1
            try? s.move(n, to: anc.parentID, position: idx)
        }
        s.save()
    }

    enum Key { case enter, below, child, tab, shiftTab, backspaceEmpty, altUp, altDown }
    private func handleKey(_ key: Key, _ n: Node, kids: [UUID?: [Node]]) {
        let s = store
        // Moves keep editing only if the item was being edited (strip buttons move without opening the keyboard).
        let wasEditing = focused == n.id || editRequest == n.id
        func keep() { if wasEditing { beginEdit(n.id) } }
        switch key {
        case .enter:
            let created: Node
            if n.id == zoomID || (!(kids[n.id] ?? []).isEmpty && !n.collapsed) { created = s.create(parentID: n.id, position: 0) }
            else { created = s.create(parentID: n.parentID, assignee: n.isProject ? nil : n.assignee, position: n.position + 1) }
            // Command-Return in the new item: the next one floats in its place.
            if n.id == floatingID && created.parentID == n.parentID { floatingID = created.id }
            s.save(); beginEdit(created.id)
        case .below:
            // New Item Below, by name: always next to this item, after it (and after its children on screen). Never a
            // child, which is what New Child Item is for.
            let created = s.create(parentID: n.parentID, assignee: n.isProject ? nil : n.assignee, position: n.position + 1)
            if n.id == floatingID { floatingID = created.id }
            s.save(); beginEdit(created.id)
        case .child:
            // New child at the end of this item's children, ready to type.
            let created = s.create(parentID: n.id, assignee: n.isProject ? nil : n.assignee)
            if n.collapsed { s.update(n) { $0.collapsed = false } }
            s.save(); beginEdit(created.id)
        case .tab:
            let siblings = s.children(of: n.parentID)
            guard let idx = siblings.firstIndex(where: { $0.id == n.id }), idx > 0 else { return }
            try? s.move(n, to: siblings[idx - 1].id, position: 999); s.save(); keep()
            Xylophone.shared.play(OutlinePitch.depth(shownDepth(n)))
        case .shiftTab:
            // A quick note has no level to move out of: outdenting it places it, at the end of the outline (zoomed
            // in: at the end of the zoomed item). The outline then scrolls to where it went.
            if n.isQuickNote {
                if n.id == floatingID { floatingID = nil }   // it is written on in the outline, where it goes
                withAnimation(.snappy(duration: 0.25)) { s.placeQuickNote(n, under: zoomID.flatMap { s.node($0)?.id }); s.save() }
                Xylophone.shared.play(OutlinePitch.depth(shownDepth(n)))
                sel.revealID = n.id
                return
            }
            guard let pid = n.parentID, let parent = s.node(pid) else { return }
            try? s.move(n, to: parent.parentID, position: parent.position + 1); s.save(); keep()
            Xylophone.shared.play(OutlinePitch.depth(shownDepth(n)))
        case .backspaceEmpty:
            guard (kids[n.id] ?? []).isEmpty else { return }
            let siblings = s.children(of: n.parentID)
            let idx = siblings.firstIndex(where: { $0.id == n.id }) ?? 0
            editRequest = nil; focused = nil
            if sel.nodeID == n.id { sel.nodeID = nil }
            if sel.infoID == n.id { sel.infoID = nil }
            s.delete(n); s.save()
            if idx > 0 { beginEdit(siblings[idx - 1].id) }
        case .altUp, .altDown:
            let siblings = s.children(of: n.parentID)
            guard let idx = siblings.firstIndex(where: { $0.id == n.id }) else { return }
            let to = key == .altUp ? idx - 1 : idx + 1
            guard to >= 0, to < siblings.count else { return }
            // Target index among the on-screen siblings (stored positions can have gaps or duplicates).
            try? s.move(n, to: n.parentID, position: to); s.save(); keep()
            Xylophone.shared.play(OutlinePitch.position(to, depth: shownDepth(n)))
        }
    }
}

/// The zoom animation's start point and direction. A plain reference (not observed): the transition reads it at the
/// moment it runs, so the view being removed gets the current values, not those from when it was drawn.
@MainActor final class ZoomBalloon {
    /// The first row's mark: where a zoomed item sits.
    static let top = CGPoint(x: StatusBar.margin + StatusBar.w / 2, y: 4 + StatusBar.h / 2)
    var zoomingIn = true
    /// In the outline's coordinates, as it will be laid out (scrolled to the top).
    var origin: CGPoint = ZoomBalloon.top
    var scrollY: CGFloat = 0
    /// How far the list is scrolled past its end (more than 0: blank space shows under it).
    var pastEnd: CGFloat = 0
    /// The change under way is a zoom in the Outline, from one item to another (not a switch of display mode, and not
    /// a zoom in the Console grid, which has its own motion).
    var paging = false
    /// The outline is being swapped, not zoomed: it only fades.
    var still = false
}

/// For a zoomed item's page (its card and, in the Outline, its rows), replaced when the zoom moves to another item.
/// In the Outline: the balloon. Over the Console's tiles, which have their own motion: a fade. Which it is, is read
/// from the balloon at the moment the transition runs.
struct ZoomOrSwap: Transition {
    let balloon: ZoomBalloon

    func body(content: Content, phase: TransitionPhase) -> some View {
        let zoom = balloon.paging
        let s: CGFloat = phase.isIdentity ? 1
            : zoom ? (phase == .willAppear ? (balloon.zoomingIn ? 0.12 : 1.2) : (balloon.zoomingIn ? 1.25 : 0.12))
            : 1
        // Scaled about the balloon's point: about the piece's own corner, then moved by the scaled distance from that
        // corner to the point. (Its place on the page, under the path, is read where it is drawn.)
        let origin = balloon.origin
        let space = ConsolePath.space
        return content
            .visualEffect { view, proxy in
                let at = proxy.frame(in: .named(space)).origin
                return view
                    .scaleEffect(s, anchor: zoom ? .topLeading : .top)
                    .offset(x: zoom ? (origin.x - at.x) * (1 - s) : 0, y: zoom ? (origin.y - at.y) * (1 - s) : 0)
            }
            .opacity(phase.isIdentity ? 1 : 0)
    }
}

/// Zoom in: the new page inflates from the held item's mark while the old one swells past it and fades. Zoom out:
/// the page deflates into its top mark and the wider outline settles back in.
struct BalloonTransition: Transition {
    let balloon: ZoomBalloon

    private func scale(_ phase: TransitionPhase) -> CGFloat {
        if balloon.still { return 1 }
        return switch phase {
        case .identity: 1
        case .willAppear: balloon.zoomingIn ? 0.12 : 1.2
        case .didDisappear: balloon.zoomingIn ? 1.25 : 0.12
        }
    }

    func body(content: Content, phase: TransitionPhase) -> some View {
        // Scaling about `origin`: scale from the top-left corner, then shift so that point stays where it is.
        // (The page starts under the path, so its own corner is not the outline's: its place is read where it is drawn.)
        let s = scale(phase)
        let origin = balloon.origin
        let space = ConsolePath.space
        return content
            .visualEffect { view, proxy in
                let at = proxy.frame(in: .named(space)).origin
                return view
                    .scaleEffect(s, anchor: .topLeading)
                    .offset(x: (origin.x - at.x) * (1 - s), y: (origin.y - at.y) * (1 - s))
            }
            .opacity(phase.isIdentity ? 1 : 0)
    }
}

@Observable @MainActor final class OutlineDrag {
    struct Target: Equatable { var y: CGFloat; var depth: Int; var aboveID: UUID? }
    var id: UUID? = nil
    var dx: CGFloat = 0
    var dy: CGFloat = 0
    var frames: [UUID: CGRect] = [:]
    /// Each row's oval, in the outline's coordinates (xylophone mode: where each key leaves from and returns to).
    var marks: [UUID: CGRect] = [:]
    /// The lifted row's frame at the moment it was lifted. Its live frame includes the drag offset, so it can't be used.
    var origin: CGRect? = nil
    var target: Target? = nil
}

/// A button in an item's AI status line (Stop, Try again, Dismiss): a capsule with its label, and a glyph when it has
/// one. `prominent` fills it with the ink color; otherwise it is a quiet tint. It dims and shrinks a little while
/// pressed, and its touch area is taller than it looks.
struct StatusButtonStyle: ButtonStyle {
    var prominent = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .labelStyle(.titleAndIcon)
            .font(.caption.weight(.bold))
            .imageScale(.small)
            .lineLimit(1)
            .fixedSize()
            .foregroundStyle(prominent ? Color.reverseInk : Color.ink.opacity(0.8))
            .padding(.horizontal, 11).padding(.vertical, 5)
            .background(prominent ? Color.ink.opacity(0.85) : Color.ink.opacity(0.1), in: Capsule())
            .opacity(configuration.isPressed ? 0.6 : 1)
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
            .contentShape(Capsule().inset(by: -8))
    }
}

struct RowFrameKey: PreferenceKey {
    static let defaultValue: [UUID: CGRect] = [:]
    static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) { value.merge(nextValue()) { $1 } }
}

/// Each row's oval (see OutlineDrag.marks).
struct MarkFrameKey: PreferenceKey {
    static let defaultValue: [UUID: CGRect] = [:]
    static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) { value.merge(nextValue()) { $1 } }
}

extension EnvironmentValues {
    /// Xylophone mode is on: rows do not draw their ovals (the keyboard draws them).
    @Entry var xylophone = false
}

/// Hairline progress under a top-level item.
struct ProjectLine: View {
    let node: Node
    let progress: Store.Progress
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Rectangle().fill(Color.ink.opacity(0.08))
                Rectangle().fill(Color.ink).frame(width: g.size.width * CGFloat(progress.pct) / 100)
            }
        }
        .frame(height: 1.5)
        .padding(.leading, StatusBar.textStart(0)).padding(.trailing, 4).padding(.bottom, 4)
        .opacity(progress.total == 0 ? 0 : 1)
    }
}

// MARK: - Squares

/// The item's own mark: an oval of one fixed size, indented one step per level (the space left of it is the depth).
/// Every item's mark has this same shape. Color: see Appearance.itemColor.
///   who holds it: mine or unassigned = blank · AI = sparkles glyph · both = a single sparkle
///   state:        to-do/in progress = solid · done = solid with a tick · no status yet = faint, thin outline ·
///                 review = hollow · blocked = dashed outline
struct StatusBar: View {
    let state: TaskState
    let assignee: Assignee
    let isProject: Bool
    var color: Color = .ink
    /// Indent level. It does not change the mark (the row indents it; see DepthBars).
    var depth: Int = 0
    /// What the item carries (date, notes, links, photos): small glyphs in the mark, from its left end. Only as many
    /// as fit are drawn (see MarkIndicator.fitting).
    var indicators: [MarkIndicator] = []
    /// A check box sits in the mark's left end (to-dos): the glyphs start after it, and a circle shows no AI glyph.
    var checkable = false
    /// The item's children are hidden, or it is the item zoomed into: how many there are, drawn in the mark's right
    /// end. 0 = no count.
    var hiddenCount = 0
    /// The counted children are on screen (the zoomed item's): the count is read out as children, not as hidden.
    var countShown = false
    /// Side of each square.
    static let h: CGFloat = 16
    static let w: CGFloat = 16
    /// A top-level mark starts `margin` from the left edge; each level down, the mark starts one `step` further in.
    /// Every mark is `length` long. The row's text starts `gap` after the mark.
    static let margin: CGFloat = 12
    static let gap: CGFloat = 12
    static let step: CGFloat = 16
    static let length: CGFloat = 40
    static var ownShape: Capsule { Capsule() }
    /// How far the mark of a row at `depth` is indented from the margin.
    static func indent(_ depth: Int) -> CGFloat { step * CGFloat(max(depth, 0)) }
    /// Where the text of a row at `depth` starts.
    static func textStart(_ depth: Int) -> CGFloat { margin + indent(depth) + length + gap }
    /// Left edge of the rail that runs down from the mark of an item at `depth`, beside its descendants.
    static func railX(_ depth: Int) -> CGFloat { margin + indent(depth) + w / 2 - RailLines.width / 2 }

    /// The square is filled (glyph is drawn in the background color) rather than outlined (glyph in the square's color).
    private var solid: Bool { isProject || (state != .review && state != .blocked && state != .unset) }
    /// Done: a tick in the mark's left end. Not on a mark with a check box (the box is ticked instead).
    static func showsTick(state: TaskState, isProject: Bool, checkable: Bool) -> Bool { state == .done && !isProject && !checkable }
    /// The AI glyph is drawn in the mark's right end (never on a top-level item).
    static func showsAIGlyph(assignee: Assignee, isProject: Bool) -> Bool {
        !isProject && assignee.squareGlyph != nil
    }
    /// The count as drawn in the mark, at most three characters: exact up to 999, then thousands ("1k" to "99k").
    static func countText(_ n: Int) -> String {
        if n < 1000 { return "\(max(n, 0))" }
        return "\(min((n + 500) / 1000, 99))k"
    }
    /// The room the count takes in the mark's right end: one cell for one or two characters, wider for three.
    /// 0 when there is no count. A check box (one cell) and a three-character count still fit in the mark.
    static func countWidth(_ n: Int) -> CGFloat { n <= 0 ? 0 : countText(n).count <= 2 ? w : w + 6 }
    /// The indicators that fit in the mark, in drawing order. A hidden-children count takes the right end.
    /// `tick`: the done tick is drawn too, and takes one glyph's room.
    static func shown(_ indicators: [MarkIndicator], assignee: Assignee, isProject: Bool, checkable: Bool, hiddenCount: Int = 0, tick: Bool = false) -> [MarkIndicator] {
        MarkIndicator.fitting(indicators, width: Double(length - countWidth(hiddenCount)) - (tick ? MarkIndicator.pitch : 0), cell: Double(w), checkable: checkable,
                              aiGlyph: showsAIGlyph(assignee: assignee, isProject: isProject))
    }

    var body: some View {
        let shape = Self.ownShape
        ZStack {
            if isProject {
                shape.fill(color)
            } else {
                switch state {
                case .review:  shape.strokeBorder(color, lineWidth: 2)
                case .blocked: shape.strokeBorder(color, style: StrokeStyle(lineWidth: 2, dash: [3, 2]))
                case .unset:
                    shape.fill(color.opacity(0.3))
                    shape.strokeBorder(color, lineWidth: 1)
                default:       shape.fill(color)
                }
                // AI involvement is a glyph in the mark's round end (next to the text); the mark never changes shape.
                // With a hidden-children count in that end, the glyph sits one cell to its left.
                if let glyph = assignee.squareGlyph {
                    Image(systemName: glyph)
                        .font(.system(size: assignee == .ai ? 9.5 : 8, weight: .heavy))
                        .foregroundStyle(solid ? Color.canvas : color)
                        .frame(width: Self.w, height: Self.h)
                        .padding(.trailing, Self.countWidth(hiddenCount))
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            // Children hidden: how many, in the mark's right end.
            if hiddenCount > 0 {
                Text(Self.countText(hiddenCount))
                    .font(.system(size: 9, weight: .heavy, design: .rounded)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.8)
                    .foregroundStyle(solid ? Color.canvas : color)
                    .frame(width: Self.countWidth(hiddenCount) + 2, height: Self.h)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .accessibilityLabel(countShown ? "\(hiddenCount) items below" : "\(hiddenCount) hidden")
            }
            // What the item carries: glyphs from the mark's left end (after the check box, if there is one).
            let tick = Self.showsTick(state: state, isProject: isProject, checkable: checkable)
            let shown = Self.shown(indicators, assignee: assignee, isProject: isProject, checkable: checkable, hiddenCount: hiddenCount, tick: tick)
            if tick || !shown.isEmpty {
                HStack(spacing: 0) {
                    if tick {
                        Image(systemName: "checkmark")
                            .font(.system(size: 9, weight: .black))
                            .foregroundStyle(solid ? Color.canvas : color)
                            .frame(width: CGFloat(MarkIndicator.pitch), height: Self.h)
                            .accessibilityLabel("done")
                    }
                    ForEach(shown) { i in
                        Image(systemName: i.symbol)
                            .font(.system(size: 9, weight: .heavy))
                            .foregroundStyle(solid ? Color.canvas : color)
                            .frame(width: CGFloat(MarkIndicator.pitch), height: Self.h)
                            .accessibilityLabel(i.label)
                    }
                }
                .padding(.leading, checkable ? Self.w : CGFloat(MarkIndicator.endInset))
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(width: Self.length, height: Self.h)
        .clipShape(shape)
    }
}

/// Thin vertical lines that tie a row to its ancestors: one per ancestor, in that ancestor's color, under the left end
/// of its mark. Drawn behind every row of an item's descendants, so a line runs from the item to its last descendant.
/// `own`: the row's own item has children on screen; its line starts under its mark.
struct RailLines: View {
    static let width: CGFloat = 2
    /// Ancestors' colors, outermost first (index = the ancestor's depth).
    var trail: [Color]
    var own: Color? = nil
    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(trail.enumerated()), id: \.offset) { i, c in
                Rectangle().fill(c.opacity(0.55)).frame(width: Self.width).frame(maxHeight: .infinity)
                    .padding(.leading, StatusBar.railX(i))
            }
            if let own {
                Rectangle().fill(own.opacity(0.55)).frame(width: Self.width).frame(maxHeight: .infinity)
                    .padding(.top, 4 + StatusBar.h + 3)   // below the mark (4 = the mark's top padding in the row)
                    .padding(.leading, StatusBar.railX(trail.count))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The row's mark: an oval of fixed size, indented one step per level. Tap = actions.
struct DepthBars: View {
    let node: Node
    let depth: Int
    let hasChildren: Bool
    var trail: [Color] = []
    var color: Color = .ink
    /// The item is open: a ring around its mark. The mark keeps its place and size, so the level still reads.
    var open = false
    /// The item has children that are hidden: how many, shown as a count in the mark's right end. Tap to show them.
    /// The item zoomed into keeps its count though its children are on screen (`countShown`).
    var hiddenCount = 0
    var countShown = false
    /// The item is a to-do: a check box in the mark's round end. Tap it to check the item off (again: undo).
    var onCheck: (() -> Void)? = nil
    /// The item is past due and not done: its check box is red.
    var overdue = false
    /// What the item carries (date, notes, links, photos), drawn as glyphs in the mark.
    var indicators: [MarkIndicator] = []
    /// The mark blinks on and off like a terminal cursor (a quick note, waiting to be placed).
    var blink = false
    /// Each item blinks on its own timing (stable for the item, different from its neighbours).
    private var seed: Int { Int(node.id.uuid.0) + Int(node.id.uuid.15) * 3 }
    @Environment(\.xylophone) private var xylophone
    var body: some View {
        // No blink here: the mark's strength carries the status, so it holds still.
        StatusBar(state: node.state, assignee: node.assignee, isProject: node.isProject, color: color, depth: depth, indicators: indicators,
                  checkable: onCheck != nil, hiddenCount: hiddenCount, countShown: countShown)
            .animation(.snappy(duration: 0.22), value: hiddenCount)
            .background(GeometryReader { g in Color.clear.preference(key: MarkFrameKey.self, value: [node.id: g.frame(in: .named("outline"))]) })
            .overlay(alignment: .leading) { if let onCheck { CheckBox(done: node.isChecked, tint: overdue ? .red : CheckBox.tint(node, color: color), action: onCheck) } }
            .modifier(CursorBlink(on: blink))
            .overlay { if open { StatusBar.ownShape.strokeBorder(Color.ink, lineWidth: 1.5).padding(-3) } }
            .animation(.snappy(duration: 0.25), value: open)
            .opacity(xylophone ? 0 : 1)
            .padding(.leading, StatusBar.margin + StatusBar.indent(depth))
            .frame(width: StatusBar.textStart(depth), alignment: .leading)
            .contentShape(Rectangle())
    }
}

/// Blinks its content like the cursor of an old computer: fully on, then fully off, with no fade, about once a
/// second. Every blinking mark is in step (the phase comes from the clock). Still when Reduce Motion is on.
struct CursorBlink: ViewModifier {
    var on = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// How long the cursor stays on, and then off.
    static let period: TimeInterval = 0.53

    func body(content: Content) -> some View {
        if on && !reduceMotion {
            TimelineView(.periodic(from: Date(timeIntervalSinceReferenceDate: 0), by: Self.period)) { t in
                content.opacity(Self.visible(at: t.date) ? 1 : 0)
            }
        } else {
            content
        }
    }
    /// On for one period, off for the next. A tick lands on a boundary, so the time is read a little past it.
    nonisolated static func visible(at date: Date) -> Bool {
        Int(((date.timeIntervalSinceReferenceDate + period / 4) / period).rounded(.down)) % 2 == 0
    }
}

/// The check box in a to-do's mark: a small rounded square in the background color; checked = filled with a tick.
struct CheckBox: View {
    let done: Bool
    /// Drawn in the background color on a solid mark, in the mark's color on a hollow one.
    var tint: Color = .canvas
    static func tint(_ n: Node, color: Color) -> Color {
        n.isProject || n.state == .todo || n.state == .in_progress || n.state == .done ? .canvas : color
    }
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            ZStack {
                RoundedRectangle(cornerRadius: 2.5).fill(tint.opacity(done ? 1 : 0))
                RoundedRectangle(cornerRadius: 2.5).strokeBorder(tint, lineWidth: 1.5)
                if done { Image(systemName: "checkmark").font(.system(size: 7, weight: .black)).foregroundStyle(Color.ink) }
            }
            .onPageColor()   // the check is on the box's page color
            .frame(width: 10, height: 10)
            .frame(width: StatusBar.w, height: StatusBar.h)
            .contentShape(CheckBoxTouchArea())
        }
        .buttonStyle(.plain)
        .help(done ? "Done (tap to undo)" : "Check off")
        .accessibilityLabel(done ? "Done" : "Not done").accessibilityHint("Checks the item off").accessibilityAddTraits(.isButton)
    }
}

/// Where a check box takes a touch: 44 pt wide (from the row's left margin to past the box) and 36 pt tall (a row's
/// height, so it does not reach into the rows above and below).
struct CheckBoxTouchArea: Shape {
    func path(in r: CGRect) -> Path { Path(CGRect(x: r.midX - 26, y: r.midY - 18, width: 44, height: 36)) }
}

extension VerticalAlignment {
    /// Row alignment: middle of the bars = middle of the first line of text.
    private enum RowLine: AlignmentID { static func defaultValue(in d: ViewDimensions) -> CGFloat { d[VerticalAlignment.center] } }
    static var rowLine: VerticalAlignment { VerticalAlignment(RowLine.self) }
}

extension Assignee {
    /// Glyph drawn inside the item's square: sparkles when the AI holds it, one sparkle when it is shared, nothing
    /// when it is mine or unassigned.
    var squareGlyph: String? {
        switch self { case .ai: "sparkles"; case .shared: "sparkle"; case .human, .unassigned: nil }
    }
    /// Strip icon for who holds the item.
    var icon: String {
        switch self { case .human: "person.fill"; case .ai: "sparkles"; case .shared: "person.2.fill"; case .unassigned: "person.slash" }
    }
}

extension TaskState {
    /// Strip icon for the item's status.
    var icon: String {
        switch self {
        case .unset: "circle.dashed"; case .todo: "circle"; case .in_progress: "circle.lefthalf.filled"; case .blocked: "exclamationmark.octagon"
        case .review: "eye"; case .done: "checkmark.circle.fill"
        }
    }
}

// MARK: - Row

struct NodeRow: View {
    @Environment(\.modelContext) private var ctx
    @Bindable var node: Node
    let depth: Int
    var trail: [Color] = []
    var color: Color = .ink
    let hasChildren: Bool
    /// How many items sit under this one, at every level (shown in the mark while they are hidden, or when zoomed in).
    var childCount = 0
    let leafCount: (done: Int, total: Int)
    var sel: Selection
    var focused: FocusState<UUID?>.Binding
    @Binding var editRequest: UUID?
    let drag: OutlineDrag
    let onKey: (OutlineView.Key) -> Void
    let onDragChanged: (CGFloat, CGFloat) -> Void
    let onDrop: () -> Void
    var onZoom: () -> Void = {}
    /// Two-finger pinch on the row ended: true = fingers spread (zoom in), false = pinched in (zoom out).
    var onPinch: (Bool) -> Void = { _ in }
    /// The page handles a quick left swipe as "up a level" (zoomed in), so the row must not also outdent on it.
    var swipeBack = false
    /// The item's children are on screen (it is expanded, or it is the item zoomed into).
    var childrenShown = true
    /// The item is the one zoomed into: its mark keeps the count of its children, though they are on screen.
    var zoomed = false
    /// The item's photos and links.
    var attachments: [Attachment] = []
    /// The items this one is linked to.
    var links: [ItemLink] = []
    /// The AI's open suggestions about this item, shown in its field with Accept and Dismiss buttons.
    var suggestions: [Proposal] = []
    /// The Console theme's focused (zoomed-into) item: a card, its title large, with its controls, notes, attachments
    /// and linked items always on show. Tap its title or its notes to type in them where they are.
    var focusCard = false
    /// The item's oval is drawn. Not in the Console grid, where tiles take its place.
    var showsMark = true
    /// The item is the new one being written: its oval blinks.
    var isNew = false
    /// The new item is still only its blinking oval: no field around its text, no controls. Typing calls `onType`.
    var bare = false
    var onType: () -> Void = {}
    /// The palette place of the color picked for this item; nil: the color of its place in the outline.
    var pickedColor: Int? = nil
    @Environment(\.openURL) private var openURL
    @State private var pickedPhotos: [PhotosPickerItem] = []
    @State private var showPhotos = false
    @State private var showCalendar = false
    /// Asking whether a dated to-do should stop being one.
    @State private var askNotTodo = false
    /// The list of items to link this one to is up.
    @State private var showLinkPicker = false
    /// The prompt sheet is up: a prompt is being written to apply to this item.
    @State private var showPrompt = false
    /// The people picker is up: people are being attached to this item, or taken off it.
    @State private var showPeople = false
    /// The palette's swatches are up: a color is being picked for this item.
    @State private var showColors = false
    /// The people on file, for the avatars (see `PeopleDirectory`).
    @Environment(\.peopleDirectory) private var peopleDirectory
    @State private var viewing: Attachment? = nil
    /// The attachment being moved to another item: the outline is up to pick where it goes.
    @State private var movingAttachment: Attachment? = nil
    /// The file picker is up (a file of any kind is being attached), or the field for a link's address.
    @State private var showFiles = false
    @State private var showLinkEntry = false
    /// An attached file open in Quick Look: where its temporary copy is.
    @State private var previewURL: URL? = nil
    /// The AI is working on suggestions for this item (the lightbulb was tapped).
    /// One line under the suggestions: nothing new came back, or why the request failed.
    @State private var adviceNote: String? = nil
    /// Children made from list lines typed in this field, innermost last, so an indented line nests under the one above.
    @State private var listTrail: [(indent: Int, id: UUID)] = []
    private var jobs: JobQueue { JobQueue.shared }
    /// The failed job whose details are up (the warning glyph was tapped).
    @State private var runFailure: AgentJob? = nil
    /// The note on what the AI brought back is up (the info glyph in the item's controls was tapped).
    @State private var title: String = ""
    /// The stored text and notes have been read into `title` and `note` (on appearing). Until then they are empty, and
    /// nothing may be saved from them: a row that appears while its item has the keyboard (the title card, on focusing
    /// on an item being typed in) hears the keyboard leave before it has appeared.
    @State private var loaded = false
    @State private var pull: CGFloat = 0
    /// A long press lifted this item during the current touch; the tap that its release completes must not zoom.
    @State private var holdFired = false
    @GestureState private var handleActive = false
    private var lifting: Bool { drag.id == node.id }
    @State private var note: String = ""
    @State private var showNote = false
    @FocusState private var noteFocused: Bool
    /// The notes are being typed in, or about to be: the card shows them as a field, not as formatted text.
    @State private var noteTyping = false
    /// The text or the notes differ from what is stored: saved when the row goes, however it goes.
    @State private var titleUnsaved = false
    @State private var noteUnsaved = false
    /// Return was just pressed in the notes: the focus it takes away is put back instead of ending the edit.
    @State private var noteContinuing = false
    /// The notes as they were when the item opened. List lines typed since then become children when it closes;
    /// lines that were already there stay text.
    @State private var notesAtOpen = ""
    private let pullThreshold: CGFloat = 56

    private var store: Store { Store(ctx) }
    /// One size for every item's text. A top-level item's title is semibold; everything else is regular.
    private var titleFont: Font { node.isProject ? Appearance.shared.font.font(.body).weight(.semibold) : Appearance.shared.font.font(.body) }
    /// A to-do has a check box in its mark (and, with its controls on show, beside the target).
    private var checkable: Bool { node.isTodo }
    /// Past due and not done.
    private var overdue: Bool { node.state != .done && (node.due?.isOverdue() ?? false) }
    /// What the item carries, for the glyphs in its mark. A top-level item's notes are its goal (see noteSource).
    private var indicators: [MarkIndicator] {
        MarkIndicator.present(hasDate: node.due != nil,
                              hasNotes: !noteSource.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                              webLinks: attachments.filter { $0.kind == .link }.count, itemLinks: links.count,
                              photos: attachments.filter { $0.kind == .photo }.count,
                              files: attachments.filter { $0.kind == .file }.count + ((node.artifact ?? "").isEmpty ? 0 : 1), checkable: checkable)
    }
    /// The linked-items glyph is in the mark (false when the mark is too short for it).
    private var linkShownInMark: Bool {
        StatusBar.shown(indicators, assignee: node.assignee, isProject: node.isProject, checkable: checkable, hiddenCount: hiddenCount,
                        tick: StatusBar.showsTick(state: node.state, isProject: node.isProject, checkable: checkable)).contains(.itemLink)
    }
    /// Tap on an unselected row selects it (action strip appears); tap on the selected row deselects it (strip hides).
    /// The count in the mark: children that are hidden now, or all of the zoomed item's children (0 when there are
    /// none, or they are on screen and the item is not the one zoomed into).
    private var hiddenCount: Int { NodeRow.markCount(children: hasChildren ? max(childCount, 1) : 0, shown: childrenShown, zoomed: zoomed) }
    nonisolated static func markCount(children: Int, shown: Bool, zoomed: Bool) -> Int { !shown || zoomed ? children : 0 }
    private func toggleSelect() {
        withAnimation(.easeOut(duration: 0.15)) {
            if sel.nodeID == node.id { sel.nodeID = nil; if infoOpen { sel.infoID = nil } } else { sel.nodeID = node.id }
        }
    }
    private var done: Bool { node.isChecked }
    private var editing: Bool { focused.wrappedValue == node.id || editRequest == node.id }
    /// The keyboard is in the item's text or notes, or on its way there.
    private var typing: Bool { editing || noteFocused || noteTyping }
    /// Puts the keyboard in the item's text, where it is; its controls and children come up with it.
    private func startEdit() {
        commit(); openItem()
        editRequest = node.id; claimEdit()   // if the field is not on screen yet, its onAppear claims focus
    }
    /// Called once the text field is on screen: move focus into it (retry once in case the field isn't focusable yet).
    private func claimEdit() {
        let id = node.id
        Task { @MainActor in
            await Task.yield()
            focused.wrappedValue = id
            try? await Task.sleep(for: .milliseconds(150))
            if editRequest == id && focused.wrappedValue != id { focused.wrappedValue = id }
        }
    }
    private func endEdit() { editRequest = nil; focused.wrappedValue = nil }
    /// A pinch ended at `scale` (1 = no change). Clear spreads zoom in, clear pinches zoom out; small ones do nothing.
    private func pinched(_ scale: CGFloat) {
        guard drag.id == nil else { return }
        if scale > 1.25 { commit(); onPinch(true) } else if scale < 0.8 { commit(); onPinch(false) }
    }
    private var infoOpen: Bool { sel.infoID == node.id }
    /// The item's field is showing: its text, its Control Strip and its notes.
    private var open: Bool { NodeRow.showsControls(infoOpen: infoOpen, typing: editing, focusedOn: zoomed || focusCard) }
    /// The item's field is drawn as a block of its own: not on the title card, nor on a new item that is only its oval.
    private var boxed: Bool { open && !focusCard && !bare }
    /// The Control Strip shows on an item that is open or being typed in, and always on the item focused on.
    nonisolated static func showsControls(infoOpen: Bool, typing: Bool, focusedOn: Bool) -> Bool { infoOpen || typing || focusedOn }
    /// New Item Below is offered on a row, not on the item focused on: the item's level is not on screen there, so
    /// only New Child Item applies.
    nonisolated static func offersItemBelow(focusedOn: Bool) -> Bool { !focusedOn }
    /// The strip's checkmark: on the item focused on, only while typing (its strip stays, so there is nothing to close).
    nonisolated static func showsDone(typing: Bool, focusedOn: Bool) -> Bool { typing || !focusedOn }
    /// The notes as the focus card shows them: trimmed, with runs of blank lines closed up; nil when there are none.
    nonisolated static func focusNotes(_ notes: String) -> String? {
        var lines: [String] = []
        for l in notes.components(separatedBy: .newlines) {
            let t = l.trimmingCharacters(in: .whitespaces)
            if t.isEmpty && (lines.last?.isEmpty ?? true) { continue }
            lines.append(t.isEmpty ? "" : l)
        }
        while lines.last?.isEmpty == true { lines.removeLast() }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }
    /// The focus card's due date, as text.
    nonisolated static func focusDue(_ due: Date) -> String {
        "DUE " + due.formatted(.dateTime.month(.abbreviated).day()).uppercased()
    }
    /// The line through a checked item's title while it is a field: a text field does not draw a strikethrough, so the
    /// same text lies over it with only its line showing.
    private var fieldStrike: some View {
        Text(title)
            .font(focusCard ? Appearance.shared.font.font(.title2, weight: .bold) : titleFont)
            .strikethrough(true, color: Color.ink.opacity(0.6))
            .foregroundStyle(.clear)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
    /// The notes with inline Markdown (bold, italics, code, links) drawn; plain text when they don't parse.
    private func styledNotes(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
    }

    /// The AI is working on this item now.
    private var working: Bool { jobs.isLive(node.id) }
    /// The AI's side of the row, at its right end: working (a spinner), failed (a warning; tap for why and to try
    /// again), a result not opened yet (tap to open it), or the play button when there is something to hand off.
    @ViewBuilder private var aiControl: some View {
        if working {
            ProgressView().controlSize(.small).frame(width: 28, height: 22).accessibilityLabel("The AI is working on this")
        } else if let failed = jobs.failure(for: node.id) {
            rowGlyph("exclamationmark.triangle.fill", label: failed.failedLead, help: failed.failedLead + ": tap for details") { runFailure = failed }
        } else if jobs.unseen.contains(node.id) {
            rowGlyph("sparkles.rectangle.stack.fill", label: "New result", help: "The AI's result is in: tap to open") { commit(); openItem() }
        }
    }
    /// The hand-off whose status the row shows as a line of text: one under way, one that failed, one with a question
    /// for the owner. A finished one has no line: its note is the first line of the item's "more" menu (`finishedJob`).
    private var rowJob: AgentJob? {
        guard let job = jobs.latest(for: node.id), job.kind != .suggest, job.status != .done else { return nil }
        return job.live || job.status == .failed || jobs.unseen.contains(node.id) || open ? job : nil
    }
    /// The item's last hand-off, if it finished: what came back is said in a note, shown when its glyph is tapped.
    private var finishedJob: AgentJob? {
        guard let job = jobs.latest(for: node.id), job.kind != .suggest, job.status == .done else { return nil }
        return job
    }
    /// The AI's status on this item as a line of text in the row, with what can be done about it: Stop while it
    /// works; Try again or Dismiss when it failed.
    private func aiStatusLine(_ job: AgentJob) -> some View {
        let failed = job.status == .failed
        let symbol = switch job.status {
        case .queued: "hourglass"
        case .working: "sparkles"
        case .needsYou: "person.fill.questionmark"
        case .done: "checkmark"
        case .failed: "exclamationmark.triangle.fill"
        }
        let text = job.statusLine + (job.live ? " \u{00B7} since " + job.createdAt.formatted(date: .omitted, time: .shortened) : "")
        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: symbol).font(.system(size: 9, weight: .semibold)).accessibilityHidden(true)
            Text(text).lineLimit(open ? nil : 2).fixedSize(horizontal: false, vertical: true)
            // What can be done about it, as buttons that look like buttons: a filled capsule for the main one.
            if job.live {
                Button { jobs.cancel(job.id) } label: { Label("Stop", systemImage: "stop.fill") }
                    .buttonStyle(StatusButtonStyle(prominent: true))
                    .help("Stop the AI's work on this item").accessibilityLabel("Stop the AI")
            } else if failed {
                Button { jobs.retry(node.id) } label: { Label("Try again", systemImage: "arrow.clockwise") }
                    .buttonStyle(StatusButtonStyle(prominent: true))
                // The way out, when the app knows one: another model, or the facts to report.
                #if os(macOS)
                if job.fix == .changeModel || job.fix == .editItem {
                    SettingsLink { Label("Settings", systemImage: "gear") }.buttonStyle(StatusButtonStyle(prominent: false))
                }
                #endif
                if job.errorDetails != nil {
                    Button { Clipboard.copy(job.failureReport) } label: { Label("Copy details", systemImage: "doc.on.doc") }
                        .buttonStyle(StatusButtonStyle(prominent: false))
                        .help("Copy what happened, to paste into a bug report")
                }
                Button("Dismiss") { jobs.dismissFailure(node.id) }
                    .buttonStyle(StatusButtonStyle(prominent: false))
            }
        }
        .font(Appearance.shared.font.font(.caption))
        .foregroundStyle(failed ? Color.red : Color.ink.opacity(0.55))
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    private var showsAIControl: Bool { working || jobs.failure(for: node.id) != nil || jobs.unseen.contains(node.id) }
    private func rowGlyph(_ name: String, label: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.ink)
                .frame(width: 28, height: 22)
                .contentShape(Rectangle().inset(by: -6))
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(label)
    }
    /// The glyph for "have the AI do this now": a wand, not an arrow or a plane, which read as share or send.
    static let sendToAISymbol = "wand.and.stars"
    /// The wand in the item's field: hand this item to the AI now. An item that was mine (or nobody's) becomes the
    /// AI's, so the holder glyph beside the wand shows where it went; a shared item stays shared.
    private func handOff() {
        commit(); commitNote(convertLists: false)
        if node.assignee == .human || node.assignee == .unassigned { store.update(node) { $0.assignee = .ai }; store.save() }
        jobs.handOff([node.id])
    }
    /// Weave: the item and everything under it, made into one piece of writing by the AI. The piece comes back onto
    /// this item as its result, with links to the items it was woven from.
    private func weave() {
        commit(); commitNote(convertLists: false)
        jobs.weave(node.id)
    }
    private func openPrompt() {
        commit(); commitNote(convertLists: false)
        showPrompt = true
    }
    /// A tap on the item, on its text or on its squares, opens it: the item field and the children are shown.
    private func openItem() {
        withAnimation(.snappy(duration: 0.22)) {
            sel.nodeID = node.id; sel.infoID = node.id
            if hasChildren && node.collapsed && !zoomed { toggleChildren() }   // focused on, they are on screen anyway
        }
    }
    /// A tap on an open item's squares closes it: the field goes away and the children are hidden.
    private func closeItem() {
        endEdit(); noteFocused = false; noteTyping = false
        withAnimation(.snappy(duration: 0.22)) {
            sel.infoID = nil; if sel.nodeID == node.id { sel.nodeID = nil }
            if hasChildren && !node.collapsed { toggleChildren() }
        }
    }
    /// The item focused on stays open: there, this only ends the typing.
    private func toggleInfo() { if zoomed { if typing { doneItem() } } else if open { closeItem() } else { openItem() } }
    /// Done: save what was typed, put the keyboard away and close the item (the one focused on stays open). The
    /// children stay as they are.
    private func doneItem() {
        commit(); commitNote(convertLists: true)
        endEdit(); noteFocused = false; noteTyping = false
        withAnimation(.snappy(duration: 0.22)) { sel.infoID = nil; if sel.nodeID == node.id { sel.nodeID = nil } }
    }
    /// Return in the item's text: OK, the same as the checkmark.
    private func returnPressed() { doneItem(); store.save() }
    /// The text without the newline, when the change from `old` to `new` was Return being pressed; nil when it was
    /// anything else (several lines pasted, for example). The newline goes at the cursor, which can be mid-text.
    nonisolated static func returnTyped(from old: String, to new: String) -> String? {
        let parts = new.components(separatedBy: "\n")
        guard parts.count == 2 else { return nil }
        let text = parts.joined()
        // At the end: also when the keyboard corrected the last word in the same change.
        return parts[1].isEmpty || text == old ? text : nil
    }
    /// Command-Return while the item is open: a new item below it, ready to type. Unseen; it only carries the key.
    private var newItemShortcut: some View {
        Button("New Item Below") { commit(); onKey(.enter) }
            .keyboardShortcut(.return, modifiers: .command)
            .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty || showPrompt)
            .buttonStyle(.plain)
            .opacity(0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
    /// The check box of a to-do: done, or not done again.
    private func toggleChecked() {
        withAnimation(.snappy(duration: 0.2)) { _ = store.setChecked(node, !node.isChecked) }
        store.save()
    }
    /// The target button: makes the item a to-do, or an ordinary item again. One with a date asks first, as the date
    /// goes with it.
    private func toggleTodo() {
        commit()
        if node.due != nil { askNotTodo = true } else { setTodo(!node.isTodo) }
    }
    private func setTodo(_ on: Bool) {
        withAnimation(.snappy(duration: 0.2)) { store.setTodo(node, on) }
        store.save()
    }
    private func toggleChildren() { store.update(node) { $0.collapsed.toggle() }; store.save() }

    /// SwiftData traps when a deleted model's attributes are read, and a row can be re-rendered once more after its node
    /// is deleted (before @Query drops it). Render nothing for a deleted node.
    private var gone: Bool { node.isDeleted || node.modelContext == nil }
    /// Nothing typed in the item, nothing attached or under it, and none of its sheets up.
    private var isBlank: Bool {
        !gone && OutlineView.nothingTyped(title: title, note: note, storedNote: noteSource) && !hasChildren && node.artifact == nil
            && attachments.isEmpty && links.isEmpty && !showPhotos && !showFiles && !showLinkEntry && !showCalendar && !showLinkPicker && movingAttachment == nil && !showPrompt && !showPeople && !showColors && node.due == nil && store.children(of: node.id).isEmpty
    }

    var body: some View {
        // Files, photos and links dragged onto the row are attached to its item.
        if gone { EmptyView() } else {
            content.modifier(FileDrop(nodeID: node.id))
                .confirmationDialog("Make this an ordinary item?", isPresented: $askNotTodo, titleVisibility: .visible) {
                    Button("Remove To-Do and Date", role: .destructive) { setTodo(false) }
                    Button("Cancel", role: .cancel) {}
                } message: { Text("Its check box and its date are removed.") }
        }
    }

    /// The item's mark (its oval): the handle to open, zoom and move it. Before the text, or above the focus card.
    private var mark: some View {
        DepthBars(node: node, depth: depth, hasChildren: hasChildren, trail: trail, color: color, open: open && !bare, hiddenCount: hiddenCount, countShown: zoomed,
                  onCheck: checkable ? { toggleChecked() } : nil, overdue: overdue, indicators: indicators, blink: (node.isQuickNote || isNew) && !lifting)
            .padding(.vertical, 4)   // wider grab area (the circle and the space left of it are a touch target)
            .contentShape(Rectangle())
            // Tap: open the item (again: close it). Hold: zoom in (on the zoomed item: zoom out). Hold and
            // move: drag.
            .onTapGesture { squareTapped() }
            #if os(iOS)
            .gesture(holdDrag())
            #else
            .simultaneousGesture(handleGesture())
            #endif
            .alignmentGuide(.rowLine) { _ in 4 + StatusBar.h / 2 }   // middle of the bars
            .help(summary + (zoomed ? "" : open ? " · tap to close" : hasChildren && childrenShown ? " · tap to hide children" : " · tap to open") + (zoomed ? " · hold to zoom out" : " · hold to zoom in · hold and drag to move"))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(summary)
            .accessibilityHint(zoomed ? "" : open ? "Closes the item" : hasChildren && childrenShown ? "Hides its children" : "Opens the item")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { commit(); toggleInfo() }
            .accessibilityAction(named: node.isChecked ? "Uncheck" : "Check off") { if checkable { toggleChecked() } }
            .accessibilityAction(named: "Zoom in") { commit(); onZoom() }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
        HStack(alignment: .rowLine, spacing: 0) {
            if showsMark { mark }

            VStack(alignment: .leading, spacing: 2) {
            // Closed: plain text. Tap: type in it, where it is. Hold: zoom in, as on the oval. Hold and move: drag.
            // Open, or the item focused on: the text is a field, with the item's controls under it.
            if !open {
                // An empty quick note shows only its blinking mark, with no placeholder text beside it.
                // Its tags are links to their pages (in the text's own color, underlined).
                Text(title.isEmpty ? AttributedString(node.isQuickNote ? " " : "New item") : TagLink.linked(title))
                    .font(titleFont)
                    .strikethrough(done)
                    .foregroundStyle(title.isEmpty ? Color.ink.opacity(0.3) : done ? Color.ink.opacity(0.4) : Color.ink)
                    .tint(done ? Color.ink.opacity(0.4) : Color.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture { tapped() }
                    // iPhone/iPad: a UIKit long press (see TouchGestures.swift); SwiftUI drag gestures here stop the list from
                    // scrolling on iOS 18+. A swipe fails the hold and scrolls; once lifted, scrolling is disabled.
                    #if os(iOS)
                    .gesture(holdDrag())
                    #else
                    .simultaneousGesture(handleGesture())
                    #endif
            } else {
            // Open: the title at the field's full width, with the item's controls on their own line below it.
            VStack(alignment: .leading, spacing: 6) {
            // The title, and in the field's upper right corner the button that focuses on this item (zooms in to it;
            // on the item already zoomed into, it zooms back out). The same as holding the item's oval.
            HStack(alignment: .top, spacing: 4) {
            TextField(focusCard ? "Untitled" : "", text: $title, axis: .vertical)
                .textFieldStyle(.plain)
                .font(focusCard ? Appearance.shared.font.font(.title2, weight: .bold) : titleFont)
                .fixedSize(horizontal: false, vertical: true)   // wraps to as many lines as it needs
                .frame(maxWidth: .infinity, alignment: .leading)
                .foregroundStyle(done ? Color.ink.opacity(0.4) : Color.ink)
                .overlay(alignment: .topLeading) { if done { fieldStrike } }
                .focused(focused, equals: node.id)
                .onAppear { if editRequest == node.id { claimEdit() } }
                .onChange(of: editRequest) { _, r in if r == node.id { claimEdit() } }
                // Return is OK: it saves the text and closes the item, as the checkmark does (the field is multi-line, so
                // a typed newline is caught here too). Command-Return makes a new item below. Several lines pasted
                // without a list are joined into one, and the item stays open.
                // Text with a list under its first line (pasted, usually): the list lines become children instead.
                .tint(bare ? Color.clear : nil)   // the blinking oval is the cursor until something is typed
                .onChange(of: title) { old, v in
                    if bare && !v.isEmpty { onType() }
                    guard v.contains("\n") else { return }
                    if let kept = NodeRow.returnTyped(from: old, to: v) { title = kept; returnPressed(); return }
                    let lines = v.components(separatedBy: "\n")
                    let (rest, items) = ListText.extract(from: lines.dropFirst().joined(separator: "\n"), includeLastLine: true)
                    if items.isEmpty { title = v.replacingOccurrences(of: "\n", with: " "); return }
                    // The list goes into the notes, as typed; it becomes children when the item closes.
                    let head = ListText.item(lines[0])?.title ?? lines[0]
                    title = ([head] + rest.components(separatedBy: "\n")).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
                    commit()
                    let listText = lines.dropFirst().filter { ListText.item($0) != nil }.joined(separator: "\n")
                    note = note.isEmpty ? listText : note + "\n" + listText
                    _ = items
                }
                .onSubmit { returnPressed() }
                .background { newItemShortcut }
                #if os(macOS)
                .onKeyPress(.tab) { commit(); onKey(.tab); return .handled }
                .onKeyPress(.tab, phases: .down) { press in if press.modifiers.contains(.shift) { commit(); onKey(.shiftTab); return .handled }; return .ignored }
                .onKeyPress(.delete) { if title.isEmpty { onKey(.backspaceEmpty); return .handled }; return .ignored }
                .onKeyPress(.upArrow, phases: .down) { p in if p.modifiers.contains(.option) { commit(); onKey(.altUp); return .handled }; return .ignored }
                .onKeyPress(.downArrow, phases: .down) { p in if p.modifiers.contains(.option) { commit(); onKey(.altDown); return .handled }; return .ignored }
                .onKeyPress(.return, phases: .down) { p in if p.modifiers.contains(.shift) { commit(); openNote(); return .handled }; return .ignored }
                #endif
            // Not on the Console's title card: the item is already the page, and the path and the back button lead out.
            if !focusCard && !bare {
            FieldIcon(systemImage: zoomed ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right", width: ItemField.compact) { commit(); onZoom() }
                .disabled(!zoomed && title.trimmingCharacters(in: .whitespaces).isEmpty)
                .help(zoomed ? "Zoom back out" : "Focus on this item")
                .accessibilityLabel(zoomed ? "Zoom back out" : "Focus on this item")
            }
            }
                if !bare {
                    shortTitleOffer
                    controlRow
                }
            }
            }
            if !open { shortTitleOffer }
            // Where the AI stands on this item, under its title: working, failed (and why), or asking something.
            if let job = rowJob { aiStatusLine(job) }
            // The item's notes, read and edited here in the row, only while the item is open, and only once there
            // are notes or the notes button in the controls was tapped (`showNote`): an item with no notes has no
            // empty notes line. Closed, a row is just its title.
            // On the item focused on they are formatted until they are tapped, then typed in where they are.
            if open && showNote {
                if focusCard && !noteTyping, let text = NodeRow.focusNotes(note) {
                    noteStyle(Text(TagLink.linked(styledNotes(text))).fixedSize(horizontal: false, vertical: true))
                        .contentShape(Rectangle())
                        .onTapGesture { openNote() }
                        .accessibilityLabel("Notes")
                        .accessibilityValue(text)
                        .accessibilityHint("Tap to type in the notes")
                } else if focusCard {
                    noteStyle(noteField)
                } else {
                    noteField.foregroundStyle(Color.ink)   // same as the title
                }
            }
            // The item's result (what the AI brought back, a woven piece included) is listed with its attachments,
            // as a file; its text is shown under its row when asked for.
            let resultFile = open ? AttachmentInfo.resultRow(title: node.title, artifact: node.artifact, wovenDate: WeaveLinks.isWoven(node.artifact) ? store.wovenDate(of: node) : nil) : nil
            if open && (!attachments.isEmpty || resultFile != nil) {
                AttachmentList(nodeID: node.id, items: attachments, result: resultFile, onOpenResult: { commit(); sel.resultID = node.id },
                               onDeleteResult: { store.removeResult(of: node); store.save() }, editing: open,
                               onOpen: { a in openAttachment(a) },
                               onDelete: { a in store.deleteAttachment(a); store.save() },
                               onMove: { a in commit(); movingAttachment = a },
                               onAddPhotos: { showPhotos = true }, onAddFiles: { showFiles = true }, onAddLink: { showLinkEntry = true },
                               resultText: { ItemSheetBody(node: node) })
            }
            peopleChips
            tagChips
            if open && !links.isEmpty {
                // Linked items: tap one to go to it; the x removes the link (from both items).
                ItemLinkList(links: links,
                             onOpen: { other in let id = other.id; commit(); sel.open(id) },
                             onRemove: { l in store.deleteAttachment(l.link); store.save() })
            }
            if open {
                suggestionList
            }
            }
            // Open: the column is the item field, one rounded block holding the text and, along its bottom edge, the
            // controls. It reaches left by its own inset so the text stays where it was.
            // The focus card is laid out as a field too, a little roomier, but with no backing.
            .padding(.horizontal, open ? ItemField.inset : 0)
            .padding(.top, fieldTop)
            .padding(.bottom, focusCard ? ItemField.top + 2 : open ? ItemField.top : 0)
            // The title card has no block of its own: it sits straight on the screen's color (the item's).
            .background(boxed ? PanelPalette.field : .clear, in: RoundedRectangle(cornerRadius: 12))
            // Any other open item can sit on an item's color: its field gets the page color under it, so it reads.
            .background(boxed ? Color.canvas : .clear, in: RoundedRectangle(cornerRadius: 12))
            .onPageColor(boxed)
            .padding(.leading, !showsMark ? StatusBar.margin : open ? -ItemField.inset : 0)
            // Middle of the first line of text lines up with the middle of the bars.
            .alignmentGuide(.rowLine) { d in (d[.firstTextBaseline] - fieldTop) * 0.65 + fieldTop }
            Spacer(minLength: 6)
            rowAvatars.alignmentGuide(.rowLine) { d in d[VerticalAlignment.center] }
            marker.alignmentGuide(.rowLine) { d in d[VerticalAlignment.center] }
            if showsAIControl { aiControl.alignmentGuide(.rowLine) { d in d[VerticalAlignment.center] } }
        }
        .padding(.vertical, Appearance.shared.rowPadding)
        .onAppear {
            title = node.title; note = noteSource; showNote = !noteSource.isEmpty; notesAtOpen = noteSource; loaded = true
            if open { jobs.markSeen(node.id) }   // focused on: its result is on show
        }
        // Text is saved however the typing ends: also when the row goes away with the keyboard still in it.
        // On the item focused on there is nothing to close: the end of the typing is the end of the edit.
        .modifier(TypedTextWatch(title: title, note: note, typing: typing,
                                 titleChanged: { v in if !gone { titleUnsaved = v != node.title } },
                                 noteChanged: { v in if !gone { noteUnsaved = v != noteSource } },
                                 typingEnded: { if zoomed && infoOpen { sel.infoID = nil } },
                                 left: { saveUnsaved() }))
        .onChange(of: node.title) { _, v in if v != title { title = v } }
        // Opening the item remembers its notes; closing it saves the notes and turns list lines typed since into children.
        .onChange(of: infoOpen) { _, open in
            if open { notesAtOpen = noteSource; jobs.markSeen(node.id) } else {
                commitNote(convertLists: true); adviceNote = nil; listTrail = []
                // Closed from its notes with nothing typed: the item goes, as when the keyboard leaves its text.
                if isBlank { if sel.nodeID == node.id { sel.nodeID = nil }; store.delete(node); store.save() }
            }
        }
        .onChange(of: noteSource) { _, v in if v != note && !noteFocused { note = v; showNote = !v.isEmpty } }
        // The outline's OK: save everything typed here (text, then notes) and close, as this row's own Done does.
        .onChange(of: sel.saveRequest) { _, _ in if !gone && (infoOpen || typing) { doneItem() } }
        // A result that comes in while the item is open has been seen.
        .onChange(of: jobs.unseen) { _, u in if open && u.contains(node.id) { jobs.markSeen(node.id) } }
        .onChange(of: handleActive) { _, active in if !active { finishDrag() } }
        .sensoryFeedback(.impact(weight: .medium), trigger: lifting) { _, now in now }
        .sheet(isPresented: $showCalendar) {
            DateSheet(date: node.due) { d in store.setDue(node, d); store.save() }.onPageColor()
        }
        .photosPicker(isPresented: $showPhotos, selection: $pickedPhotos, maxSelectionCount: 6, matching: .images)
        .onChange(of: pickedPhotos) { _, items in importPhotos(items) }
        .modifier(AttachmentActions(nodeID: node.id, showFiles: $showFiles, showLink: $showLinkEntry, preview: $previewURL))
        .sheet(isPresented: $showLinkPicker) {
            LinkPicker(nodeID: node.id).onPageColor()   // link mode: the whole outline; tap items to link or unlink them
        }
        .sheet(item: $movingAttachment) { a in
            LinkPicker(nodeID: node.id, moving: a).onPageColor()   // move mode: tap the item the attachment goes to
        }
        .sheet(isPresented: $showPrompt) {
            PromptSheet(nodeID: node.id).onPageColor()
        }
        .sheet(isPresented: $showPeople) {
            PeoplePicker(nodeID: node.id).onPageColor()
        }
        .sheet(item: $viewing) { a in
            AttachmentViewer(attachment: a) { viewing = nil; store.deleteAttachment(a); store.save() }.onPageColor()
        }
        .alert(runFailure?.failedLead ?? "The AI did not finish", isPresented: Binding(get: { runFailure != nil }, set: { if !$0 { runFailure = nil } })) {
            Button("Try again") { jobs.retry(node.id) }
            if let f = runFailure, f.errorDetails != nil { Button("Copy details") { Clipboard.copy(f.failureReport) } }
            Button("OK", role: .cancel) { jobs.dismissFailure(node.id) }
        } message: { Text(runFailure.map { $0.error.isEmpty ? "Did not finish." : $0.error } ?? "") }
        .onChange(of: focused.wrappedValue) { old, new in
            if new == node.id { sel.nodeID = node.id; sel.infoID = node.id; if editRequest == node.id { editRequest = nil } }
            if loaded && old == node.id && new != node.id {
                commit()
                // Left with no text at all: the item is removed (this is how an item is deleted on a touch screen).
                // Not while its photo picker is up (it takes the keyboard away), nor once it holds a file or a child.
                // Notes typed but not saved yet count as text: an item with only notes is kept.
                // Nor when the keyboard has only moved to its notes.
                if !noteTyping && isBlank { deleteItem() }
            }
        }
        }
        .background(sel.nodeID == node.id && !open ? Color.ink.opacity(0.05) : .clear, in: RoundedRectangle(cornerRadius: 6))
        .background(GeometryReader { g in Color.clear.preference(key: RowFrameKey.self, value: [node.id: g.frame(in: .named("outline"))]) })
        .offset(x: pull + (lifting ? drag.dx * 0.3 : 0), y: lifting ? drag.dy : 0)
        .background(Color.canvas.opacity(lifting ? 1 : 0), in: RoundedRectangle(cornerRadius: 6))
        .onPageColor(lifting)
        .shadow(color: .black.opacity(lifting ? 0.18 : 0), radius: lifting ? 8 : 0, y: 2)
        .opacity(lifting ? 0.92 : 1)
        // Held: the row puffs up, the start of the balloon that fills the page if it is released in place.
        .animation(.bouncy(duration: 0.45, extraBounce: 0.25)) { $0.scaleEffect(lifting ? 1.06 : 1, anchor: .leading) }
        .zIndex(lifting ? 1 : 0)
        // Arrows sit at fixed edges: ← outdent on the left, → indent on the right. Pull toward an arrow to use it.
        .overlay(alignment: .leading) { pullArrow("arrow.left", active: pull < -pullThreshold, show: pull < -8).offset(x: 4) }
        .overlay(alignment: .trailing) { pullArrow("arrow.right", active: pull > pullThreshold, show: pull > 8).offset(x: 4) }
        #if os(iOS)
        .gesture(HorizontalPanGesture(onChanged: { t in pullChanged(t) }, onEnded: { t, vx in
            pullEnded(isBack: swipeBack && OutlineView.isBackSwipe(dx: t.width, dy: t.height, vx: vx))
        }))
        .gesture(PinchGesture { scale in pinched(scale) })
        #else
        .simultaneousGesture(MagnifyGesture().onEnded { v in pinched(v.magnification) })
        .simultaneousGesture(pullGesture)
        #endif
        #if os(macOS)
        // Right-click menu on the Mac. On iPhone/iPad a long-press context menu would take over the touch and cancel
        // the hold-and-drag on the bars (and the long press that opens the action strip), so the strip is used there.
        .contextMenu { menu }
        #endif
    }

    /// Pull to move: drag the row left to outdent (←), right to indent (→). The text moves the way it will land.
    private var pullGesture: some Gesture {
        DragGesture(minimumDistance: 16, coordinateSpace: .local)
            .onChanged { v in pullChanged(v.translation) }
            .onEnded { v in pullEnded(isBack: swipeBack && OutlineView.isBackSwipe(v)) }
    }
    private func pullChanged(_ t: CGSize) {
        guard drag.id == nil, abs(t.width) > abs(t.height) * 1.2 else { return }
        var x = t.width
        if node.isProject && x < 0 { x = 0 }
        pull = max(-pullThreshold * 1.6, min(pullThreshold * 1.6, x * 0.6))
    }
    /// `isBack`: the swipe was the page's "up a level" gesture, so it must not also outdent.
    private func pullEnded(isBack: Bool) {
        let p = pull
        withAnimation(.snappy(duration: 0.22)) { pull = 0 }
        if isBack { return }
        if p < -pullThreshold { commit(); onKey(.shiftTab) }
        else if p > pullThreshold { commit(); onKey(.tab) }
    }

    #if os(iOS)
    /// Hold 0.25 s to lift (release without moving = zoom, on the text or on the oval), then move to drag.
    private func holdDrag() -> HoldDragGesture {
        HoldDragGesture(onBegan: { lift() }, onChanged: { t in
            guard drag.id == node.id else { return }
            drag.dx = t.width; drag.dy = t.height
            onDragChanged(drag.dx, drag.dy)
        }, onEnded: { finishDrag() })
    }
    #endif
    private func lift() {
        guard drag.id == nil else { return }
        holdFired = true
        pull = 0; commit(); drag.origin = drag.frames[node.id]; drag.id = node.id; drag.dx = 0; drag.dy = 0
    }
    /// Single tap on the text: type in it, right there, with the item's controls under it.
    /// Releasing a long press also completes a tap; that tap is ignored.
    private func tapped() {
        if holdFired { holdFired = false; return }
        startEdit()
    }
    /// Tap on the squares: open the item, or close it if it is open. Same hold guard as `tapped()`.
    /// Tap on the oval: open the item (its notes and controls) and show its children. Tap again: close it and hide
    /// them. A closed item whose children are showing just hides them, so folding it up is one tap.
    private func squareTapped() {
        if holdFired { holdFired = false; return }
        commit()
        if !open && hasChildren && childrenShown { withAnimation(.snappy(duration: 0.22)) { toggleChildren() } } else { toggleInfo() }
    }

    /// The bars are the handle: press and hold (0.25 s), then drag to move the item anywhere in the outline; horizontal
    /// position while dragging picks the depth at the drop point. The hold keeps ordinary swipes scrolling the list, and
    /// movement is measured in global coordinates so the lifted row's own offset doesn't feed back into the drag.
    private func handleGesture() -> some Gesture {
        LongPressGesture(minimumDuration: 0.25)
            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .global))
            .updating($handleActive) { v, active, _ in if case .second(true, _) = v { active = true } }
            .onChanged { v in
                guard case .second(true, let d) = v else { return }
                lift()
                guard let d else { return }
                drag.dx = d.translation.width; drag.dy = d.translation.height
                onDragChanged(drag.dx, drag.dy)
            }
    }
    /// Ends a lift whether the gesture finished or was cancelled (GestureState resets in both cases; onEnded does not
    /// run on cancel, which used to leave the row stuck lifted).
    private func finishDrag() {
        guard drag.id == node.id else { return }
        // Held and released without moving: zoom into the item (on the zoomed item: back out).
        let still = abs(drag.dx) < 6 && abs(drag.dy) < 6
        drag.dx = 0; drag.dy = 0
        // The release's tap (if any) arrives about now; stop ignoring taps shortly after.
        Task { @MainActor in try? await Task.sleep(for: .milliseconds(400)); holdFired = false }
        if still {
            drag.target = nil; onDrop()
            onZoom()
            return
        }
        withAnimation(.snappy(duration: 0.22)) { onDrop() }
    }

    private func pullArrow(_ name: String, active: Bool, show: Bool) -> some View {
        Image(systemName: name)
            .font(.system(size: 13, weight: active ? .bold : .regular))
            .foregroundStyle(active ? Color.ink : Color.ink.opacity(0.35))
            .padding(6)
            .background(Color.canvas.opacity(0.9), in: Circle())
            .onPageColor()
            .opacity(show ? 1 : 0)
            .allowsHitTesting(false)
    }

    /// The people tagged on the item, with their avatars.
    private var taggedPeople: [Person] { peopleDirectory.people(on: node) }

    /// A closed row: the avatars of the people on it, at its right.
    @ViewBuilder private var rowAvatars: some View {
        if !open {
            let people = taggedPeople
            if !people.isEmpty { AvatarStack(people: people).padding(.trailing, 6) }
        }
    }

    /// The open item: the people on it, each an avatar and name.
    @ViewBuilder private var peopleChips: some View {
        if open {
            let people = taggedPeople
            if !people.isEmpty {
                ItemPeopleRow(people: people,
                              onOpen: { p in commit(); sel.openPerson(p.handle) },
                              onRemove: { p in removePerson(p.handle) },
                              onAdd: { openPeople() })
                    .padding(.top, 4)
            }
        }
    }

    /// The open item: its hashtags, each a link to its page.
    @ViewBuilder private var tagChips: some View {
        if open {
            let tags = node.tags.filter { !$0.hasPrefix("@") }.sorted()
            if !tags.isEmpty { ItemTagRow(tags: tags) { t in commit(); sel.openTag(t) }.padding(.top, 4) }
        }
    }

    private func openPeople() {
        commit(); commitNote(convertLists: false)
        showPeople = true
    }
    private func removePerson(_ handle: String) {
        commit(); commitNote(convertLists: false)
        store.detach(handle, from: node); store.save()
        note = noteSource
        title = node.title
    }

    private var summary: String {
        if node.isProject { return "Project" }
        var parts = [node.state.label, node.assignee.label]
        parts += node.tags.sorted().map(Tags.label)
        if node.isYourTurn { parts.append("your turn") }
        return parts.joined(separator: " · ")
    }

    /// Right edge: due date and "your turn" for a single item. Parents show nothing here. The bars carry everything else.
    @ViewBuilder private var marker: some View {
        if !hasChildren && !node.isProject {
            HStack(spacing: 8) {
                if let due = node.due, node.state != .done {
                    Text(due.dueLabel()).font(.caption2.weight(overdue ? .semibold : .regular)).foregroundStyle(overdue ? Color.red : Color.ink.opacity(0.45))
                        .accessibilityLabel(overdue ? "Overdue: " + due.agendaLabel : "Due " + due.agendaLabel)
                }
                if !links.isEmpty && !linkShownInMark {   // normally a glyph in the mark; here only when it has no room
                    Image(systemName: ItemLink.symbol).font(.system(size: 9, weight: .semibold)).foregroundStyle(Color.ink.opacity(0.45))
                        .accessibilityLabel(links.count == 1 ? "1 linked item" : "\(links.count) linked items")
                }
                if node.isYourTurn && node.state != .done { Dot(label: "your turn", filled: true) }
            }
        }
    }

    /// The item field's controls, as bare glyphs on their own line under the title, always in the same order:
    /// to-do (the target) with, on a to-do, its check box joined to it and its date beside them;
    /// the AI (tap: have the AI do this now; touch and hold, or right-click on the Mac: apply a prompt, weave); apply
    /// a prompt; notes (shows the item's notes and puts the cursor there; the notes are hidden until then unless the
    /// item has some); people; the item's color; + (a menu on a tap: new item below, new child, attach, link to an item); and "more"
    /// (what the AI last brought back, delete). While a result awaits review the AI's place goes
    /// to Redo and Approve, and its prompt and weave are in "more". At the far end, the OK checkmark closes the item (or Return in its text, or Esc).
    /// Side of the OK checkmark at the end of the controls.
    static let okSize: CGFloat = 26
    @ViewBuilder private var controlRow: some View {
        Group {
            if node.isTodo {
                // Too narrow for one line (a phone): the to-do's own controls stay where they are and the others go under
                // them, so nothing runs off the edge.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 0) { todoControls; otherControls }
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 0) { todoControls }.frame(minHeight: Self.okSize)
                        otherControls
                    }
                }
            } else {
                HStack(spacing: 0) { todoControls; otherControls }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // The first glyph lines up with the text's left edge.
        .padding(.horizontal, -(ItemField.compact - 18) / 2)
    }
    /// The controls after the to-do's.
    @ViewBuilder private var otherControls: some View {
        let empty = title.trimmingCharacters(in: .whitespaces).isEmpty
        let reviewing = node.state == .review
        let aiHelp: String = working ? "The AI is working on this" : "AI: hand off, apply a prompt, weave"
        let moreHasMiddle: Bool = node.isQuickNote || reviewing
        HStack(spacing: 0) {
            // The AI. (There is no glyph for who holds the item: handing an item to the AI makes the AI its holder.)
            // One wand, a menu on a tap: hand off, apply a prompt, weave (each named, so the choice is plain).
            HStack(spacing: 0) {
                if reviewing {
                    // The AI's result is waiting: have it redone (answers and corrections typed in the notes go
                    // along), or approve it (the item is the owner's again).
                    FieldIcon(systemImage: "arrow.counterclockwise", width: ItemField.compact) { commitNote(convertLists: false); try? store.reject(node, note: ""); store.save(); jobs.handOff([node.id]) }.help("Have the AI redo it").accessibilityLabel("Redo")
                    FieldIcon(systemImage: "checkmark.seal.fill", on: true, width: ItemField.compact) { try? store.approve(node); store.save() }.help("Approve the result").accessibilityLabel("Approve result")
                } else {
                    FieldMenu(systemImage: Self.sendToAISymbol, on: !(empty || working)) {
                        if !node.isProject {
                            Button { handOff() } label: { Label("Have the AI Do It", systemImage: Self.sendToAISymbol) }
                                .disabled(empty || working)
                        }
                        aiMenuItems(empty: empty)
                    }
                        .help(aiHelp)
                        .accessibilityLabel("AI")
                        .accessibilityHint("Opens a menu: hand off, apply a prompt, weave")
                }
            }
            // Notes: shows the notes under the title and puts the cursor there. Lit while the item has notes.
            FieldIcon(systemImage: "text.alignleft", on: !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, width: ItemField.compact) { openNote() }
                .help(showNote ? "Edit the notes" : "Add notes").accessibilityLabel("Notes")
            // People: attach people to the item, or take them off. Lit while someone is on it.
            FieldIcon(systemImage: "person.crop.circle.badge.plus", on: !node.people.isEmpty, width: ItemField.compact) { openPeople() }
                .help(node.people.isEmpty ? "Attach people" : "People on this item")
                .accessibilityLabel("People")
            colorControl
            // +: a menu, opened by a tap. A new item below, a new child, attachments, a link to another item. An item
            // with no text is removed when the keyboard leaves it, so it can't take a child, a sibling or an item
            // link yet; it can take attachments.
            FieldMenu(systemImage: "plus") {
                if NodeRow.offersItemBelow(focusedOn: zoomed || focusCard) {
                    Button { commit(); onKey(.below) } label: { Label("New Item Below", systemImage: "plus") }.disabled(empty)
                }
                Button { commit(); onKey(.child) } label: { Label("New Child Item", systemImage: "arrow.turn.down.right") }.disabled(empty)
                Divider()
                AttachMenuItems(onAddPhotos: { showPhotos = true }, onAddFiles: { showFiles = true }, onAddLink: { commit(); showLinkEntry = true })
                Button { commit(); showLinkPicker = true } label: { Label("Link to Item\u{2026}", systemImage: ItemLink.symbol) }.disabled(empty)
            }
                .help("Add: new item (\u{2318}Return), new child, attach, link")
                .accessibilityLabel("Add").accessibilityHint("Opens a menu: new item, new child, attach, link")
            // The rest, used less often. Delete is here; an item with children asks whether they go too.
            Menu {
                // What the AI last brought back, in a line.
                if let job = finishedJob {
                    Text(job.statusLine)
                    Divider()
                }
                // A quick note: put it in the outline (at the end; drag it for an exact place).
                if node.isQuickNote {
                    Button { commit(); onKey(.shiftTab) } label: { Label("Move into Outline", systemImage: "arrow.up.to.line") }
                        .disabled(empty)
                }
                if reviewing { aiMenuItems(empty: empty) }
                if moreHasMiddle { Divider() }
                Button(role: .destructive) { askDelete() } label: { Label("Delete Item", systemImage: "trash") }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Color.ink.opacity(0.5))
                    .frame(width: ItemField.compact, height: 22)
                    .contentShape(Rectangle().inset(by: -6))
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .help("More").accessibilityLabel("More")
            Spacer(minLength: 0)
            // OK: saves what was typed and closes the item. At the end of the item's own controls, so it travels
            // with the field (above the keyboard) and is never pushed off screen or under a system strip. Return and Esc too.
            // On the item focused on it is here only while typing.
            if NodeRow.showsDone(typing: typing, focusedOn: zoomed) { doneButton }
        }
        .frame(minHeight: Self.okSize)   // the same height with and without the checkmark
    }
    /// To-do: the target makes the item a to-do, or an ordinary item again. On a to-do its check box comes out of the
    /// target and the two sit in one capsule, so the button and the box it makes read as one control; the date is next to
    /// them. The target comes first and stays where it is: a second tap on it undoes the first, and never checks the box.
    @ViewBuilder private var todoControls: some View {
        HStack(spacing: 0) {
            FieldIcon(systemImage: Store.todoSymbol, on: node.isTodo, width: ItemField.compact) { toggleTodo() }
                .help(node.isTodo ? "To-do (tap to make it an ordinary item)" : "Make it a to-do")
                .accessibilityLabel("To-do").accessibilityValue(node.isTodo ? "On" : "Off")
            if node.isTodo {
                TodoBox(node: node, size: 16, touch: 26)
                    .frame(height: 24)
                    .transition(.scale(scale: 0.4, anchor: .leading).combined(with: .opacity))
            }
        }
        .background { if node.isTodo { Capsule().fill(Color.ink.opacity(0.1)).transition(.opacity) } }
        if node.isTodo { dateControl }
    }
    /// A to-do's date, or a way to add one: in words on the title card, else the calendar (lit while there is a date).
    @ViewBuilder private var dateControl: some View {
        let label = node.due.map { "Date: " + $0.agendaLabel } ?? "Add a date"
        Group {
            if focusCard && (node.due != nil || !done) {
                Button { commit(); showCalendar = true } label: {
                    Text(node.due.map(NodeRow.focusDue) ?? "ADD DATE")
                        .font(PanelPalette.label(.caption))
                        .tracking(0.6)
                        .foregroundStyle(overdue ? Color.red : Color.ink.opacity(0.6))
                        .lineLimit(1).fixedSize()
                        .padding(.horizontal, 8)
                        .frame(height: 24)
                        .contentShape(Rectangle().inset(by: -4))
                }
                .buttonStyle(.plain)
            } else {
                FieldIcon(systemImage: "calendar", on: node.due != nil, width: ItemField.compact) { commit(); showCalendar = true }
            }
        }
        .help(label)
        .accessibilityLabel(label).accessibilityHint("Opens the calendar")
    }
    /// The item's color: a box with the scheme's palette. Lit while the item has a color of its own choosing.
    private var colorControl: some View {
        FieldIcon(systemImage: "paintpalette", on: pickedColor != nil, width: ItemField.compact) { commit(); showColors = true }
            .help("Pick a color").accessibilityLabel("Color")
            // No side is asked for: the box goes above or below the strip, wherever there is room for all of it.
            .popover(isPresented: $showColors) {
                ItemColorPicker(node: node, picked: pickedColor) { place in
                    withAnimation(.easeOut(duration: 0.2)) { store.setColor(place, for: node.id); store.save() }
                    showColors = false
                }
                .onPageColor()
                .presentationCompactAdaptation(.popover)
            }
    }
    private var doneButton: some View {
        Button { doneItem(); store.save() } label: {
            Image(systemName: "checkmark")
                .font(.system(size: 13, weight: .heavy))
                .foregroundStyle(PanelPalette.text(on: PanelPalette.peach))
                .frame(width: Self.okSize, height: Self.okSize)
                .background { Circle().fill(PanelPalette.peach) }
                .contentShape(Circle().inset(by: -6))
        }
        .buttonStyle(.plain)
        .keyboardShortcut(.escape, modifiers: [])
        .help(typing ? "Done typing" : "Close the item")
        .accessibilityLabel("Done").accessibilityHint(typing ? "Puts the keyboard away" : "Closes the item")
    }
    /// What is behind the AI glyph: apply a prompt, and on an item with items under it, weave.
    @ViewBuilder private func aiMenuItems(empty: Bool) -> some View {
        Button { openPrompt() } label: { Label("Apply a Prompt\u{2026}", systemImage: PromptBrief.symbol) }
            .disabled(empty || working)
        if hasChildren {
            Button { weave() } label: { Label("Weave into One Piece", systemImage: WeaveBrief.symbol) }
                .disabled(empty || working)
        }
    }

    /// Opens an attachment: a photo full size, a file in Quick Look (from a temporary copy), a link in the browser.
    private func openAttachment(_ a: Attachment) {
        switch a.kind {
        case .photo: viewing = a
        case .file: if let data = a.data { previewURL = AttachmentFiles.temporaryCopy(id: a.id, name: a.urlString, data: data) }
        case .link, .item: if let u = a.url { openURL(u) }
        }
    }
    /// Stores the picked photos on the item, downscaled.
    private func importPhotos(_ items: [PhotosPickerItem]) {
        guard !items.isEmpty else { return }
        let id = node.id
        pickedPhotos = []
        Task { @MainActor in
            for item in items {
                if let raw = try? await item.loadTransferable(type: Data.self), let jpeg = AttachmentImage.downscaled(raw) {
                    store.addPhoto(jpeg, to: id)
                }
            }
            store.save()
        }
    }
    /// The AI's feedback on the item, inside its field: each suggestion with a button to accept it and one to
    /// dismiss it. There is no chat; a suggestion is acted on by tapping.
    @ViewBuilder private var suggestionList: some View {
        if !suggestions.isEmpty || adviceNote != nil {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(suggestions) { p in
                    SuggestionRow(proposal: p,
                                  onAccept: { withAnimation(.snappy(duration: 0.22)) { accept(p) } },
                                  onDismiss: { withAnimation(.snappy(duration: 0.22)) { store.dismiss(p); store.save() } })
                }
                if let m = adviceNote {
                    Text(m).font(Appearance.shared.font.font(.body)).foregroundStyle(Color.ink.opacity(0.5))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.top, 6)
        }
    }
    private func accept(_ p: Proposal) {
        try? store.accept(p)
        if p.type == .decompose && node.collapsed { store.update(node) { $0.collapsed = false } }   // show the new children
        store.save()
    }
    // Bindings for the strip pickers; they write through the store so undo and save work.
    private var assigneeBinding: Binding<Assignee> { Binding(get: { node.assignee }, set: { v in store.update(node) { $0.assignee = v }; store.save() }) }

    @ViewBuilder private var menu: some View {
        // This item and everything under it, as text: to Notes, Messages, Mail…
        ShareLink(item: OutlineText(rootID: node.id), preview: SharePreview(node.title.isEmpty ? "Item" : node.title)) { Label("Share…", systemImage: "square.and.arrow.up") }
        // The AI's result on its own, as a Markdown file or text, for any other app.
        if let a = node.artifact, !a.isEmpty {
            Button { sel.resultID = node.id } label: { Label("Read result", systemImage: "arrow.up.left.and.arrow.down.right") }
            ShareLink(item: ResultFile(title: node.title, markdown: a), preview: SharePreview(ResultFile.filename(for: node.title))) { Label("Share result…", systemImage: "doc.text") }
        }
        Button { openPrompt() } label: { Label("Apply a Prompt\u{2026}", systemImage: PromptBrief.symbol) }
            .disabled(working || node.title.trimmingCharacters(in: .whitespaces).isEmpty)
        if hasChildren {
            Button { weave() } label: { Label("Weave into one piece", systemImage: WeaveBrief.symbol) }.disabled(working)
        }
        Button { toggleTodo() } label: { Label(node.isTodo ? "Not a To-Do" : "Make a To-Do", systemImage: Store.todoSymbol) }
        Divider()
        if !node.isProject {
            Section("Responsible") {
                ForEach(Assignee.allCases) { a in
                    Button { store.update(node) { $0.assignee = a }; store.save() } label: { if node.assignee == a { Label(a.label, systemImage: "checkmark") } else { Text(a.label) } }
                }
            }
            Menu("Status") {
                // Done is not here: only the check box marks an item done. "None" leaves a to-do a to-do.
                ForEach(TaskState.allCases.filter { $0 != .done && $0 != .todo }) { st in
                    Button { store.update(node) { if st == .unset { $0.reopen() } else { $0.state = st } }; store.save() } label: { if node.state == st { Label(st.label, systemImage: "checkmark") } else { Text(st.label) } }
                }
            }
            Divider()
        }
        if node.isQuickNote { Button { commit(); onKey(.shiftTab) } label: { Label("Move into Outline", systemImage: "arrow.up.to.line") } }
        if hasChildren { Button(node.collapsed ? "Show children" : "Hide children") { toggleChildren() } }
        if !node.isProject && !node.isQuickNote {
            ControlGroup {
                Button { onKey(.shiftTab) } label: { Label("Outdent", systemImage: "arrow.left") }
                Button { onKey(.tab) } label: { Label("Indent", systemImage: "arrow.right") }
            }
        }
        Button("Move up") { onKey(.altUp) }
        Button("Move down") { onKey(.altDown) }
        if NodeRow.offersItemBelow(focusedOn: zoomed || focusCard) { Button("Add item below") { onKey(.below) } }
        Button(showNote ? "Edit notes" : "Add notes") { openNote() }
        Button { showLinkPicker = true } label: { Label("Link to Item…", systemImage: ItemLink.symbol) }
        Divider()
        if !zoomed { Button(open ? "Hide Controls" : "Show Controls") { commit(); toggleInfo() } }
        Button("Delete", role: .destructive) { askDelete() }
    }

    /// The notes, as a field to type in.
    private var noteField: some View {
        TextField("", text: $note, axis: .vertical)
            .textFieldStyle(.plain)
            .font(Appearance.shared.font.font(.body))
            .accessibilityLabel("Notes")
            .focused($noteFocused)
            // A list typed here stays text while the item is open; it becomes child items when the item closes.
            // Return ends the field's editing (a text field's rule); here it means "next line", so typing goes on.
            .onChange(of: noteFocused) { _, f in
                if f {
                    noteTyping = true
                    if !infoOpen { withAnimation(.snappy(duration: 0.22)) { sel.nodeID = node.id; sel.infoID = node.id } }
                    return
                }
                if noteContinuing { noteContinuing = false; noteFocused = true } else { commitNote(convertLists: false); noteTyping = false }
            }
            .onSubmit { noteReturn() }
    }
    /// The notes on the card of the item focused on: the same place and size whether read or typed in.
    private func noteStyle(_ notes: some View) -> some View {
        notes
            .font(Appearance.shared.font.font(.body))
            .lineSpacing(4)
            .foregroundStyle(Color.ink.opacity(0.78))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 8)
            .padding(.bottom, 2)
            .overlay(alignment: .top) { Rectangle().fill(Color.ink.opacity(0.12)).frame(height: 1) }
    }
    /// Space above the text in its field.
    private var fieldTop: CGFloat { focusCard ? ItemField.top + 4 : open ? ItemField.top : 0 }

    /// Return in the notes: start a new line and keep typing. A list line just finished becomes a child item.
    /// Return in the notes: a new line, and typing goes on (list lines become children only when the item closes).
    private func noteReturn() {
        // The field may already have put the line break in.
        if !note.isEmpty && !note.hasSuffix("\n") { note += "\n" }
        noteContinuing = true; noteFocused = true
        Task { @MainActor in try? await Task.sleep(for: .milliseconds(400)); noteContinuing = false }
    }
    /// Shows the notes under the title and puts the cursor there. The field is only in the row once `showNote` is
    /// set, so the cursor goes to it a moment later.
    private func openNote() { showNote = true; noteTyping = true; DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { noteFocused = true } }
    /// Clear focus and selection first so nothing reads the node after it is gone, then delete.
    /// Deletes at once when there are no children; otherwise asks whether they go too.
    /// The question is asked by the outline (this row's field closes when the dialog takes focus).
    private func askDelete() {
        guard hasChildren else { deleteItem(); return }
        commit(); endEdit(); noteFocused = false
        sel.deleteAskID = node.id
    }
    /// `keepChildren`: the children move up a level, into the item's place among its siblings, before it goes.
    private func deleteItem(keepChildren: Bool = false) {
        endEdit(); noteFocused = false
        if sel.nodeID == node.id { sel.nodeID = nil }
        if sel.infoID == node.id { sel.infoID = nil }
        store.delete(node, keepChildren: keepChildren); store.save()
    }
    /// Where the row's notes are stored: a task's notes; for a top-level item, the text its agent works toward.
    private var noteSource: String { node.isProject ? node.goal : node.notes }
    /// A long title: a shorter one is offered under it. Not while it is being typed, nor once the item is done.
    @ViewBuilder private var shortTitleOffer: some View {
        if !typing && !done && ShortTitle.isLong(node.title) { ShortTitleOffer(nodeID: node.id, title: node.title) { useShortTitle($0) } }
    }
    /// Takes the shorter title offered; what it leaves out goes above the notes.
    private func useShortTitle(_ short: String) {
        commitNote(convertLists: false)
        withAnimation(.snappy(duration: 0.22)) { store.shorten(node, from: node.title, to: short) }
    }
    /// Saves the notes. With `convertLists` (the item is closing), list lines typed since it opened become children.
    /// Links typed go to the item's chips either way.
    private func commitNote(convertLists: Bool) {
        guard !gone, loaded else { return }
        var n = note.trimmingCharacters(in: .whitespacesAndNewlines)
        if convertLists {
            let (rest, items) = ListText.extract(from: n, includeLastLine: true, keeping: Set(notesAtOpen.components(separatedBy: "\n")))
            store.addListChildren(items, to: node, trail: &listTrail)
            n = rest.components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty || items.isEmpty }.joined(separator: "\n")
            notesAtOpen = n
        }
        if n != noteSource { n = store.popLinks(from: n, on: node, isTitle: false).trimmingCharacters(in: .whitespacesAndNewlines) }
        if n != noteSource { store.update(node) { if $0.isProject { $0.goal = n } else { $0.notes = n } }; store.save() }
        note = n
        showNote = !n.isEmpty
    }

    /// The row is going away: what was typed and not saved yet is saved.
    private func saveUnsaved() {
        if titleUnsaved { commit() }
        if noteUnsaved { commitNote(convertLists: true) }
    }

    private func commit() {
        guard !gone, loaded else { return }
        let kept = store.setTitle(typed: title, on: node)
        if kept != title.trimmingCharacters(in: .whitespaces) { title = kept }
    }
}

/// Follows the typing in a row. (One modifier, so the row's long chain stays quick to type-check.)
private struct TypedTextWatch: ViewModifier {
    let title: String
    let note: String
    let typing: Bool
    let titleChanged: (String) -> Void
    let noteChanged: (String) -> Void
    let typingEnded: () -> Void
    let left: () -> Void

    func body(content: Content) -> some View {
        content
            .onChange(of: title) { _, v in titleChanged(v) }
            .onChange(of: note) { _, v in noteChanged(v) }
            .onChange(of: typing) { _, now in if !now { typingEnded() } }
            .onDisappear { left() }
    }
}

/// A task the AI recommends, shown where it would go in the outline: dimmed, with the reason under it. The plus
/// keeps it (it becomes an item there); the x dismisses it (it is not recommended again).
struct GhostRow: View {
    let proposal: Proposal
    let depth: Int
    let onAccept: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        // Reading a deleted model traps; the row can render once more after it is answered.
        if proposal.isDeleted || proposal.modelContext == nil { EmptyView() } else { content }
    }

    private var content: some View {
        let pl = proposal.payload
        let title = pl["title"] as? String ?? proposal.summary
        let reason = pl["reason"] as? String ?? (proposal.summary == title ? "" : proposal.summary)
        return HStack(alignment: .top, spacing: 6) {
            Image(systemName: "sparkle").font(.system(size: 10, weight: .semibold)).foregroundStyle(Color.ink.opacity(0.4)).padding(.top, 5)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(Appearance.shared.font.font(.body)).foregroundStyle(Color.ink.opacity(0.5))
                    .fixedSize(horizontal: false, vertical: true)
                if !reason.isEmpty {
                    Text(reason).font(Appearance.shared.font.font(.caption)).foregroundStyle(Color.ink.opacity(0.4))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            FieldIcon(systemImage: "plus", on: true, width: 34, action: onAccept).help("Keep: add this task").accessibilityLabel("Keep recommended task")
            FieldIcon(systemImage: "xmark", width: 34, action: onDismiss).help("Dismiss").accessibilityLabel("Dismiss recommended task")
        }
        .padding(.leading, max(0, StatusBar.textStart(depth) - 16))
        .padding(.vertical, 2)
        .accessibilityElement(children: .contain)
    }
}

struct Dot: View {
    let label: String
    let filled: Bool
    var body: some View {
        HStack(spacing: 4) {
            Circle().strokeBorder(Color.ink, lineWidth: 1).background(Circle().fill(filled ? Color.ink : .clear)).frame(width: 7, height: 7)
            Text(label).font(.caption2).foregroundStyle(Color.ink.opacity(0.6))
        }
    }
}

/// Capsule look shared by on-screen actions and menus: optional symbol, optional text; `on` = filled.
struct PillLabel: View {
    var systemImage: String? = nil
    var title: String? = nil
    var on = false
    var chevron = false
    @Environment(\.panelStyle) private var panelStyle
    var body: some View {
        HStack(spacing: 4) {
            if let i = systemImage { Image(systemName: i).font(.system(size: panelStyle ? 13 : 11, weight: panelStyle ? .bold : .semibold)) }
            if let t = title { Text(t).font(.caption.weight(.medium)).lineLimit(1) }
            if chevron { Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).opacity(0.5) }
        }
        .padding(.horizontal, panelStyle ? 14 : (title == nil ? 8 : 10)).padding(.vertical, 6)
        .frame(minWidth: panelStyle ? 46 : 30, minHeight: panelStyle ? 32 : 28)
        .background { Capsule().fill(fill).panelBlink(50 + (title?.count ?? 0)) }
        .foregroundStyle(panelStyle ? PanelPalette.text(on: fill) : (on ? Color.reverseInk : Color.ink.opacity(0.8)))
        .contentShape(Capsule())
    }
    /// In the item sheet: flat colored capsules (peach when on); elsewhere: ink on canvas.
    private var fill: Color {
        if panelStyle { return on ? PanelPalette.peach : PanelPalette.color(for: (systemImage ?? "") + (title ?? "")) }
        return on ? Color.ink : Color.ink.opacity(0.06)
    }
}

/// Small on-screen action: text or symbol (or both); `on` = filled.
struct Pill: View {
    var text: String? = nil
    var systemImage: String? = nil
    var on = false
    let action: () -> Void
    init(_ text: String, on: Bool = false, action: @escaping () -> Void) { self.text = text; self.on = on; self.action = action }
    init(systemImage: String, title: String? = nil, on: Bool = false, action: @escaping () -> Void) { self.systemImage = systemImage; self.text = title; self.on = on; self.action = action }
    var body: some View {
        Button(action: action) { PillLabel(systemImage: systemImage, title: text, on: on) }
            .buttonStyle(.plain)
    }
}

/// A pill that opens a menu of related choices.
struct PillMenu<Content: View>: View {
    var systemImage: String?
    var title: String?
    @ViewBuilder var content: () -> Content
    var body: some View {
        Menu { content() } label: { PillLabel(systemImage: systemImage, title: title) }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
    }
}

/// The app's mark (Shared/CatMark.swift), on the page color.
struct CatLogo: View {
    var body: some View { CatMark(paper: .canvas) }
}

/// Kept for other views that still show a compact chip.
struct Chip: View {
    let text: String
    let color: Color
    var faded = false
    var dashed = false
    var body: some View {
        Text(text).font(.caption2.weight(.medium)).padding(.horizontal, 7).padding(.vertical, 2)
            .background(Color.ink.opacity(0.06), in: Capsule())
            .overlay(Capsule().strokeBorder(Color.ink.opacity(dashed ? 0.6 : 0), style: StrokeStyle(lineWidth: 1, dash: [3, 2])))
            .foregroundStyle(Color.ink.opacity(faded ? 0.4 : 0.8))
    }
}

extension Color {
    /// Ink and canvas follow the system appearance: black on white in light mode, white on black in dark mode.
    static var ink: Color { .primary }
    /// The color scheme's own page color, when it has one (Appearance.palette sets it).
    nonisolated(unsafe) static var canvasOverride: Color?
    #if os(macOS)
    static var canvas: Color { canvasOverride ?? reverseInk }
    /// The opposite of ink, for text on an ink-colored block wherever it sits (the canvas may be a palette's color).
    static var reverseInk: Color { Color(nsColor: .textBackgroundColor) }
    #else
    static var canvas: Color { canvasOverride ?? reverseInk }
    static var reverseInk: Color { Color(uiColor: .systemBackground) }
    #endif
}

/// A harp, for xylophone mode's button: the pillar on the left, the curved neck across the top, the sound box on the
/// diagonal, and three strings between neck and box.
struct HarpIcon: Shape {
    func path(in r: CGRect) -> Path {
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + x * r.width, y: r.minY + y * r.height) }
        let n0 = (0.15, 0.12), n1 = (0.4, -0.02), n2 = (0.6, 0.4), n3 = (0.88, 0.28)
        func neck(_ t: CGFloat) -> (CGFloat, CGFloat) {
            let a = pow(1 - t, 3), b = 3 * pow(1 - t, 2) * t, c = 3 * (1 - t) * t * t, d = t * t * t
            return (a * n0.0 + b * n1.0 + c * n2.0 + d * n3.0, a * n0.1 + b * n1.1 + c * n2.1 + d * n3.1)
        }
        var p = Path()
        p.move(to: pt(0.15, 0.96)); p.addLine(to: pt(n0.0, n0.1))                       // pillar
        p.addCurve(to: pt(n3.0, n3.1), control1: pt(n1.0, n1.1), control2: pt(n2.0, n2.1))  // neck
        p.addLine(to: pt(0.15, 0.96))                                                  // sound box
        for t in [0.28, 0.52, 0.76] as [CGFloat] {
            let (x, y) = neck(t)
            let bottom = 0.96 - (x - 0.15) / (n3.0 - 0.15) * (0.96 - n3.1)
            p.move(to: pt(x, y + 0.04)); p.addLine(to: pt(x, bottom - 0.04))
        }
        return p
    }
}

/// Measures the height of the page as it is with nothing over it. The keyboard, and the bottom bar this is applied
/// outside of (a quick note being written, the search field), come and go over the page without changing it. Reading
/// the list's own height, which they do change, left the tiles at the smaller size after a quick note was closed.
private struct PageHeight: ViewModifier {
    @Binding var height: CGFloat

    func body(content: Content) -> some View {
        content.background {
            Color.clear
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { h in
                    if abs(h - height) > 0.5 { height = h }
                }
                .ignoresSafeArea(.keyboard)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

/// When the last quick note goes and that leaves the list scrolled past its end, with blank space under the page,
/// brings the page back (`scroll`). A list that still reaches the bottom of the screen is left where it is.
private struct NotesGoneScroll: ViewModifier {
    let balloon: ZoomBalloon
    let empty: Bool
    let scroll: () -> Void

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: CGFloat.self) { g in
                // `containerSize` is what is left inside the insets.
                g.contentOffset.y + g.contentInsets.top - max(0, g.contentSize.height - g.containerSize.height)
            } action: { _, past in balloon.pastEnd = past }
            .onChange(of: empty) { _, none in
                guard none else { return }
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(350))   // after the note has gone from the page
                    if balloon.pastEnd > 1 { withAnimation(.snappy(duration: 0.3)) { scroll() } }
                }
            }
    }
}
