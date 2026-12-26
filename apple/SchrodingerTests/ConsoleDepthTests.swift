import XCTest
import SwiftUI
@testable import Schrodinger

/// Zooming into a Console tile: the pieces inside the tile are the next level, in the same arrangement.
final class ConsoleDepthTests: XCTestCase {
    let weights: [Double] = [6, 1, 3, 1, 2, 8, 1]
    let width: CGFloat = 350
    let place = CGSize(width: 350, height: 480)

    private func assertEqual(_ a: CGRect, _ b: CGRect, accuracy: CGFloat = 0.01, _ message: String = "", line: UInt = #line) {
        for (x, y) in [(a.minX, b.minX), (a.minY, b.minY), (a.width, b.width), (a.height, b.height)] {
            XCTAssertEqual(x, y, accuracy: accuracy, "\(message) \(a) \(b)", line: line)
        }
    }

    /// The miniature in a tile and the item's own page put every item in the same place.
    func testMiniatureMatchesPage() {
        let units = ConsoleDepth.page(weights, in: place).units
        let tile = CGRect(x: 20, y: 30, width: 171, height: 106)
        let boxes = TileNest.boxes(weights.map { TileNest.Item(weight: $0) }, page: place, in: tile)
        XCTAssertEqual(boxes.count, weights.count)
        for (b, unit) in zip(boxes, units) {
            assertEqual(b.rect, ConsoleDepth.place(unit, in: tile, gutter: TileNest.gutter))
        }
    }

    /// Whatever is under each item, and on any screen: the page is filled, one gutter all around, nothing overlaps,
    /// the items keep their order, and every tile is big enough to read.
    func testPageIsFilledAndLegible() {
        let levels: [[Double]] = [weights, [1], [1, 1], [1, 1, 1, 1, 6], [1, 40, 1], [40, 1, 1, 1, 1, 1], [0.25, 8, 0.25], Array(repeating: 1, count: 40)]
        for level in levels { for width in [280, 350, 700, 1100] as [CGFloat] { for room in [0, 200, 480, 900] as [CGFloat] { for planned in [0, 480, 880] as [CGFloat] {
            let plan = ConsoleDepth.page(level, in: CGSize(width: width, height: planned))
            let page = CGRect(x: 0, y: 0, width: width, height: plan.height(filling: room))
            XCTAssertGreaterThanOrEqual(page.height, room)
            let placed = plan.units.map { ConsoleDepth.place($0, in: page, gutter: ConsoleDepth.gutter) }
            XCTAssertEqual(placed.count, level.count)
            assertEqual(placed.reduce(CGRect.null) { $0.union($1) }, page.insetBy(dx: ConsoleDepth.gutter, dy: ConsoleDepth.gutter), "\(level) \(width)")
            for r in placed {
                XCTAssertGreaterThanOrEqual(r.width, ConsoleDepth.minTileWidth - 0.01, "\(level) \(width)")
                XCTAssertGreaterThanOrEqual(r.height, ConsoleDepth.minRowHeight - ConsoleDepth.gutter - 0.01, "\(level) \(width)")
            }
            for i in placed.indices { for j in placed.indices where i < j {
                XCTAssertFalse(placed[i].insetBy(dx: 0.1, dy: 0.1).intersects(placed[j]))
                XCTAssertTrue(placed[j].minY > placed[i].minY + 0.1 || placed[j].minX > placed[i].minX, "in order")
            } }
        } } } }
    }

    /// Four items with nothing under them and one with five, on a phone: two rows of two, then the big one across.
    func testBigItemGetsARowOfItsOwn() {
        let units = ConsoleDepth.page([1, 1, 1, 1, 6], in: place).units
        XCTAssertEqual(units.map(\.width), [0.5, 0.5, 0.5, 0.5, 1])
        XCTAssertGreaterThan(units[4].height, units[0].height * 2)
    }

    /// On a wide, tall window tiles are not narrow strips: rows are chosen for the window's height too.
    func testWideWindowHasNoStrips() {
        let size = CGSize(width: 1860, height: 880)
        for level in [[1, 1, 1], Array(repeating: 1, count: 8), weights] as [[Double]] {
            for u in ConsoleDepth.page(level, in: size).units { XCTAssertGreaterThan(u.width * size.width, u.height * size.height * 0.5, "\(level) \(u)") }
        }
    }

    /// A page fills the room there is, and is taller only when its rows need it.
    func testPageHeight() {
        let few = ConsoleDepth.page([1, 1, 1], in: place)
        XCTAssertEqual(few.height(filling: 600), 600)
        XCTAssertGreaterThan(ConsoleDepth.page(Array(repeating: 1, count: 40), in: place).height(filling: 600), 600)
        XCTAssertEqual(ConsoleDepth.page([], in: CGSize(width: 1000, height: 600)).height(filling: 600), ConsoleDepth.emptyHeight)
    }

    /// All through a zoom, the tile on the outer level and the inner level's page cover the same place.
    func testLevelsMoveAsOne() {
        let near = CGRect(x: 0, y: 0, width: 350, height: 460), far = CGRect(x: 179, y: 114, width: 171, height: 106)
        let inner = ConsoleCamera.Move(inner: true, near: near, far: far), outer = ConsoleCamera.Move(inner: false, near: near, far: far)
        func put(_ r: CGRect, _ p: ConsoleZoomEffect.Placement) -> CGRect {
            CGRect(x: r.minX * p.scale.width + p.offset.width, y: r.minY * p.scale.height + p.offset.height, width: r.width * p.scale.width, height: r.height * p.scale.height)
        }
        for step in 0...10 {
            let u = CGFloat(step) / 10
            let a = put(far, ConsoleZoomEffect.placement(away: u, move: outer)), b = put(near, ConsoleZoomEffect.placement(away: 1 - u, move: inner))
            assertEqual(a, b, "at \(u)")
        }
        // In its own place a level is drawn as it is.
        XCTAssertEqual(ConsoleZoomEffect.placement(away: 0, move: inner), ConsoleZoomEffect.Placement())
        XCTAssertEqual(ConsoleZoomEffect.placement(away: 0, move: outer), ConsoleZoomEffect.Placement())
        // The inner level starts over the tile, not yet showing; the outer one is gone at the end.
        assertEqual(put(near, ConsoleZoomEffect.placement(away: 1, move: inner)), far)
        XCTAssertEqual(ConsoleZoomEffect.placement(away: 1, move: inner).opacity, 0)
        XCTAssertEqual(ConsoleZoomEffect.placement(away: 1, move: outer).opacity, 0)
    }

    /// The path wraps onto a new line when it runs out of width.
    func testPathWraps() {
        let r = WrapLayout.arrange([CGSize(width: 40, height: 30), CGSize(width: 50, height: 30), CGSize(width: 30, height: 30)], width: 100, spacing: 6)
        XCTAssertEqual(r.origins, [CGPoint(x: 0, y: 0), CGPoint(x: 46, y: 0), CGPoint(x: 0, y: 36)])
        XCTAssertEqual(r.size, CGSize(width: 96, height: 66))
    }

    /// On an item's page the tiles are an assortment: neighbours differ, and none has the page's color.
    func testColorsAreAnAssortment() {
        XCTAssertEqual((0..<4).map { ConsoleDepth.colorSlot(parent: nil, index: $0, colors: 6) }, [0, 1, 2, 3])
        for colors in [6, 8] {
            for parent in 0..<20 {
                let slots = (0..<13).map { ConsoleDepth.colorSlot(parent: parent, index: $0, colors: colors) % colors }
                XCTAssertFalse(slots.contains(parent % colors))
                XCTAssertEqual(Set(slots).count, colors - 1)
                for (a, b) in zip(slots, slots.dropFirst()) { XCTAssertNotEqual(a, b) }
            }
        }
        XCTAssertEqual(ConsoleDepth.colorSlot(parent: 3, index: 5, colors: 1), 3)
    }

    /// Pieces in the corners of the page follow its curve; the rest have small corners.
    func testCorners() {
        let page = TileNest.Radii(topLeading: 22, bottomLeading: 4, bottomTrailing: 22, topTrailing: 4)
        let whole = ConsoleDepth.radii(CGRect(x: 0, y: 0, width: 1, height: 1), page: page)
        XCTAssertEqual(whole.topLeading, 14)
        XCTAssertEqual(whole.topTrailing, ConsoleDepth.pieceRadius)
        XCTAssertEqual(ConsoleDepth.radii(CGRect(x: 0.2, y: 0.2, width: 0.2, height: 0.2), page: page).topLeading, ConsoleDepth.pieceRadius)
    }
}
