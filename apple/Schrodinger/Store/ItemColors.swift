import Foundation
import SwiftData

/// The colors picked for items by hand (the palette button in the Control Strip). An item with none takes its color
/// from its place in the outline (`Appearance.itemColor`). A picked color is a place in the scheme's palette, not a
/// fixed color, so it changes with the scheme as every other item's does.
///
/// Stored as a `WorkspaceFile` (one per item, the palette place as text in `content`) on a reserved shelf rather than
/// as a field of `Node`, so the iCloud schema stays as it is; with iCloud sync on, picked colors sync with the rest.
struct ItemColors: Equatable, Sendable {
    /// The palette place picked for each item that has one.
    private(set) var picked: [UUID: Int] = [:]

    /// The `projectID` every picked color's file carries. No item has this id, so no agent or project sees these files.
    static let shelfID = UUID(uuidString: "5C4D1A6E-5A7E-4D00-8000-0000F0C0C010")!
    static let pathPrefix = "colors/"
    static func path(_ id: UUID) -> String { pathPrefix + id.uuidString }

    init() {}
    init(files: [WorkspaceFile]) {
        var newest: [UUID: Date] = [:]
        for f in files where f.projectID == Self.shelfID && f.path.hasPrefix(Self.pathPrefix) {
            guard let id = UUID(uuidString: String(f.path.dropFirst(Self.pathPrefix.count))),
                  let place = Int(f.content), place >= 0 else { continue }
            // Two files for one item (a sync could leave that): the latest pick wins.
            if let had = newest[id], had >= f.updatedAt { continue }
            newest[id] = f.updatedAt
            picked[id] = place
        }
    }
    subscript(_ id: UUID) -> Int? { picked[id] }
}

/// The picked colors as the outline draws them: read again at the start of each pass, then looked up for every item.
/// A plain reference (not observed): the outline's query of the files is what makes it draw again.
@MainActor
final class ItemColorCache {
    private(set) var colors = ItemColors()
    func refresh(_ files: [WorkspaceFile]) { colors = ItemColors(files: files) }
    subscript(_ id: UUID) -> Int? { colors[id] }
}

extension Store {
    // MARK: - Picked colors
    func itemColors() -> ItemColors { ItemColors(files: files(for: ItemColors.shelfID)) }

    /// Gives an item a color from the palette, by its place there; nil goes back to the color of its place in the
    /// outline.
    func setColor(_ place: Int?, for id: UUID) {
        let path = ItemColors.path(id)
        let old = files(for: ItemColors.shelfID).filter { $0.path == path }
        guard let place else { old.forEach { ctx.delete($0) }; return }
        old.dropFirst().forEach { ctx.delete($0) }
        if let f = old.first { f.content = String(place); f.updatedAt = Date() }
        else { ctx.insert(WorkspaceFile(projectID: ItemColors.shelfID, path: path, content: String(place))) }
    }
}
