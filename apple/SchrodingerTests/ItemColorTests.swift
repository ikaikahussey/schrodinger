import XCTest
import SwiftUI
import SwiftData
@testable import Schrodinger

/// Colors picked for items in the Control Strip.
@MainActor
final class ItemColorTests: XCTestCase {
    private func makeContainer() throws -> ModelContainer {
        let schema = Schema([Node.self, Proposal.self, ActivityEntry.self, Digest.self, WorkspaceFile.self, HarnessRun.self, Attachment.self])
        return try ModelContainer(for: schema, configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
    }
    private func assertSame(_ a: Color, _ b: Color, _ note: String = "", line: UInt = #line) {
        let x = a.resolve(in: EnvironmentValues()), y = b.resolve(in: EnvironmentValues())
        XCTAssertEqual(x.red, y.red, accuracy: 0.001, note, line: line)
        XCTAssertEqual(x.green, y.green, accuracy: 0.001, note, line: line)
        XCTAssertEqual(x.blue, y.blue, accuracy: 0.001, note, line: line)
    }

    /// Every color has a swatch, in at most two rows for up to ten colors, never more than five across.
    func testSwatchRowsHoldEveryColor() {
        for n in 1...14 {
            let places = Array(0..<n), rows = ItemColorPicker.rows(places)
            XCTAssertEqual(rows.flatMap { $0 }, places, "\(n)")
            XCTAssertLessThanOrEqual(rows.map(\.count).max() ?? 0, 5, "\(n)")
            if n <= 10 { XCTAssertEqual(rows.count, n <= 5 ? 1 : 2, "\(n)") }
        }
        XCTAssertEqual(ItemColorPicker.rows(Array(0..<6)).map(\.count), [3, 3])
        XCTAssertTrue(ItemColorPicker.rows([]).isEmpty)
    }

    func testPickChangeAndReset() throws {
        let c = try makeContainer(); let s = Store(c.mainContext)
        let a = s.create(title: "A"), b = s.create(title: "B")
        XCTAssertNil(s.itemColors()[a.id])
        s.setColor(3, for: a.id); s.save()
        XCTAssertEqual(s.itemColors().picked, [a.id: 3])
        s.setColor(0, for: a.id); s.setColor(5, for: b.id); s.save()
        XCTAssertEqual(s.itemColors().picked, [a.id: 0, b.id: 5])
        XCTAssertEqual(s.files(for: ItemColors.shelfID).count, 2, "one file per item")
        s.setColor(nil, for: a.id); s.save()
        XCTAssertEqual(s.itemColors().picked, [b.id: 5])
    }

    /// A sync can leave two files for one item: the latest pick counts, and the next pick leaves one file.
    func testLatestPickWins() throws {
        let c = try makeContainer(); let s = Store(c.mainContext)
        let id = UUID()
        for (place, at) in [(1, 100.0), (4, 300.0), (2, 200.0)] {
            let f = WorkspaceFile(projectID: ItemColors.shelfID, path: ItemColors.path(id), content: String(place))
            f.updatedAt = Date(timeIntervalSince1970: at)
            c.mainContext.insert(f)
        }
        s.save()
        XCTAssertEqual(s.itemColors()[id], 4)
        s.setColor(0, for: id); s.save()
        XCTAssertEqual(s.itemColors()[id], 0)
        XCTAssertEqual(s.files(for: ItemColors.shelfID).count, 1)
    }

    func testDeleteAndReinstateKeepTheColor() throws {
        let c = try makeContainer(); let s = Store(c.mainContext)
        let top = s.create(title: "Top"), kid = s.create(title: "Kid", parentID: top.id)
        let topID = top.id, kidID = kid.id
        s.setColor(2, for: topID); s.setColor(4, for: kidID); s.save()
        s.delete(top); s.save()
        XCTAssertTrue(s.itemColors().picked.isEmpty)
        s.reinstate(topID); s.save()
        XCTAssertEqual(s.itemColors().picked, [topID: 2, kidID: 4])
    }

    func testOutlineFileAndWidgetCarryTheColor() throws {
        let c = try makeContainer(); let s = Store(c.mainContext)
        let a = s.create(title: "A"), b = s.create(title: "B")
        s.setColor(3, for: a.id); s.save()
        let snap = WidgetPublisher.snapshot(of: s)
        XCTAssertEqual(snap.item(a.id)?.color, 3)
        XCTAssertNil(snap.item(b.id)?.color)

        let file = try OutlineFile.read(OutlineFile.snapshot(s).data())
        XCTAssertEqual(file.items.map(\.color), [3, nil])
        let c2 = try makeContainer(); let s2 = Store(c2.mainContext)
        let old = s2.create(title: "Old"); s2.setColor(1, for: old.id); s2.save()
        file.load(into: s2)
        XCTAssertEqual(s2.itemColors().picked, [a.id: 3])
    }

    /// In every palette: a picked color shows whatever the item's level, and as a tile through its slot; tiles side by
    /// side go through every color of the palette.
    func testPickedColorShowsInEveryPalette() {
        let look = Appearance.shared
        let (palette, rotation, contexts, modes, selected) = (look.palette, look.rotation, look.customContexts, look.customModes, look.customSelected)
        defer { look.restore(palette: palette, rotation: rotation); look.customContexts = contexts; look.customModes = modes; look.customSelected = selected }
        func check(_ name: String) {
            XCTAssertFalse(look.paletteChoices.isEmpty, name)
            for place in look.paletteChoices {
                let want = look.itemColor(depth: 0, state: .todo, assignee: .human, picked: place)
                assertSame(look.itemColor(depth: 3, state: .todo, assignee: .human, sibling: 2, picked: place), want, name)
                assertSame(look.itemColor(depth: look.colorSlot(showing: place), state: .todo, assignee: .human), want, name)
                XCTAssertEqual(look.paletteChoice(for: place), place, name)
            }
            // Picked in a palette with more colors: still one of the swatches.
            XCTAssertTrue(look.paletteChoices.contains(look.paletteChoice(for: 7)), name)
        }
        for (i, s) in TrendingPalettes.all.enumerated() {
            look.choose(suite: i)
            check(s.name)
            XCTAssertEqual(look.paletteChoices.count, s.items.count, s.name)
        }
        look.palette = .custom
        look.copyToCustom(TrendingPalettes.all[0])   // four colors in six slots: two repeat
        XCTAssertEqual(look.paletteChoices, [0, 1, 2, 3])
        check("Custom")
    }
}
