import Foundation
import SwiftData

/// The hearted palettes in the data store, which is how they reach the user's other devices.
///
/// Stored as a `WorkspaceFile` (one per palette, JSON in `content`) on a reserved shelf, like saved views and people,
/// so the iCloud schema stays as it is; with iCloud sync on, hearts sync with everything else, and hearts from two
/// devices add up. Taking a heart back deletes its file, on every device. Opening another outline leaves them.
///
/// Each call works in a context of its own: a heart is a setting, so it stays out of the outline's undo, and a fresh
/// context reads what a sync has just brought in.
@MainActor
struct HeartedPalettes {
    let container: ModelContainer

    /// The `projectID` every heart's file carries. No item has this id, so no agent or project sees these files.
    nonisolated static let shelfID = UUID(uuidString: "5C4D1A6E-5A7E-4D00-8000-0000F0C04EA7")!
    nonisolated static let pathPrefix = "hearts/"
    nonisolated static func path(_ id: String) -> String { pathPrefix + id }

    /// The hearted palettes, the latest first.
    func all() throws -> [ColorSuite] { Self.palettes(in: try files(ModelContext(container))) }

    static func palettes(in files: [WorkspaceFile]) -> [ColorSuite] {
        var seen: Set<String> = []
        // Two devices can each have a file for one palette. The extra one is passed over, not deleted: were each
        // device to delete the other's, the heart would be lost.
        return files.sorted { ($0.updatedAt, $0.path) > ($1.updatedAt, $1.path) }
            .compactMap { try? JSONDecoder().decode(ColorSuite.self, from: Data($0.content.utf8)) }
            .filter { !$0.hexes.isEmpty && seen.insert($0.id).inserted }
    }

    /// Adds the palettes (the latest first) that are not in the store yet.
    func add(_ suites: [ColorSuite], now: Date = Date()) throws {
        let ctx = ModelContext(container)
        let had = Set(try files(ctx).map(\.path))
        for (i, s) in suites.enumerated() where !had.contains(Self.path(s.id)) {
            let f = WorkspaceFile(projectID: Self.shelfID, path: Self.path(s.id), content: String(decoding: try JSONEncoder().encode(s), as: UTF8.self))
            f.updatedAt = now.addingTimeInterval(-Double(i))   // keeps their order
            ctx.insert(f)
        }
        try ctx.save()
    }
    /// Takes a heart back: every file for the palette goes.
    func remove(_ id: String) throws {
        let ctx = ModelContext(container), path = Self.path(id)
        for f in try files(ctx) where f.path == path { ctx.delete(f) }
        try ctx.save()
    }

    private func files(_ ctx: ModelContext) throws -> [WorkspaceFile] {
        let shelf = Self.shelfID
        return try ctx.fetch(FetchDescriptor<WorkspaceFile>(predicate: #Predicate { $0.projectID == shelf }))
    }
}
