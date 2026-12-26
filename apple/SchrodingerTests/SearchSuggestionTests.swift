import XCTest
@testable import Schrodinger

/// What the search bar offers as a word is typed, and what the search text becomes when one is picked.
@MainActor final class SearchSuggestionTests: XCTestCase {
    private let groceries = SavedView(name: "Weekly groceries", search: "#shop")
    private let calls = SavedView(name: "Calls", filter: "mine")
    private let tags = ["call", "shop", "@mina", "home"]

    private func offered(_ search: String, filter: OutlineView.Filter = .all) -> [SearchSuggestion] {
        SearchSuggestion.all(for: search, views: [groceries, calls], tags: tags, filter: filter)
    }

    func testNothingIsOfferedUntilAWordIsTyped() {
        XCTAssertEqual(offered(""), [])
        XCTAssertEqual(offered("   "), [])
        XCTAssertEqual(offered("call "), [])
        XCTAssertEqual(offered("zzz"), [])
    }

    func testAWordOffersViewsThenTagsThenFilters() {
        XCTAssertEqual(offered("Cal"), [.view(calls), .tag("call")])
        XCTAssertEqual(offered("mi"), [.tag("@mina"), .filter(.mine)])
        XCTAssertEqual(offered("we"), [.view(groceries), .filter(.week)])
        XCTAssertEqual(offered("all"), [], "All is not a filter to turn on")
        XCTAssertEqual(offered("mine", filter: .mine), [], "the filter that is on is not offered again")
    }

    func testHashAndAtOfferTagsAndPeople() {
        XCTAssertEqual(offered("#"), [.tag("call"), .tag("shop"), .tag("home")])
        XCTAssertEqual(offered("#sh"), [.tag("shop")])
        XCTAssertEqual(offered("@"), [.tag("@mina")])
        XCTAssertEqual(offered("#call"), [], "typed in full: it is in the search already")
        XCTAssertEqual(offered("#call #"), [.tag("shop"), .tag("home")])
    }

    /// A view replaces the whole search, so every word typed has to be in its name.
    func testAViewNeedsEveryWordTyped() {
        XCTAssertEqual(offered("weekly gro"), [.view(groceries)])
        XCTAssertEqual(offered("milk gro"), [])
    }

    func testPickingReplacesOnlyTheWordBeingTyped() {
        XCTAssertEqual(SearchSuggestion.completing("milk #sh", with: "shop"), "milk #shop ")
        XCTAssertEqual(SearchSuggestion.completing("mi", with: "@mina"), "@mina ")
        XCTAssertEqual(SearchSuggestion.droppingWord("milk blo"), "milk ")
        XCTAssertEqual(SearchSuggestion.droppingWord("blo"), "")
        XCTAssertEqual(SearchSuggestion.droppingWord(" blo"), "")
    }

    /// Results are the same wherever the search starts; without one the outline is where it was.
    func testASearchLeavesTheZoomOutAndKeepsItsPlace() {
        let id = UUID()
        XCTAssertNil(OutlineView.shownZoom(place: id, limited: true))
        XCTAssertEqual(OutlineView.shownZoom(place: id, limited: false), id)
    }

    func testTheRowIsLimited() {
        let many = (0..<40).map { "t\($0)" }
        XCTAssertEqual(SearchSuggestion.all(for: "#t", views: [], tags: many, filter: .all).count, SearchSuggestion.limit)
    }
}
