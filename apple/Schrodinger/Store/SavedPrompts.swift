import Foundation
import SwiftData

/// A prompt kept to apply again to any item: its text, and whether its result is spun off into items.
///
/// Stored as a `WorkspaceFile` (one per prompt, JSON in `content`) on a reserved shelf, like saved views, so the
/// iCloud schema needs no new record type; with iCloud sync on, saved prompts sync with everything else.
struct SavedPrompt: Codable, Equatable, Identifiable, Sendable {
    var id: UUID = UUID()
    var text: String = ""
    var spinOff: Bool = false
    var position: Int = 0

    /// The `projectID` every saved prompt's file carries. No item has this id, so no agent or project sees these files.
    static let shelfID = UUID(uuidString: "5C4D1A6E-5A7E-4D00-8000-0000F0C09E07")!
    static let pathPrefix = "prompts/"
    var path: String { Self.pathPrefix + id.uuidString + ".json" }

    init(id: UUID = UUID(), text: String, spinOff: Bool = false, position: Int = 0) {
        self.id = id; self.text = text; self.spinOff = spinOff; self.position = position
    }

    private enum CodingKeys: String, CodingKey { case id, text, spinOff, position }
    /// Missing keys take their defaults, so a prompt saved by another version of the app still loads.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        spinOff = try c.decodeIfPresent(Bool.self, forKey: .spinOff) ?? false
        position = try c.decodeIfPresent(Int.self, forKey: .position) ?? 0
    }

    init?(json: String) {
        guard let v = try? JSONDecoder().decode(SavedPrompt.self, from: Data(json.utf8)), !v.text.isEmpty else { return nil }
        self = v
    }
    var json: String {
        let e = JSONEncoder(); e.outputFormatting = [.sortedKeys]
        return (try? e.encode(self)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    }

    /// What makes two prompts the same one: their words, whatever the letter case and spacing.
    static func key(_ text: String) -> String {
        text.lowercased().split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }
    /// The saved prompts among `files`, in their saved order.
    static func all(in files: [WorkspaceFile]) -> [SavedPrompt] {
        files.filter { $0.projectID == shelfID && $0.path.hasPrefix(pathPrefix) }
            .compactMap { SavedPrompt(json: $0.content) }
            .sorted { ($0.position, $0.id.uuidString) < ($1.position, $1.id.uuidString) }
    }
}

extension Store {
    // MARK: - Saved prompts
    func savedPrompts() -> [SavedPrompt] { SavedPrompt.all(in: files(for: SavedPrompt.shelfID)) }

    /// Keeps a prompt to apply again. A prompt with the same words is replaced (it keeps its place and takes the new
    /// spin-off choice); otherwise the new one goes last. Returns nil when the text is blank.
    @discardableResult
    func savePrompt(text: String, spinOff: Bool) -> SavedPrompt? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let existing = savedPrompts()
        var p = SavedPrompt(text: text, spinOff: spinOff, position: (existing.map(\.position).max() ?? -1) + 1)
        if let old = existing.first(where: { SavedPrompt.key($0.text) == SavedPrompt.key(text) }) { p.id = old.id; p.position = old.position }
        writeFile(SavedPrompt.shelfID, p.path, p.json)
        return p
    }

    func deletePrompt(_ id: UUID) {
        // Every file holding this prompt (a sync could in principle leave more than one).
        for f in files(for: SavedPrompt.shelfID) where SavedPrompt(json: f.content)?.id == id { ctx.delete(f) }
    }
}
