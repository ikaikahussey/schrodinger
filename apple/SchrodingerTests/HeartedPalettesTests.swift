import XCTest
import SwiftData
@testable import Schrodinger

/// Hearted palettes in the data store, which iCloud syncs.
@MainActor
final class HeartedPalettesTests: XCTestCase {
    private let a = WebPalettes.suite(["112233", "CC3344", "33AA66", "EECC44", "4488EE"])
    private let b = WebPalettes.suite(["221133", "44CC33", "6633AA", "44EECC", "EE4488"])
    private let c = WebPalettes.suite(["332211", "3344CC", "AA6633", "CC44EE", "88EE44"])

    private func makeContainer() throws -> ModelContainer {
        let schema = Schema([Node.self, Proposal.self, ActivityEntry.self, Digest.self, WorkspaceFile.self, HarnessRun.self, Attachment.self])
        return try ModelContainer(for: schema, configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
    }
    /// A heart as a sync brings it in from another device: straight into the store.
    private func arrive(_ s: ColorSuite, at time: Double, in container: ModelContainer) throws {
        let ctx = ModelContext(container)
        let f = WorkspaceFile(projectID: HeartedPalettes.shelfID, path: HeartedPalettes.path(s.id), content: String(decoding: try JSONEncoder().encode(s), as: UTF8.self))
        f.updatedAt = Date(timeIntervalSince1970: time)
        ctx.insert(f)
        try ctx.save()
    }

    func testAddKeepsOrderAndRemoveLetsGo() throws {
        let h = HeartedPalettes(container: try makeContainer())
        try h.add([a, b], now: Date(timeIntervalSince1970: 100))
        try h.add([c], now: Date(timeIntervalSince1970: 200))
        try h.add([a], now: Date(timeIntervalSince1970: 300))   // there already
        XCTAssertEqual(try h.all(), [c, a, b])
        try h.remove(a.id)
        XCTAssertEqual(try h.all(), [c, b])
    }

    /// Hearts from two devices add up; one hearted on both is listed once, and goes from both when taken back.
    func testTwoDevicesAddUp() throws {
        let box = try makeContainer(), h = HeartedPalettes(container: box)
        try h.add([a], now: Date(timeIntervalSince1970: 100))
        try arrive(b, at: 200, in: box)
        try arrive(a, at: 300, in: box)
        XCTAssertEqual(try h.all(), [a, b])
        try h.remove(a.id)
        XCTAssertEqual(try h.all(), [b])
    }

    /// Not a step of the outline's undo, and not lost when another outline is opened.
    func testApartFromTheOutline() throws {
        let box = try makeContainer(), h = HeartedPalettes(container: box)
        box.mainContext.undoManager = UndoManager()
        try h.add([a])
        XCTAssertFalse(box.mainContext.undoManager!.canUndo)
        let s = Store(box.mainContext)
        s.create(title: "One"); s.save()
        OutlineFile.snapshot(s).load(into: s)
        XCTAssertEqual(try h.all(), [a])
    }

    /// The app's list: hearts from before syncing go into the store once; afterwards the store decides.
    func testAppearanceFollowsTheStore() throws {
        let look = Appearance.shared, d = UserDefaults.standard
        let hearts = look.hearts, flag = d.object(forKey: "heartedPalettesStored")
        let box = try makeContainer(), h = HeartedPalettes(container: box)
        defer {
            // Back to the app's own store and what it had.
            d.set(flag, forKey: "heartedPalettesStored")
            look.linkHearts(AppData.container)
            XCTAssertEqual(look.hearts.map(\.id), hearts.map(\.id))
        }
        d.set(false, forKey: "heartedPalettesStored")
        try arrive(b, at: 100, in: box)
        look.linkHearts(box)
        XCTAssertEqual(Set(look.hearts.map(\.id)), Set(hearts.map(\.id) + [b.id]), "both devices' hearts")
        XCTAssertTrue(d.bool(forKey: "heartedPalettesStored"))
        look.toggleHeart(a)
        XCTAssertEqual(try h.all().first, a)
        XCTAssertEqual(look.hearts.first, a)
        // Another device takes one back and gives one.
        try h.remove(a.id)
        try arrive(c, at: 200, in: box)
        look.refreshHearts()
        XCTAssertFalse(look.isHearted(a))
        XCTAssertTrue(look.isHearted(c))
        look.linkHearts(box)
        XCTAssertFalse(look.isHearted(a), "a heart taken back does not return at the next launch")
    }
}
