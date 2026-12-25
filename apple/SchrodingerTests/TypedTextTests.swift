import XCTest
import SwiftData
@testable import Schrodinger

/// What typing in an item's text does, wherever it is typed (row, focused card, Console tile).
@MainActor
final class TypedTextTests: XCTestCase {
    private func makeStore() throws -> (ModelContainer, Store) {
        let schema = Schema([Node.self, Proposal.self, ActivityEntry.self, Digest.self, WorkspaceFile.self, HarnessRun.self, Attachment.self])
        let c = try ModelContainer(for: schema, configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
        return (c, Store(c.mainContext))
    }

    func testTagsThatActAreTakenOut() {
        let t = TypedTitle(" Call Keoni @ai #doing #phone ")
        XCTAssertEqual(t.text, "Call Keoni #phone")
        XCTAssertEqual(t.assignee, .ai)
        XCTAssertEqual(t.state, .in_progress)
        let plain = TypedTitle("Lunch with @keoni")
        XCTAssertEqual(plain.text, "Lunch with @keoni")
        XCTAssertNil(plain.assignee)
        XCTAssertNil(plain.state)
    }

    func testTitleIsSavedAsKept() throws {
        let (c, s) = try makeStore(); _ = c
        let p = s.create(title: "P")
        let n = s.create(title: "", parentID: p.id)
        XCTAssertEqual(s.setTitle(typed: "Buy milk #todo", on: n), "Buy milk")
        XCTAssertEqual(n.title, "Buy milk")
        XCTAssertEqual(n.state, .todo)
        XCTAssertEqual(s.setTitle(typed: "Buy milk #done", on: n), "Buy milk #done", "only the check box marks an item done")
        XCTAssertEqual(n.state, .todo)
        XCTAssertEqual(s.setTitle(typed: "Read https://example.com/a now", on: n), "Read now")
        XCTAssertEqual(s.attachments(for: n.id).count, 1)
    }

    func testPastedListBecomesChildren() throws {
        let (c, s) = try makeStore(); _ = c
        let p = s.create(title: "Groceries")
        var trail: [(indent: Int, id: UUID)] = []
        s.addListChildren(ListText.extract(from: "- dairy\n  - milk\n- [x] bread", includeLastLine: true).items, to: p, trail: &trail)
        let kids = s.children(of: p.id)
        XCTAssertEqual(kids.map(\.title), ["dairy", "bread"])
        XCTAssertEqual(s.children(of: kids[0].id).map(\.title), ["milk"])
        XCTAssertEqual(kids[1].state, .done)
    }
}
