import AppIntents
import WidgetKit

/// What a widget lists.
enum WidgetViewKind: String, AppEnum {
    case outline, upcoming, quickNotes
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "View"
    static let caseDisplayRepresentations: [WidgetViewKind: DisplayRepresentation] = [
        .outline: "Outline",
        .upcoming: "Dated items",
        .quickNotes: "Quick notes",
    ]
}

/// How a widget draws: as the app is set (Settings ▸ Appearance ▸ Display), as a list, or as the Console's tiles.
enum WidgetLook: String, AppEnum {
    case app, list, console
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Look"
    static let caseDisplayRepresentations: [WidgetLook: DisplayRepresentation] = [
        .app: "Same as the app",
        .list: "List",
        .console: "Console",
    ]
}

/// An item of the outline, to start a widget at (Edit Widget ▸ Start at).
struct OutlineItemEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Item"
    static let defaultQuery = OutlineItemQuery()
    let id: UUID
    let title: String
    /// Where it sits: its ancestors, top level first ("Home › Garden").
    let path: String
    var displayRepresentation: DisplayRepresentation {
        path.isEmpty ? DisplayRepresentation(title: "\(title)") : DisplayRepresentation(title: "\(title)", subtitle: "\(path)")
    }
    init(_ item: WidgetItem, in s: WidgetSnapshot) {
        id = item.id
        title = item.title.isEmpty ? "Untitled" : item.title
        path = s.ancestors(of: item.id).reversed().map(\.title).joined(separator: " › ")
    }
}

struct OutlineItemQuery: EntityStringQuery {
    private var snapshot: WidgetSnapshot { WidgetVault.snapshot() ?? WidgetSnapshot() }
    /// Items that are not quick notes: a widget starts somewhere in the outline.
    private func outlineItems(_ s: WidgetSnapshot) -> [WidgetItem] {
        let notes = Set(s.quickNoteRows(showDone: true).map(\.id))
        return s.items.filter { $0.parent != WidgetSnapshot.quickNotesID && !notes.contains($0.id) && !s.ancestors(of: $0.id).contains { notes.contains($0.id) } }
    }
    func entities(for identifiers: [UUID]) async throws -> [OutlineItemEntity] {
        let s = snapshot
        return identifiers.compactMap { id in s.item(id).map { OutlineItemEntity($0, in: s) } }
    }
    /// Items with something under them, the outer levels first: the places a widget is most likely to start.
    func suggestedEntities() async throws -> [OutlineItemEntity] {
        let s = snapshot
        return outlineItems(s).filter { $0.childCount > 0 }
            .sorted { s.depth(of: $0.id) < s.depth(of: $1.id) }
            .prefix(60).map { OutlineItemEntity($0, in: s) }
    }
    func entities(matching string: String) async throws -> [OutlineItemEntity] {
        let s = snapshot
        let q = string.lowercased()
        return outlineItems(s).filter { $0.title.lowercased().contains(q) }.prefix(60).map { OutlineItemEntity($0, in: s) }
    }
}

/// The widget's settings (touch and hold the widget ▸ Edit Widget).
struct OutlineWidgetSetup: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Outline"
    static let description = IntentDescription("Your Schrodinger outline: check items off, open an item to see what is under it, and jump into the app.")

    @Parameter(title: "Show", default: .outline)
    var view: WidgetViewKind
    @Parameter(title: "Start at", description: "The item whose children the widget lists. Empty: the whole outline.")
    var start: OutlineItemEntity?
    @Parameter(title: "Show completed items", default: false)
    var showDone: Bool
    @Parameter(title: "Look", default: .app)
    var look: WidgetLook
    @Parameter(title: "Colors", default: .app)
    var colors: WidgetColors

    init() {}
}

/// A widget setup's values, plain (the entry carries these rather than the intent).
struct WidgetSetupValues: Hashable, Sendable {
    var view: WidgetViewKind = .outline
    var start: UUID? = nil
    var showDone = false
    var look: WidgetLook = .app
    var colors: WidgetColors = .app
    /// Names the setup in the widget's saved place (see `WidgetPlace`).
    var key: String { "\(view.rawValue)|\(start?.uuidString ?? "all")|\(showDone ? 1 : 0)" }

    /// Drawn dark whatever the system setting: as the palette's page is; without one, for the Console look.
    func dark(_ s: WidgetSnapshot?, console: Bool) -> Bool {
        s?.canvas != nil ? s?.darkTheme == true : console || s?.darkTheme == true
    }

    init(view: WidgetViewKind = .outline, start: UUID? = nil, showDone: Bool = false, look: WidgetLook = .app, colors: WidgetColors = .app) {
        self.view = view; self.start = start; self.showDone = showDone; self.look = look; self.colors = colors
    }
    init(_ intent: OutlineWidgetSetup) {
        self.init(view: intent.view, start: intent.start?.id, showDone: intent.showDone, look: intent.look, colors: intent.colors)
    }
}

// MARK: - Moving around in the widget (buttons on it)

/// Shows an item's children in the widget (its chevron), or goes back out (the back button). Empty target: the level
/// the widget starts at.
struct ZoomWidgetIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Item in Widget"
    static let isDiscoverable = false
    @Parameter(title: "Setup") var setup: String
    @Parameter(title: "Item") var target: String
    init() {}
    init(setup: String, target: UUID?) { self.setup = setup; self.target = target?.uuidString ?? "" }
    func perform() async throws -> some IntentResult {
        WidgetVault.setPlace(WidgetPlace(zoom: UUID(uuidString: target), page: 0), for: setup)
        return .result()
    }
}

/// Scrolls the widget's list a page up or down.
struct PageWidgetIntent: AppIntent {
    static let title: LocalizedStringResource = "Scroll Widget"
    static let isDiscoverable = false
    @Parameter(title: "Setup") var setup: String
    @Parameter(title: "Pages") var delta: Int
    init() {}
    init(setup: String, delta: Int) { self.setup = setup; self.delta = delta }
    func perform() async throws -> some IntentResult {
        var p = WidgetVault.place(for: setup)
        p.page = max(0, p.page + delta)
        WidgetVault.setPlace(p, for: setup)
        return .result()
    }
}
