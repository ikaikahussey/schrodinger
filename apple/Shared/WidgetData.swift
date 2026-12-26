import Foundation
import Security

// The data the Home Screen and Lock Screen widgets show, and the changes made on them.
//
// The widget runs in its own process (an app extension) and cannot open the app's SwiftData store. The app writes a
// compact copy of the outline (a snapshot) where the widget can read it, and the widget writes the changes made on it
// (an item checked off) where the app picks them up. Both live in the Keychain, in the access group the app and the
// widget share ("<team>.org.schrodinger.app"). A Keychain group needs no App Group or other setup on the developer
// portal, so the widget is signed like the app. Items are kept on this device only and are not synced.
//
// Compiled into the app (iOS and macOS) and into the widget extension.

/// One item as the widget sees it.
struct WidgetItem: Codable, Hashable, Identifiable, Sendable {
    var id: UUID
    var parent: UUID?
    var title: String
    /// `TaskState` raw value ("none", "todo", "in_progress", "blocked", "review", "done").
    var state: String
    var due: Date?
    /// `Assignee` raw value.
    var holder: String
    var collapsed: Bool
    /// Direct children, as the app's marks count them.
    var childCount: Int
    var hasNotes: Bool
    var attachmentCount: Int
    /// Links to other items. Nil from an older app.
    var linkCount: Int? = nil
    /// The palette place of the color picked for the item in the app. Nil: none, or from an older app.
    var color: Int? = nil
    /// The item is a to-do: it has a check box. Nil from an older app.
    var todo: Bool? = nil

    var isTodo: Bool { todo ?? (due != nil || state == "todo" || state == "done") }
    var isDone: Bool { state == "done" }
}

/// The outline as the widget shows it: every item in outline order (each item's children follow it, depth first).
struct WidgetSnapshot: Codable, Sendable, Equatable {
    var generated: Date = Date()
    var items: [WidgetItem] = []
    /// The color scheme's level colors, top level first, as hex ("CC5803"). Empty: use the system's colors.
    var levelColors: [String] = []
    /// Items left out because the outline is longer than a widget can hold.
    var truncated: Int = 0
    /// How the app lays the outline out: "list" or "console" (Settings ▸ Appearance ▸ Display). Nil from an older app.
    var display: String? = nil
    /// The app's Console tile shape: "rounded" or "rectangle" ("tessellation" in data from
    /// older versions, drawn the same as "rectangle").
    var tileShape: String? = nil
    /// The color scheme draws the app dark whatever the system setting (a palette with a dark page).
    var darkTheme: Bool? = nil
    /// The palette's page color, as hex. Nil: the system's (custom colors, or an older app).
    var canvas: String? = nil
    /// The palettes a widget can be set to (Edit Widget ▸ Colors): the day's new ones and the hearted ones.
    var palettes: [ColorSuite]? = nil
    /// The app's typeface: a font family's name, or "rounded" or "condensed" for those of the system's. Nil: the system's.
    var typeface: String? = nil

    /// The id quick notes are kept under (`Node.quickNotesID`).
    static let quickNotesID = UUID(uuidString: "00000000-0000-0000-0000-0000514E4F54")!
    /// The most items a snapshot holds. More than any widget shows, but it keeps the Keychain item small.
    static let maxItems = 2000
    static let maxTitle = 160

    // MARK: Reading the tree
    func item(_ id: UUID?) -> WidgetItem? { id.flatMap { i in items.first { $0.id == i } } }
    func children(of id: UUID?) -> [WidgetItem] { items.filter { $0.parent == id } }
    /// The item's ancestors, nearest first (the quick notes' reserved id is not an item and is not listed).
    func ancestors(of id: UUID) -> [WidgetItem] {
        var out: [WidgetItem] = []
        var cur = item(id)?.parent
        var seen: Set<UUID> = []
        while let p = cur, !seen.contains(p), let n = item(p) { out.append(n); seen.insert(p); cur = n.parent }
        return out
    }
    /// Top level = 0.
    func depth(of id: UUID) -> Int { ancestors(of: id).count }
    /// The item is under `root` (or is it). A nil root is the whole outline.
    func isInSubtree(_ id: UUID, of root: UUID?) -> Bool {
        guard let root else { return true }
        return id == root || ancestors(of: id).contains { $0.id == root }
    }

    /// One line of a widget's list.
    struct Row: Hashable, Identifiable, Sendable {
        var item: WidgetItem
        /// Indent relative to the level shown (its children are 0).
        var indent: Int
        /// Level in the whole outline (top level 0), which picks the item's color.
        var level: Int
        var id: UUID { item.id }
    }

    /// The outline under `root` (nil: the whole outline) as the widget lists it: the children of `root`, each followed
    /// by its own children down to `depth` levels, skipping what is under a collapsed item. Done items are left out
    /// unless `showDone`, except where they still have open items under them.
    func outlineRows(root: UUID?, depth maxDepth: Int = 3, showDone: Bool) -> [Row] {
        var byParent: [UUID?: [WidgetItem]] = [:]
        for i in items { byParent[i.parent, default: []].append(i) }
        let base = root.map { self.depth(of: $0) + 1 } ?? 0
        var out: [Row] = []
        func keep(_ i: WidgetItem) -> Bool {
            if showDone || !i.isDone { return true }
            return (byParent[i.id] ?? []).contains(where: keep)
        }
        func walk(_ parent: UUID?, _ indent: Int) {
            for i in byParent[parent] ?? [] where keep(i) {
                out.append(Row(item: i, indent: indent, level: base + indent))
                if indent + 1 < maxDepth && !i.collapsed { walk(i.id, indent + 1) }
            }
        }
        walk(root, 0)
        return out
    }

    /// Open items with a date, soonest first (overdue ones lead).
    func upcomingRows() -> [Row] {
        items.filter { $0.due != nil && !$0.isDone && $0.parent != Self.quickNotesID && !isQuickNoteChild($0) }
            .sorted { ($0.due ?? .distantFuture) < ($1.due ?? .distantFuture) }
            .map { Row(item: $0, indent: 0, level: depth(of: $0.id)) }
    }
    /// Quick notes: items jotted down that have no place in the outline yet.
    func quickNoteRows(showDone: Bool) -> [Row] {
        children(of: Self.quickNotesID).filter { showDone || !$0.isDone }.map { Row(item: $0, indent: 0, level: 0) }
    }
    private func isQuickNoteChild(_ i: WidgetItem) -> Bool {
        var cur = i.parent
        var hops = 0
        while let p = cur, hops < 256 {
            if p == Self.quickNotesID { return true }
            cur = item(p)?.parent; hops += 1
        }
        return false
    }

    /// Checked off and not checked off. Returns false if there is no such to-do.
    @discardableResult
    mutating func setDone(_ id: UUID, _ done: Bool) -> Bool {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return false }
        guard items[i].isTodo else { return false }
        items[i].state = done ? "done" : "todo"
        return true
    }

    // MARK: Encoding (compressed: an outline of a thousand items is a few dozen KB)
    func encoded() -> Data? {
        let e = JSONEncoder()   // dates as Foundation stores them, so a decoded snapshot equals the one written
        guard let raw = try? e.encode(self) else { return nil }
        if let packed = try? (raw as NSData).compressed(using: .lzfse) { return packed as Data }
        return raw
    }
    static func decode(_ data: Data) -> WidgetSnapshot? {
        let d = JSONDecoder()
        if let unpacked = try? (data as NSData).decompressed(using: .lzfse),
           let s = try? d.decode(WidgetSnapshot.self, from: unpacked as Data) { return s }
        return try? d.decode(WidgetSnapshot.self, from: data)
    }
}

/// A change made on the widget, waiting for the app to apply it to the outline.
struct WidgetOp: Codable, Hashable, Sendable {
    enum Kind: String, Codable, Sendable { case setDone, setNotDone }
    var kind: Kind
    var itemID: UUID
    var at: Date = Date()
}

/// Where a widget is in the outline: the item it is zoomed into and how far down its list it is scrolled. Kept per
/// widget setup (its view and starting item), so two widgets set up differently move separately.
struct WidgetPlace: Codable, Hashable, Sendable {
    var zoom: UUID? = nil
    var page: Int = 0
}

/// The Keychain items shared by the app and the widget.
enum WidgetVault {
    private static let service = "org.schrodinger.widget"
    private static let snapshotKey = "snapshot", opsKey = "ops", placesKey = "places"

    /// "<team>.org.schrodinger.app", from Info.plist (`SchrodingerKeychainGroup`). Nil in an unsigned build, where the
    /// Keychain's default group is used.
    private static var group: String? {
        guard let g = Bundle.main.object(forInfoDictionaryKey: "SchrodingerKeychainGroup") as? String,
              !g.isEmpty, !g.contains("$("), !g.hasPrefix(".") else { return nil }
        return g
    }
    private static func query(_ key: String) -> [String: Any] {
        var q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: key, kSecUseDataProtectionKeychain as String: true]
        if let group { q[kSecAttrAccessGroup as String] = group }
        return q
    }
    static func read(_ key: String) -> Data? {
        var q = query(key)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess else { return nil }
        return out as? Data
    }
    static func write(_ data: Data?, for key: String) {
        guard let data else { SecItemDelete(query(key) as CFDictionary); return }
        let status = SecItemUpdate(query(key) as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var add = query(key)
            add[kSecValueData as String] = data
            // The widget draws while the phone is locked (Lock Screen, StandBy): readable after the first unlock.
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            SecItemAdd(add as CFDictionary, nil)
        }
    }

    // MARK: Snapshot
    static func snapshot() -> WidgetSnapshot? { read(snapshotKey).flatMap(WidgetSnapshot.decode) }
    static func saveSnapshot(_ s: WidgetSnapshot) { if let d = s.encoded() { write(d, for: snapshotKey) } }

    // MARK: Changes made on the widget
    static func pendingOps() -> [WidgetOp] {
        read(opsKey).flatMap { try? JSONDecoder().decode([WidgetOp].self, from: $0) } ?? []
    }
    static func savePendingOps(_ ops: [WidgetOp]) {
        write(ops.isEmpty ? nil : (try? JSONEncoder().encode(ops)), for: opsKey)
    }
    /// Records a change for the app and shows it on the widget at once (in the snapshot it reads).
    static func enqueue(_ op: WidgetOp) {
        var ops = pendingOps().filter { $0.itemID != op.itemID }   // the latest change to an item wins
        ops.append(op)
        savePendingOps(ops)
        if var s = snapshot() { s.setDone(op.itemID, op.kind == .setDone); saveSnapshot(s) }
    }

    // MARK: Where each widget is
    static func place(for setup: String) -> WidgetPlace {
        places()[setup] ?? WidgetPlace()
    }
    static func setPlace(_ p: WidgetPlace, for setup: String) {
        var all = places()
        all[setup] = p
        write(try? JSONEncoder().encode(all), for: placesKey)
    }
    private static func places() -> [String: WidgetPlace] {
        read(placesKey).flatMap { try? JSONDecoder().decode([String: WidgetPlace].self, from: $0) } ?? [:]
    }
}

/// Links from the widget into the app.
enum WidgetLink {
    static let scheme = "schrodinger"
    /// Opens the item in the outline.
    static func item(_ id: UUID) -> URL { URL(string: "\(scheme)://item/\(id.uuidString)")! }
    /// Opens the app with a new quick note to type into.
    static let newNote = URL(string: "\(scheme)://new")!
    /// Opens the app as it is.
    static let app = URL(string: "\(scheme)://open")!
    /// Opens the system's Calendar app at that day (the Console Clock widget's date). It goes through the app, which
    /// hands it on (`calendarApp`): a widget's link opens its own app.
    static func calendar(_ date: Date) -> URL { URL(string: "\(scheme)://calendar/\(Int(date.timeIntervalSinceReferenceDate))")! }
    /// The Calendar app's own link to a day: seconds since 2001-01-01.
    static func calendarApp(_ date: Date) -> URL { URL(string: "calshow:\(Int(date.timeIntervalSinceReferenceDate))")! }

    enum Target: Equatable { case item(UUID), newNote, app, calendar(Date) }
    static func target(of url: URL) -> Target? {
        guard url.scheme?.lowercased() == scheme else { return nil }
        switch url.host()?.lowercased() {
        case "item": return url.pathComponents.dropFirst().first.flatMap(UUID.init(uuidString:)).map { .item($0) } ?? .app
        case "new": return .newNote
        case "calendar":
            let seconds = url.pathComponents.dropFirst().first.flatMap(Double.init)
            return .calendar(seconds.map(Date.init(timeIntervalSinceReferenceDate:)) ?? Date())
        default: return .app
        }
    }
}
