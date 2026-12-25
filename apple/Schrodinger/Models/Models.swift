import Foundation
import SwiftData

// All data is stored on device (SwiftData). CloudKit sync between the user's own devices is optional (Settings).
// CloudKit constraints honored: every stored property has a default, no unique constraints, no relationships
// (the tree uses parentID; dependencies use an array of UUIDs).

enum Assignee: String, Codable, CaseIterable, Identifiable {
    case human, ai, shared, unassigned
    var id: String { rawValue }
    var label: String { switch self { case .human: "me"; case .ai: "ai"; case .shared: "both"; case .unassigned: "unassigned" } }
}

enum TaskState: String, Codable, CaseIterable, Identifiable {
    /// No status set (the default for new items): an ordinary item, not a to-do. Work is picked up from it as from `todo`.
    case unset = "none"
    case todo, in_progress, blocked, review, done
    var id: String { rawValue }
    var label: String { rawValue.replacingOccurrences(of: "_", with: " ") }
    /// Not started: no status, or explicitly to-do.
    var notStarted: Bool { self == .unset || self == .todo }
}

enum ProjectStatus: String, Codable, CaseIterable, Identifiable {
    case active, paused, archived
    var id: String { rawValue }
}

enum AIStatus: String, Codable { case pending, done }

/// Tags typed into an item's text, lowercased. A hashtag is `#` followed by letters, digits, `_` or `-`. A person
/// tag is `@` followed by the same (`@keoni`): it marks the item as pertaining to that person and is otherwise an
/// ordinary tag, searchable and filterable. In a set of tags a hashtag is kept by its name ("call") and a person
/// with the `@` ("@keoni"); `label` gives either as it is typed.
enum Tags {
    /// `@` words that set who holds an item (see the item's title field); they are not people.
    static let holders: Set<String> = ["ai", "me", "human", "both", "shared", "none"]
    /// People tagged in a text, without the `@`. An `@` right after a letter or digit (an email address) is not a tag.
    static func people(in text: String) -> [String] {
        var out: [String] = []
        var cur: String? = nil
        var prev: Character? = nil
        for ch in text {
            if ch == "@" {
                if let c = cur, !c.isEmpty { out.append(c) }
                cur = (prev.map { $0.isLetter || $0.isNumber } ?? false) ? nil : ""
            } else if let c = cur {
                if ch.isLetter || ch.isNumber || ch == "_" || ch == "-" { cur = c + String(ch) }
                else { if !c.isEmpty { out.append(c) }; cur = nil }
            }
            prev = ch
        }
        if let c = cur, !c.isEmpty { out.append(c) }
        return out.map { $0.lowercased() }.filter { !holders.contains($0) }
    }
    /// Every tag in the texts: hashtags by name, people with their `@`.
    static func all(in texts: String...) -> Set<String> {
        var out: Set<String> = []
        for t in texts { out.formUnion(hashtags(in: t)); out.formUnion(people(in: t).map { "@" + $0 }) }
        return out
    }
    /// A tag as it is typed: "#call", "@keoni".
    static func label(_ tag: String) -> String { tag.hasPrefix("@") ? tag : "#" + tag }
    /// A search term that names a tag ("#call", "@keoni"): the tag as kept in a set of tags. nil for a plain word.
    static func tag(term: String) -> String? {
        if term.hasPrefix("#") { return String(term.dropFirst()) }
        if term.hasPrefix("@") { return term }
        return nil
    }
    static func hashtags(in text: String) -> [String] {
        var out: [String] = []
        var cur: String? = nil
        for ch in text {
            if ch == "#" {
                if let c = cur, !c.isEmpty { out.append(c) }
                cur = ""
            } else if let c = cur {
                if ch.isLetter || ch.isNumber || ch == "_" || ch == "-" { cur = c + String(ch) }
                else { if !c.isEmpty { out.append(c) }; cur = nil }
            }
        }
        if let c = cur, !c.isEmpty { out.append(c) }
        return out.map { $0.lowercased() }
    }
    /// Tags that set an item's status when typed in its title (and are then removed from the text). None marks an item
    /// done: only its check box does. `#todo` makes it a to-do.
    static let status: [String: TaskState] = ["doing": .in_progress, "blocked": .blocked, "todo": .todo]
}

enum Actor: String, Codable { case human, ai, harness }

@Model
final class Node {
    var id: UUID = UUID()
    var parentID: UUID? = nil
    var title: String = ""
    var goal: String = ""              // projects
    var successCriteria: String = ""   // projects
    var constraints: String = ""       // projects
    var projectStatusRaw: String = ProjectStatus.active.rawValue
    var assigneeRaw: String = Assignee.human.rawValue
    var stateRaw: String = TaskState.unset.rawValue
    /// Legacy: the preset mode an item used to have (call, email…). Modes are now ordinary tags; at launch any value
    /// here is moved into the item's notes as a #tag and cleared (`Store.migrateModesToTags`). Kept so stored data
    /// and the iCloud schema still match.
    var modeRaw: String = ""
    var aiStatusRaw: String = AIStatus.pending.rawValue
    var due: Date? = nil
    var acceptanceNote: String = ""
    var notes: String = ""             // inline context shown under the title
    var artifact: String? = nil
    var deps: [UUID] = []
    var position: Int = 0
    var collapsed: Bool = false
    var calendarIDs: [String] = []     // projects: EventKit calendars that generate prep proposals
    /// The calendar event made for this item when it has a date and a calendar is chosen in Settings (else empty).
    var calendarEventID: String = ""
    var createdAt: Date = Date()
    var updatedAt: Date = Date()
    var lastActivityAt: Date = Date()

    init(title: String = "", parentID: UUID? = nil, assignee: Assignee? = nil, due: Date? = nil, position: Int = 0) {
        self.title = title
        self.parentID = parentID
        self.assigneeRaw = (assignee ?? (parentID == nil ? .unassigned : .human)).rawValue
        self.due = due
        self.position = position
    }

    var isProject: Bool { parentID == nil }
    var projectStatus: ProjectStatus { get { ProjectStatus(rawValue: projectStatusRaw) ?? .active } set { projectStatusRaw = newValue.rawValue } }
    var assignee: Assignee { get { Assignee(rawValue: assigneeRaw) ?? .unassigned } set { assigneeRaw = newValue.rawValue } }
    /// Its status. Setting one that says nothing of whether the item is a to-do (in progress, blocked, review) leaves it
    /// one, or not one, as it was (see Store/Todo.swift).
    var state: TaskState { get { TaskState(stored: stateRaw) ?? .unset } set { stateRaw = newValue.stored(todo: isTodo) } }
    var aiStatus: AIStatus { get { AIStatus(rawValue: aiStatusRaw) ?? .pending } set { aiStatusRaw = newValue.rawValue } }
    /// Shared task whose AI part is done and which the human still has to finish.
    /// Every tag on the item: hashtags and @people in its title and notes (and, for a project, its goal).
    var tags: Set<String> { Tags.all(in: title, notes, goal) }
    /// The people tagged on the item, without the `@`.
    var people: Set<String> { Set(tags.filter { $0.hasPrefix("@") }.map { String($0.dropFirst()) }) }
    var isYourTurn: Bool { assignee == .shared && aiStatus == .done && state != .done }
}

extension Node {
    /// Quick notes are items jotted down before they have a place in the outline. They are ordinary items kept under
    /// this reserved id (no item has it), so they are not top-level items and not under any: the outline lists them
    /// below itself, and moving one under a real item (or to the top level) puts it in position. Stored this way so
    /// the iCloud schema needs no new record type or field.
    static let quickNotesID = UUID(uuidString: "00000000-0000-0000-0000-0000514E4F54")!
    /// A quick note that has not been placed in the outline yet.
    var isQuickNote: Bool { parentID == Node.quickNotesID }
}

/// `retitle`, `note` and `feedback` are made on request for one item (see ItemAdvisor) and shown in its field.
/// `delete`: the AI flagged the item for deletion; the owner deletes it or keeps it (see FlagBrief, FlagBox). It is
/// not listed with the others (the item's field, the Inbox): it has its own box at the bottom of the outline.
enum ProposalType: String, Codable { case new_task, decompose, reassign, stale, blocked_chain, no_path, retitle, note, feedback, delete }
enum ProposalStatus: String, Codable { case open, accepted, dismissed }

@Model
final class Proposal {
    var id: UUID = UUID()
    var projectID: UUID = UUID()
    var nodeID: UUID? = nil
    var typeRaw: String = ProposalType.stale.rawValue
    var summary: String = ""
    var payloadJSON: String = "{}"
    var statusRaw: String = ProposalStatus.open.rawValue
    var createdAt: Date = Date()

    init(projectID: UUID, nodeID: UUID?, type: ProposalType, summary: String, payload: [String: Any]) {
        self.projectID = projectID
        self.nodeID = nodeID
        self.typeRaw = type.rawValue
        self.summary = summary
        self.payloadJSON = (try? String(data: JSONSerialization.data(withJSONObject: payload), encoding: .utf8)) ?? "{}"
    }
    var type: ProposalType { ProposalType(rawValue: typeRaw) ?? .stale }
    var status: ProposalStatus { get { ProposalStatus(rawValue: statusRaw) ?? .open } set { statusRaw = newValue.rawValue } }
    var payload: [String: Any] { (try? JSONSerialization.jsonObject(with: Data(payloadJSON.utf8))) as? [String: Any] ?? [:] }
    var isInformational: Bool { [.stale, .blocked_chain, .no_path, .feedback].contains(type) }
}

/// A photo, a file of any kind, or a link attached to an item. Photos and files are kept outside the database file
/// (external storage); with iCloud sync on they sync with the rest of the item's data. A file's name is in
/// `urlString` and its bytes in `data`.
/// Kind `item` is a link between two items: `nodeID` is one, `urlString` holds the other's id. One record per pair;
/// it shows on both items (see `Store.itemLinks`). Stored here so the iCloud schema needs no new record type or field.
@Model
final class Attachment {
    enum Kind: String { case photo, link, item, file }
    var id: UUID = UUID()
    var nodeID: UUID = UUID()
    var kindRaw: String = Kind.link.rawValue
    /// Links: the address. Files: the file's name. Photos: empty.
    var urlString: String = ""
    @Attribute(.externalStorage) var data: Data? = nil
    var createdAt: Date = Date()
    init(nodeID: UUID, kind: Kind, urlString: String = "", data: Data? = nil) {
        self.nodeID = nodeID; self.kindRaw = kind.rawValue; self.urlString = urlString; self.data = data
    }
    var kind: Kind { Kind(rawValue: kindRaw) ?? .link }
    var url: URL? { URL(string: urlString) }
    /// For a link between two items: the item on the other end from `nodeID`. Nil for photos and web links.
    var linkedID: UUID? { kind == .item ? UUID(uuidString: urlString) : nil }
    /// For a link between two items: the end that is not `id` (nil if `id` is on neither end).
    func otherEnd(from id: UUID) -> UUID? {
        guard let b = linkedID else { return nil }
        return id == nodeID ? b : id == b ? nodeID : nil
    }
    /// What a link chip shows: the site's name without "www.".
    var displayTitle: String {
        guard let host = url?.host() else { return urlString }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
    /// Turns what someone typed or pasted into a web address: trims it, adds https:// when no scheme was given, and
    /// rejects text that has no host (so "not a link" is refused, "example.com/page" is accepted).
    static func normalizedURL(_ text: String) -> URL? {
        var t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !t.contains(" ") else { return nil }
        if !t.contains("://") { t = "https://" + t }
        guard let u = URL(string: t), let scheme = u.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = u.host(), host.contains(".") else { return nil }
        return u
    }
}

@Model
final class ActivityEntry {
    var id: UUID = UUID()
    var nodeID: UUID = UUID()
    var actorRaw: String = Actor.human.rawValue
    var action: String = ""
    var detail: String = ""
    var undoJSON: String? = nil
    var createdAt: Date = Date()
    init(nodeID: UUID, actor: Actor, action: String, detail: String, undo: [String: Any]? = nil) {
        self.nodeID = nodeID; self.actorRaw = actor.rawValue; self.action = action; self.detail = detail
        if let undo, let d = try? JSONSerialization.data(withJSONObject: undo) { undoJSON = String(data: d, encoding: .utf8) }
    }
    var actor: Actor { Actor(rawValue: actorRaw) ?? .human }
    var undo: [String: Any]? { undoJSON.flatMap { (try? JSONSerialization.jsonObject(with: Data($0.utf8))) as? [String: Any] } }
}

@Model
final class Digest {
    var id: UUID = UUID()
    var projectID: UUID = UUID()
    var day: String = ""
    var body: String = ""
    var createdAt: Date = Date()
    init(projectID: UUID, day: String, body: String) { self.projectID = projectID; self.day = day; self.body = body }
}

@Model
final class WorkspaceFile {
    var id: UUID = UUID()
    var projectID: UUID = UUID()
    var path: String = ""
    var content: String = ""
    var updatedAt: Date = Date()
    init(projectID: UUID, path: String, content: String) { self.projectID = projectID; self.path = path; self.content = content }
}

@Model
final class HarnessRun {
    var id: UUID = UUID()
    var projectID: UUID? = nil
    var startedAt: Date = Date()
    var finishedAt: Date? = nil
    var status: String = "running"
    var log: String = ""
    init(projectID: UUID?) { self.projectID = projectID }
}

extension Date {
    /// Local calendar day as YYYY-MM-DD.
    var dayString: String { let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; return f.string(from: self) }
}
