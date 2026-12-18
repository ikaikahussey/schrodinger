import XCTest
import SwiftUI
import SwiftData
@testable import Schrodinger

/// The items under a Console tile, drawn inside it as nested pieces of its own translucent color.
@MainActor
final class ConsoleTileNestTests: XCTestCase {
    let area = CGRect(x: 0, y: 0, width: 200, height: 120)

    /// Every piece sits inside the area, and the items under a piece sit inside that piece.
    func testPiecesNestInsideTheirParents() {
        let items = [
            TileNest.Item(weight: 3, children: [TileNest.Item(weight: 1), TileNest.Item(weight: 1)]),
            TileNest.Item(weight: 1, done: true),
        ]
        let boxes = TileNest.boxes(items, in: area)
        XCTAssertEqual(boxes.filter { $0.depth == 1 }.count, 2)
        XCTAssertEqual(boxes.filter { $0.depth == 2 }.count, 2)
        for b in boxes { XCTAssertTrue(area.contains(b.rect), "\(b.rect) is outside the tile") }
        let parent = boxes[0]
        XCTAssertEqual(parent.depth, 1)
        for child in boxes where child.depth == 2 { XCTAssertTrue(parent.rect.contains(child.rect)) }
        XCTAssertTrue(boxes.contains { $0.depth == 1 && $0.done }, "a done item is kept, drawn as an outline")
    }

    /// Bigger items (more under them) get bigger pieces.
    func testPiecesAreInProportion() {
        let boxes = TileNest.boxes([TileNest.Item(weight: 4), TileNest.Item(weight: 1)], in: area)
        XCTAssertEqual(boxes.count, 2)
        let a = boxes[0].rect.width * boxes[0].rect.height, b = boxes[1].rect.width * boxes[1].rect.height
        XCTAssertGreaterThan(a, b * 2.5)
    }

    /// Only two levels are drawn, and pieces too small to see are left out.
    func testDepthAndSizeLimits() {
        let deep = TileNest.Item(weight: 1, children: [TileNest.Item(weight: 1, children: [TileNest.Item(weight: 1)])])
        XCTAssertEqual(TileNest.boxes([deep], in: area).map(\.depth), [1, 2])
        XCTAssertTrue(TileNest.boxes([deep], in: CGRect(x: 0, y: 0, width: 3, height: 3)).isEmpty)
        XCTAssertTrue(TileNest.boxes([], in: area).isEmpty)
        let many = Array(repeating: TileNest.Item(weight: 1), count: 100)
        XCTAssertLessThanOrEqual(TileNest.boxes(many, in: area).count, TileNest.maxPerLevel)
    }

    /// The tree read from the outline: weights by what is under each item, done items marked, two levels deep.
    func testItemsUnderAnItem() throws {
        let schema = Schema([Node.self, Proposal.self, ActivityEntry.self, Digest.self, WorkspaceFile.self, HarnessRun.self, Attachment.self])
        let c = try ModelContainer(for: schema, configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
        let s = Store(c.mainContext)
        let top = s.create(title: "Top")
        let a = s.create(title: "A", parentID: top.id), b = s.create(title: "B", parentID: top.id)
        let a1 = s.create(title: "A1", parentID: a.id), deep = s.create(title: "Deep", parentID: a1.id)
        s.update(b) { $0.state = .done }
        let kids: [UUID?: [Node]] = [top.id: [a, b], a.id: [a1], a1.id: [deep]]
        let items = TileNest.items(under: top.id, kids: kids)
        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(items[0].weight, Treemap.weight(count: 1))
        XCTAssertEqual(items[0].children.count, 1)
        XCTAssertTrue(items[0].children[0].children.isEmpty, "only two levels")
        XCTAssertTrue(items[1].done)
        XCTAssertTrue(TileNest.items(under: b.id, kids: kids).isEmpty)
    }

    /// Each layer of the same translucent color laid on the last shows deeper: on a light page, darker.
    func testLayersDeepen() {
        let amber = Color(red: 1, green: 0.75, blue: 0)
        let env = EnvironmentValues()
        let one = TileNest.composite(amber, layers: 1, dark: false).resolve(in: env)
        let two = TileNest.composite(amber, layers: 2, dark: false).resolve(in: env)
        let three = TileNest.composite(amber, layers: 3, dark: false).resolve(in: env)
        XCTAssertGreaterThan(one.blue, two.blue)
        XCTAssertGreaterThan(two.blue, three.blue)
        XCTAssertEqual(Double(one.blue), 0.3, accuracy: 0.02, "70% amber over white")
    }
}
