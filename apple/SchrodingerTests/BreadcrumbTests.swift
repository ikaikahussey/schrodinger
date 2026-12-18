import XCTest
@testable import Schrodinger

/// Breadcrumbs in a full-screen result, and showing an item from elsewhere in the app.
@MainActor
final class BreadcrumbTests: XCTestCase {
    /// A breadcrumb asks the outline to zoom into its item (and to open it only for the result's own item).
    func testBreadcrumbAsksToZoomIntoItsItem() {
        let sel = Selection()
        sel.panel = .settings
        let id = UUID()
        sel.goTo(id, open: false)
        XCTAssertEqual(sel.zoomRequest, id)
        XCTAssertFalse(sel.zoomRequestOpens)
        XCTAssertEqual(sel.panel, .outline)
        sel.goTo(id, open: true)
        XCTAssertTrue(sel.zoomRequestOpens)
    }

    /// Showing an item zooms so that it is on screen: in the grid, at its parent's level; in the list, out only when
    /// the item is outside the zoomed one.
    func testRevealZoomsWhereTheItemShows() {
        let grand = UUID(), parent = UUID(), item = UUID(), other = UUID()
        // Grid: only the zoomed item's own level shows.
        XCTAssertEqual(OutlineView.revealZoom(target: item, parent: parent, zoomed: grand, grid: true, inZoomedSubtree: true), .some(parent))
        XCTAssertEqual(OutlineView.revealZoom(target: item, parent: parent, zoomed: other, grid: true, inZoomedSubtree: false), .some(parent))
        XCTAssertNil(OutlineView.revealZoom(target: item, parent: parent, zoomed: parent, grid: true, inZoomedSubtree: true), "already on screen")
        XCTAssertNil(OutlineView.revealZoom(target: item, parent: parent, zoomed: item, grid: true, inZoomedSubtree: true), "it is the zoomed item")
        XCTAssertEqual(OutlineView.revealZoom(target: item, parent: nil, zoomed: other, grid: true, inZoomedSubtree: false), .some(nil), "top level: the whole outline")
        XCTAssertNil(OutlineView.revealZoom(target: item, parent: nil, zoomed: nil, grid: true, inZoomedSubtree: true))
        // List: everything under the zoomed item shows.
        XCTAssertNil(OutlineView.revealZoom(target: item, parent: parent, zoomed: grand, grid: false, inZoomedSubtree: true))
        XCTAssertNil(OutlineView.revealZoom(target: item, parent: parent, zoomed: nil, grid: false, inZoomedSubtree: true))
        XCTAssertEqual(OutlineView.revealZoom(target: item, parent: parent, zoomed: other, grid: false, inZoomedSubtree: false), .some(nil))
    }
}
