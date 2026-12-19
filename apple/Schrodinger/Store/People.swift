import Foundation
import SwiftData
import SwiftUI

/// A person the user keeps track of, as in a contacts app: a name, a handle, how to reach them and notes, with an
/// optional photo for their avatar. A person is attached to an item by their person tag (`@handle`, see `Tags`):
/// attaching one adds the tag to the item's notes, so search, filters, saved views and the AI see it as they see any
/// person tag. The People sheet (header menu → People) lists everyone, each with the items they are on.
///
/// Stored as a `WorkspaceFile` (one per person, JSON in `content`) on a reserved shelf rather than as a model of its
/// own, so the iCloud schema needs no new record type; with iCloud sync on, people sync with everything else. Opening
/// another outline leaves them as they are. The photo is kept small (a JPEG of at most 256 pixels) inside the JSON.
struct Person: Codable, Equatable, Identifiable, Sendable {
    var id: UUID = UUID()
    /// The person tag without the `@`, lowercased ("keoni"). Unique among people.
    var handle: String = ""
    var name: String = ""
    var email: String = ""
    var phone: String = ""
    var organization: String = ""
    var notes: String = ""
    /// JPEG, at most 256 pixels on its longest side. Nil: the avatar shows initials.
    var photo: Data? = nil
    var createdAt: Date = Date()

    /// The `projectID` every person's file carries. No item has this id, so no agent or project sees these files.
    static let shelfID = UUID(uuidString: "5C4D1A6E-5A7E-4D00-8000-0000F0C0BE0B")!
    static let pathPrefix = "people/"
    var path: String { Self.pathPrefix + id.uuidString + ".json" }

    init(id: UUID = UUID(), handle: String, name: String = "", email: String = "", phone: String = "", organization: String = "", notes: String = "", photo: Data? = nil) {
        self.id = id; self.handle = handle; self.name = name; self.email = email; self.phone = phone
        self.organization = organization; self.notes = notes; self.photo = photo
    }

    private enum CodingKeys: String, CodingKey { case id, handle, name, email, phone, organization, notes, photo, createdAt }
    /// Missing keys take their defaults, so a person saved by another version of the app still loads.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        handle = try c.decodeIfPresent(String.self, forKey: .handle) ?? ""
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        email = try c.decodeIfPresent(String.self, forKey: .email) ?? ""
        phone = try c.decodeIfPresent(String.self, forKey: .phone) ?? ""
        organization = try c.decodeIfPresent(String.self, forKey: .organization) ?? ""
        notes = try c.decodeIfPresent(String.self, forKey: .notes) ?? ""
        photo = try c.decodeIfPresent(Data.self, forKey: .photo)
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
    }
    init?(json: String) {
        guard let p = try? JSONDecoder().decode(Person.self, from: Data(json.utf8)), !p.handle.isEmpty else { return nil }
        self = p
    }
    var json: String {
        let e = JSONEncoder(); e.outputFormatting = [.sortedKeys]
        return (try? e.encode(self)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    }

    /// What the person is called on screen: their name, or the handle when they have none.
    var displayName: String {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return n.isEmpty ? handle : n
    }
    /// The tag as typed: "@keoni".
    var tag: String { "@" + handle }
    /// Up to two letters for the avatar: first and last word's initials ("Keoni Kahale" → "KK"), or the handle's first.
    var initials: String { Person.initials(of: displayName) }
    static func initials(of name: String) -> String {
        let words = name.split(whereSeparator: { $0.isWhitespace || $0 == "-" || $0 == "_" }).filter { $0.first?.isLetter == true || $0.first?.isNumber == true }
        guard let first = words.first?.first else { return "?" }
        if words.count > 1, let last = words.last?.first { return (String(first) + String(last)).uppercased() }
        return String(first).uppercased()
    }

    /// A handle made from a name: its words joined with "-", lowercased, keeping only what a person tag can hold
    /// (letters, digits, `_`, `-`). The first word alone when that is free, else more words, else a number on the end.
    /// Never one of the holder words (`@ai`, `@me`…). Empty when the name has nothing a tag can hold.
    static func handle(for name: String, taken: Set<String>) -> String {
        let words = name.lowercased().split(whereSeparator: { $0.isWhitespace || $0 == "-" || $0 == "_" })
            .map { word in String(word.filter { ch in ch.isLetter || ch.isNumber }) }.filter { !$0.isEmpty }
        guard !words.isEmpty else { return "" }
        let free: (String) -> Bool = { !taken.contains($0) && !Tags.holders.contains($0) }
        for n in 1...words.count {
            let h = words.prefix(n).joined(separator: "-")
            if free(h) { return h }
        }
        let base = words.joined(separator: "-")
        var i = 2
        while !free(base + String(i)) { i += 1 }
        return base + String(i)
    }
    /// A handle typed by the user, cleaned: no `@`, lowercased, only tag characters. Empty if nothing is left.
    static func cleanHandle(_ text: String) -> String {
        var t = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        while t.hasPrefix("@") { t.removeFirst() }
        return String(t.filter { ch in ch.isLetter || ch.isNumber || ch == "_" || ch == "-" })
    }

    /// The color of the person's avatar, picked from the handle so it stays the same everywhere.
    static func hue(for handle: String) -> Double {
        var h: UInt64 = 1469598103934665603   // FNV-1a: stable across launches (Swift's hashValue is not)
        for b in handle.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        return Double(h % 360) / 360
    }
}

/// Everyone known: the people on file, and anyone tagged on an item who has no file yet (shown with their handle as
/// their name, so a tag typed in an item is a person straight away). Built from the workspace files and the items.
struct PeopleDirectory: Sendable {
    /// In name order.
    var people: [Person] = []
    /// Handles that are on file (the rest of `people` are only tagged).
    var stored: Set<String> = []

    init() {}
    init(files: [WorkspaceFile], nodes: [Node]) {
        var byHandle: [String: Person] = [:]
        for f in files where f.projectID == Person.shelfID && f.path.hasPrefix(Person.pathPrefix) {
            guard let p = Person(json: f.content) else { continue }
            // Two files with one handle (a sync could leave that): the older one wins, so it does not flip.
            if let had = byHandle[p.handle], had.createdAt <= p.createdAt { continue }
            byHandle[p.handle] = p
        }
        stored = Set(byHandle.keys)
        for n in nodes where !n.isDeleted {
            for h in n.people where byHandle[h] == nil {
                // A stable id from the handle, so a row for a tagged-only person keeps its identity across rebuilds.
                byHandle[h] = Person(id: PeopleDirectory.implicitID(h), handle: h)
            }
        }
        people = byHandle.values.sorted { ($0.displayName.lowercased(), $0.handle) < ($1.displayName.lowercased(), $1.handle) }
    }
    func person(_ handle: String) -> Person? { people.first { $0.handle == handle } }
    func isStored(_ handle: String) -> Bool { stored.contains(handle) }
    /// The people tagged on an item, in the order of the directory (who has no entry gets a bare one).
    func people(on node: Node) -> [Person] {
        let hs = node.people
        guard !hs.isEmpty else { return [] }
        return hs.sorted().map { h in person(h) ?? Person(id: PeopleDirectory.implicitID(h), handle: h) }
            .sorted { ($0.displayName.lowercased(), $0.handle) < ($1.displayName.lowercased(), $1.handle) }
    }
    static func implicitID(_ handle: String) -> UUID {
        var bytes = [UInt8](repeating: 0, count: 16)
        var h: UInt64 = 1469598103934665603
        for b in handle.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        var g: UInt64 = h ^ 0x9E3779B97F4A7C15
        for b in handle.utf8.reversed() { g = (g ^ UInt64(b)) &* 1099511628211 }
        for i in 0..<8 { bytes[i] = UInt8((h >> (8 * UInt64(i))) & 0xFF); bytes[8 + i] = UInt8((g >> (8 * UInt64(i))) & 0xFF) }
        bytes[6] = (bytes[6] & 0x0F) | 0x50; bytes[8] = (bytes[8] & 0x3F) | 0x80
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }
}

/// The people on file, decoded once and kept until one of their files changes (the outline asks for it on every
/// pass, and for every tile).
@MainActor
final class PeopleCache {
    private var signature: [String] = []
    private var cached = PeopleDirectory()
    func directory(files: [WorkspaceFile]) -> PeopleDirectory {
        let mine = files.filter { $0.projectID == Person.shelfID && $0.path.hasPrefix(Person.pathPrefix) }
        let sig = mine.map { $0.path + "|" + String($0.updatedAt.timeIntervalSince1970) + "|" + String($0.content.count) }
        if sig != signature { signature = sig; cached = PeopleDirectory(files: mine, nodes: []) }
        return cached
    }
}

private struct PeopleDirectoryKey: EnvironmentKey { static let defaultValue = PeopleDirectory() }
extension EnvironmentValues {
    /// Everyone known, for the avatars on the outline's rows. Set by the outline.
    var peopleDirectory: PeopleDirectory {
        get { self[PeopleDirectoryKey.self] }
        set { self[PeopleDirectoryKey.self] = newValue }
    }
}

/// Text edits for attaching and removing a person tag. Pure, so they are tested on their own.
enum PersonTagText {
    /// The text with `@handle` added at the end (on its own after a space or a new line). Unchanged if it is there.
    static func adding(_ handle: String, to text: String) -> String {
        if Tags.people(in: text).contains(handle) { return text }
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return "@" + handle }
        // Notes that end with a line of tags get one more on that line; otherwise the tag starts a new line.
        let lastLine = t.components(separatedBy: "\n").last ?? ""
        let onlyTags = lastLine.split(whereSeparator: { $0.isWhitespace }).allSatisfy { $0.hasPrefix("@") || $0.hasPrefix("#") }
        return t + (onlyTags ? " @" : "\n@") + handle
    }
    /// The text with every `@handle` (any letter case, as a whole tag) taken out, and the spaces it leaves tidied.
    static func removing(_ handle: String, from text: String) -> String {
        replacing(handle, with: nil, in: text)
    }
    /// The text with every `@old` changed to `@new` (or removed when `new` is nil). A line a tag is removed from is
    /// trimmed, and dropped if nothing is left on it; other lines (indented list lines in notes) are left as they are.
    static func replacing(_ old: String, with new: String?, in text: String) -> String {
        guard !old.isEmpty else { return text }
        let escaped = NSRegularExpression.escapedPattern(for: old)
        // Not after a letter or digit (an email address), and not followed by more tag characters. Removing takes
        // the spaces before the tag with it.
        let tag = "(?<![\\p{L}\\p{N}])@" + escaped + "(?![\\p{L}\\p{N}_-])"
        guard let re = try? NSRegularExpression(pattern: (new == nil ? "[ \\t]*" : "") + tag, options: [.caseInsensitive]) else { return text }
        let template = new.map { NSRegularExpression.escapedTemplate(for: "@" + $0) } ?? ""
        var out: [String] = []
        for line in text.components(separatedBy: "\n") {
            let changed = re.stringByReplacingMatches(in: line, range: NSRange(line.startIndex..., in: line), withTemplate: template)
            if changed == line || new != nil { out.append(changed); continue }
            let t = changed.trimmingCharacters(in: .whitespaces)
            if !t.isEmpty { out.append(t) }
        }
        return out.joined(separator: "\n")
    }
}

extension Store {
    // MARK: - People (contacts tagged on items)
    func peopleFiles() -> [WorkspaceFile] { files(for: Person.shelfID).filter { $0.path.hasPrefix(Person.pathPrefix) } }
    /// Everyone known: on file, and tagged on items.
    func peopleDirectory() -> PeopleDirectory { PeopleDirectory(files: peopleFiles(), nodes: allNodes()) }
    /// The people on file.
    func storedPeople() -> [Person] { peopleFiles().compactMap { Person(json: $0.content) } }

    /// Puts a new person on file. The handle is made from the name unless one is given; a handle already taken (on
    /// file or tagged on an item) gets a number. Returns nil when neither gives a handle. A person who was only tagged
    /// on items so far is put on file under that same handle (`handle` given and only tagged), keeping their items.
    @discardableResult
    func addPerson(name: String, handle: String? = nil, email: String = "", phone: String = "", organization: String = "", notes: String = "") -> Person? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let onFile = Set(storedPeople().map(\.handle))
        let tagged = Set(allNodes().flatMap(\.people))
        var h: String
        if let handle, !Person.cleanHandle(handle).isEmpty {
            h = Person.cleanHandle(handle)
            if Tags.holders.contains(h) { h = Person.handle(for: h, taken: onFile.union(tagged)) }
            else if onFile.contains(h) { h = Person.handle(for: h, taken: onFile.union(tagged)) }
            // Tagged on items but not on file: this is that person.
        } else {
            h = Person.handle(for: name, taken: onFile.union(tagged))
        }
        guard !h.isEmpty else { return nil }
        let p = Person(handle: h, name: name, email: email, phone: phone, organization: organization, notes: notes)
        writeFile(Person.shelfID, p.path, p.json)
        return p
    }

    /// Saves a person's details. A changed handle is changed in every item that tags them too (refused, false, when
    /// the new handle is empty, a holder word, or someone else's).
    @discardableResult
    func updatePerson(_ person: Person) -> Bool {
        var p = person
        p.handle = Person.cleanHandle(p.handle)
        guard !p.handle.isEmpty, !Tags.holders.contains(p.handle) else { return false }
        let all = storedPeople()
        if all.contains(where: { $0.id != p.id && $0.handle == p.handle }) { return false }
        if let old = all.first(where: { $0.id == p.id })?.handle, old != p.handle {
            // Someone only tagged under the new handle would merge with this person: fine, they are now one.
            renameTag(from: old, to: p.handle)
        }
        writeFile(Person.shelfID, p.path, p.json)
        return true
    }

    /// Takes a person off file. With `untag`, their tag is also removed from every item; otherwise the items keep it
    /// (and the person is still listed, as tagged only).
    func deletePerson(_ id: UUID, untag: Bool = false) {
        let files = peopleFiles().filter { Person(json: $0.content)?.id == id }
        let handle = files.first.flatMap { Person(json: $0.content)?.handle }
        for f in files { ctx.delete(f) }
        if untag, let handle { for n in items(tagging: handle) { detach(handle, from: n) } }
    }

    /// The items a person is tagged on, in outline order (quick notes included).
    func items(tagging handle: String) -> [Node] {
        allNodes().filter { $0.people.contains(handle) }
    }

    /// Tags the person on the item (their `@handle` goes at the end of its notes; a top-level item's goal). Recorded in
    /// the item's activity. Nothing happens if they are tagged on it already.
    func attach(_ handle: String, to n: Node) {
        guard !handle.isEmpty, !n.people.contains(handle) else { return }
        update(n, detail: "Added @\(handle)") { m in
            if m.isProject { m.goal = PersonTagText.adding(handle, to: m.goal) } else { m.notes = PersonTagText.adding(handle, to: m.notes) }
        }
    }
    /// Takes the person's tag off the item: out of its title and its notes (or goal). Recorded in its activity.
    func detach(_ handle: String, from n: Node) {
        guard n.people.contains(handle) else { return }
        update(n, detail: "Removed @\(handle)") { m in
            m.title = PersonTagText.removing(handle, from: m.title)
            m.notes = PersonTagText.removing(handle, from: m.notes)
            m.goal = PersonTagText.removing(handle, from: m.goal)
        }
    }
    /// Changes `@old` to `@new` in every item.
    func renameTag(from old: String, to new: String) {
        guard old != new else { return }
        for n in items(tagging: old) {
            update(n, detail: "@\(old) → @\(new)") { m in
                m.title = PersonTagText.replacing(old, with: new, in: m.title)
                m.notes = PersonTagText.replacing(old, with: new, in: m.notes)
                m.goal = PersonTagText.replacing(old, with: new, in: m.goal)
            }
        }
    }
}
