import XCTest
import SwiftData
@testable import Schrodinger

/// Dragging Console tiles to new places, and dragging their corners to resize them.
@MainActor
final class ConsoleTileDragTests: XCTestCase {
    let a = UUID(), b = UUID(), c = UUID(), d = UUID()

    /// A tile taken out and put back in another place; out-of-range places go to the ends.
    func testMovingATileInTheOrder() {
        XCTAssertEqual(TileArrange.moving(a, to: 2, in: [a, b, c]), [b, c, a])
        XCTAssertEqual(TileArrange.moving(c, to: 0, in: [a, b, c]), [c, a, b])
        XCTAssertEqual(TileArrange.moving(b, to: 9, in: [a, b, c]), [a, c, b])
        XCTAssertEqual(TileArrange.moving(b, to: -3, in: [a, b, c]), [b, a, c])
        XCTAssertEqual(TileArrange.moving(d, to: 0, in: [a, b, c]), [a, b, c], "not a tile here: unchanged")
    }

    /// The dragged tile takes the place of the tile under its center, only when the center is well inside it.
    func testDropTargetIsTheTileUnderTheCenter() {
        let frames: [UUID: CGRect] = [a: CGRect(x: 0, y: 0, width: 100, height: 100),
                                      b: CGRect(x: 110, y: 0, width: 100, height: 100),
                                      c: CGRect(x: 220, y: 0, width: 100, height: 100)]
        let order = [a, b, c]
        XCTAssertEqual(TileArrange.target(for: CGPoint(x: 270, y: 50), dragged: a, order: order, frames: frames), 2)
        XCTAssertEqual(TileArrange.target(for: CGPoint(x: 160, y: 50), dragged: a, order: order, frames: frames), 1)
        XCTAssertNil(TileArrange.target(for: CGPoint(x: 50, y: 50), dragged: a, order: order, frames: frames), "over itself")
        XCTAssertNil(TileArrange.target(for: CGPoint(x: 105, y: 50), dragged: a, order: order, frames: frames), "in the gap")
        XCTAssertNil(TileArrange.target(for: CGPoint(x: 112, y: 50), dragged: a, order: order, frames: frames), "at the edge")
    }

    /// Over another tile's middle the dragged tile goes into it; off the middle (but not at the very edge) it takes
    /// that tile's place; in the gap or over itself, nothing.
    func testDropIntoOrBesideATile() {
        let frames: [UUID: CGRect] = [a: CGRect(x: 0, y: 0, width: 100, height: 100),
                                      b: CGRect(x: 110, y: 0, width: 100, height: 100),
                                      c: CGRect(x: 220, y: 0, width: 100, height: 100)]
        let order = [a, b, c]
        func drop(_ x: CGFloat, _ y: CGFloat) -> TileArrange.Drop? {
            TileArrange.drop(for: CGPoint(x: x, y: y), dragged: a, order: order, frames: frames)
        }
        XCTAssertEqual(drop(160, 50), .into(b), "middle of b")
        XCTAssertEqual(drop(270, 50), .into(c), "middle of c")
        XCTAssertEqual(drop(135, 50), .beside(b), "b's leading side")
        XCTAssertEqual(drop(160, 80), .beside(b), "b's lower side")
        XCTAssertEqual(drop(300, 25), .beside(c), "c's upper trailing corner")
        XCTAssertNil(drop(112, 50), "at b's very edge")
        XCTAssertNil(drop(105, 50), "in the gap")
        XCTAssertNil(drop(50, 50), "over itself")
    }

    /// A step of the path takes a drop on it or just outside its edge; a step not offered (the last) takes none.
    func testDropOnAStepOfThePath() {
        let frames: [PathDrop: CGRect] = [.top: CGRect(x: 0, y: 0, width: 50, height: 36),
                                          .item(a): CGRect(x: 56, y: 0, width: 80, height: 36),
                                          .item(b): CGRect(x: 142, y: 0, width: 80, height: 36)]
        func drop(_ x: CGFloat, _ y: CGFloat) -> PathDrop? {
            TileArrange.pathDrop(at: CGPoint(x: x, y: y), steps: [.top, .item(a)], frames: frames)
        }
        XCTAssertEqual(drop(25, 18), .top)
        XCTAssertEqual(drop(90, 18), .item(a))
        XCTAssertEqual(drop(90, 38), .item(a), "just below its edge")
        XCTAssertNil(drop(180, 18), "the item the tiles are in")
        XCTAssertNil(drop(90, 60), "below the path")
        XCTAssertNil(PathDrop.top.parentID)
        XCTAssertEqual(PathDrop.item(a).parentID, a)
    }

    /// The finger's place is where it picked the tile up plus how far it has moved, not the tile's center.
    func testPointerFollowsWhereTheTileWasPickedUp() {
        var drag = TileDragState(id: a, start: CGRect(x: 10, y: 100, width: 200, height: 160), grab: CGPoint(x: 20, y: 30), order: [a])
        drag.translation = CGSize(width: 5, height: -140)
        XCTAssertEqual(drag.pointer, CGPoint(x: 35, y: -10))
    }

    /// Dropped on a step of the path, the item becomes the last one at that level.
    func testDroppedOnThePathMovesTheItemUp() throws {
        let schema = Schema([Node.self, Proposal.self, ActivityEntry.self, Digest.self, WorkspaceFile.self, HarnessRun.self, Attachment.self])
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
        let store = Store(container.mainContext)
        let top = store.create(title: "Top")
        let mid = store.create(title: "Mid", parentID: top.id)
        let x = store.create(title: "X", parentID: mid.id)
        XCTAssertTrue(store.moveToEnd(x, under: PathDrop.item(top.id).parentID))
        XCTAssertEqual(store.children(of: top.id).map(\.title), ["Mid", "X"])
        XCTAssertTrue(store.moveToEnd(x, under: PathDrop.top.parentID))
        XCTAssertEqual(store.children(of: nil).map(\.title), ["Top", "X"])
    }

    /// Dropped into another tile, the item becomes that item's last child and leaves its siblings in order.
    func testDroppedIntoATileNestsTheItem() throws {
        let schema = Schema([Node.self, Proposal.self, ActivityEntry.self, Digest.self, WorkspaceFile.self, HarnessRun.self, Attachment.self])
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
        let store = Store(container.mainContext)
        let parent = store.create(title: "Parent")
        let x = store.create(title: "X", parentID: parent.id)
        let y = store.create(title: "Y", parentID: parent.id)
        let z = store.create(title: "Z", parentID: parent.id)
        _ = store.create(title: "Y1", parentID: y.id)
        try store.move(x, to: y.id, position: store.children(of: y.id).count)
        XCTAssertEqual(store.children(of: parent.id).map(\.title), ["Y", "Z"])
        XCTAssertEqual(store.children(of: y.id).map(\.title), ["Y1", "X"])
        XCTAssertEqual(z.parentID, parent.id)
    }

    /// The new order of the tiles becomes a position among all the siblings (some of which may not be tiles).
    func testSiblingPositionFollowsTheTiles() {
        // b moved to the end of the tiles: after c.
        XCTAssertEqual(TileArrange.siblingPosition(of: b, order: [a, c, b], siblings: [a, b, c]), 2)
        // c moved to the front.
        XCTAssertEqual(TileArrange.siblingPosition(of: c, order: [c, a, b], siblings: [a, b, c]), 0)
        // d is a sibling being edited (not a tile): a moved after b goes before d's neighbour c.
        XCTAssertEqual(TileArrange.siblingPosition(of: a, order: [b, a, c], siblings: [a, b, d, c]), 2)
        // Unmoved: its own place.
        XCTAssertEqual(TileArrange.siblingPosition(of: b, order: [a, b, c], siblings: [a, b, c]), 1)
    }

    /// The tile order applied through the store moves the item there.
    func testDroppedOrderMovesTheItem() throws {
        let schema = Schema([Node.self, Proposal.self, ActivityEntry.self, Digest.self, WorkspaceFile.self, HarnessRun.self, Attachment.self])
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
        let store = Store(container.mainContext)
        let parent = store.create(title: "Parent")
        let x = store.create(title: "X", parentID: parent.id)
        let y = store.create(title: "Y", parentID: parent.id)
        let z = store.create(title: "Z", parentID: parent.id)
        let siblings = store.children(of: parent.id).map(\.id)
        XCTAssertEqual(siblings, [x.id, y.id, z.id])
        let position = TileArrange.siblingPosition(of: x.id, order: [y.id, z.id, x.id], siblings: siblings)
        try store.move(x, to: parent.id, position: position)
        XCTAssertEqual(store.children(of: parent.id).map(\.title), ["Y", "Z", "X"])
    }

    /// Dragging a mosaic tile's corner out by a cell grows it a cell; in, shrinks it; never below 1 or past the max.
    func testResizingAMosaicTile() {
        let one = CGSize(width: 140, height: 96)          // a 1-cell tile; a cell step is 148 × 104
        XCTAssertEqual(TileArrange.span(base: 1, size: one, translation: .zero), 1)
        XCTAssertEqual(TileArrange.span(base: 1, size: one, translation: CGSize(width: 148, height: 104)), 2)
        XCTAssertEqual(TileArrange.span(base: 1, size: one, translation: CGSize(width: 60, height: 40)), 1, "less than half a cell")
        XCTAssertEqual(TileArrange.span(base: 1, size: one, translation: CGSize(width: -300, height: -300)), 1)
        XCTAssertEqual(TileArrange.span(base: 1, size: one, translation: CGSize(width: 2000, height: 2000)), TileArrange.maxSpan)
        let two = CGSize(width: 288, height: 200)
        XCTAssertEqual(TileArrange.span(base: 2, size: two, translation: CGSize(width: -148, height: -104)), 1)
    }

    /// Dragging a tessellation tile's corner scales its area by as much as the corner grows it.
    func testResizingATessellationTile() {
        let size = CGSize(width: 100, height: 100)
        XCTAssertEqual(TileArrange.weight(base: 1, size: size, translation: CGSize(width: 100, height: 0)), 2, accuracy: 0.001)
        XCTAssertEqual(TileArrange.weight(base: 1, size: size, translation: CGSize(width: -50, height: -50)), 0.25, accuracy: 0.001)
        XCTAssertEqual(TileArrange.weight(base: 2, size: size, translation: .zero), 2, accuracy: 0.001)
        XCTAssertEqual(TileArrange.weight(base: 1, size: size, translation: CGSize(width: 5000, height: 5000)), TileArrange.weightRange.upperBound)
    }

    /// Sizes set by hand are kept between launches, and can be reset.
    func testTileSizesAreKept() throws {
        let suite = "ConsoleTileDragTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let sizes = TileSizes(defaults: defaults)
        sizes.setSpan(3, for: a)
        sizes.setWeight(1.5, for: b)
        sizes.setSpan(99, for: c)
        let again = TileSizes(defaults: defaults)
        XCTAssertEqual(again.span(a), 3)
        XCTAssertEqual(again.weight(b), 1.5)
        XCTAssertEqual(again.span(c), TileArrange.maxSpan, "clamped")
        again.reset(a)
        XCTAssertFalse(TileSizes(defaults: defaults).hasSize(a))
        XCTAssertTrue(TileSizes(defaults: defaults).hasSize(b))
    }
}
