import XCTest
@testable import Schrodinger

/// Breadcrumbs in a full-screen result, and showing an item from elsewhere in the app.
@MainActor
final class BreadcrumbTests: XCTestCase {
    /// A breadcrumb asks the outline to zoom into its item.
    func testBreadcrumbAsksToZoomIntoItsItem() {
        let sel = Selection()
        sel.panel = .settings
        let id = UUID()
        sel.goTo(id)
        XCTAssertEqual(sel.zoomRequest, id)
        XCTAssertEqual(sel.panel, .outline)
    }

    /// Showing an item zooms so that it is on screen: in the grid, on its own page; in the list, out only when
    /// the item is outside the zoomed one.
    func testRevealZoomsWhereTheItemShows() {
        let grand = UUID(), item = UUID(), other = UUID()
        // Grid: an item is shown on its own page, with its controls.
        XCTAssertEqual(OutlineView.revealZoom(target: item, zoomed: grand, grid: true, inZoomedSubtree: true), .some(item))
        XCTAssertEqual(OutlineView.revealZoom(target: item, zoomed: other, grid: true, inZoomedSubtree: false), .some(item))
        XCTAssertEqual(OutlineView.revealZoom(target: item, zoomed: nil, grid: true, inZoomedSubtree: true), .some(item))
        XCTAssertNil(OutlineView.revealZoom(target: item, zoomed: item, grid: true, inZoomedSubtree: true), "it is the zoomed item")
        // List: everything under the zoomed item shows.
        XCTAssertNil(OutlineView.revealZoom(target: item, zoomed: grand, grid: false, inZoomedSubtree: true))
        XCTAssertNil(OutlineView.revealZoom(target: item, zoomed: nil, grid: false, inZoomedSubtree: true))
        XCTAssertEqual(OutlineView.revealZoom(target: item, zoomed: other, grid: false, inZoomedSubtree: false), .some(nil))
    }
}
