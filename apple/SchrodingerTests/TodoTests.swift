import XCTest
import SwiftData
@testable import Schrodinger

/// To-dos: made one with the target button, done only by their check box.
@MainActor
final class TodoTests: XCTestCase {
    private func makeStore() throws -> (ModelContainer, Store) {
        let schema = Schema([Node.self, Proposal.self, ActivityEntry.self, Digest.self, WorkspaceFile.self, HarnessRun.self, Attachment.self])
        let c = try ModelContainer(for: schema, configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
        return (c, Store(c.mainContext))
    }

    func testOnlyATodoCanBeChecked() throws {
        let (c, s) = try makeStore(); _ = c
        for n in [s.create(title: "Top"), s.create(title: "Child", parentID: s.create(title: "P").id)] {
            XCTAssertFalse(n.isTodo)
            XCTAssertFalse(s.setChecked(n, true))
            XCTAssertFalse(n.isChecked)
            s.setTodo(n, true)
            XCTAssertTrue(n.isTodo); XCTAssertFalse(n.isChecked)
            XCTAssertTrue(s.setChecked(n, true))
            XCTAssertTrue(n.isChecked)
            XCTAssertTrue(s.setChecked(n, false))
            XCTAssertTrue(n.isTodo); XCTAssertFalse(n.isChecked)
            s.setTodo(n, false)
            XCTAssertFalse(n.isTodo); XCTAssertEqual(n.state, .unset)
        }
    }

    func testDateIsOptionalAndUndoable() throws {
        let (c, s) = try makeStore(); _ = c
        let day = Date(timeIntervalSince1970: 1_800_000_000)
        // Dated before to-dos were marked as such: a to-do, and still one without the date.
        let n = s.create(title: "A", parentID: s.create(title: "P").id, due: day)
        XCTAssertEqual(n.stateRaw, "none"); XCTAssertTrue(n.isTodo)
        s.setDue(n, nil)
        XCTAssertNil(n.due); XCTAssertTrue(n.isTodo)
        s.setDue(n, day)
        s.setChecked(n, true)
        s.setTodo(n, false)
        XCTAssertNil(n.due); XCTAssertFalse(n.isTodo); XCTAssertFalse(n.isChecked)
        let off = try XCTUnwrap(s.activity(for: n.id).first { $0.detail == "no longer a to-do" })
        try s.applyUndo(off)
        XCTAssertEqual(n.due, day); XCTAssertTrue(n.isChecked)
    }

    func testStaysATodoThroughTheAIsWork() throws {
        let (c, s) = try makeStore(); _ = c
        let p = s.create(title: "P")
        let todo = s.create(title: "T", parentID: p.id, assignee: .ai), plain = s.create(title: "N", parentID: p.id, assignee: .ai)
        s.setTodo(todo, true)
        for n in [todo, plain] { s.update(n) { $0.state = .in_progress }; s.update(n) { $0.state = .review } }
        XCTAssertEqual(todo.state, .review); XCTAssertTrue(todo.isTodo)
        XCTAssertEqual(plain.state, .review); XCTAssertFalse(plain.isTodo)
        // The to-do mark survives the outline file.
        let (c2, s2) = try makeStore(); _ = c2
        _ = OutlineFile.snapshot(s).load(into: s2)
        XCTAssertEqual(s2.node(todo.id)?.state, .review); XCTAssertEqual(s2.node(todo.id)?.isTodo, true)
        for n in [todo, plain] { try s.approve(n); XCTAssertFalse(n.isChecked); XCTAssertEqual(n.assignee, .human) }
        XCTAssertEqual(todo.state, .todo); XCTAssertEqual(plain.state, .unset)
    }

    /// Early versions stored "todo" on every item: only the ones made to-dos on purpose, or dated, stay to-dos.
    func testTodosNobodyChoseBecomeOrdinaryItems() throws {
        let (c, s) = try makeStore(); _ = c
        let p = s.create(title: "P"); p.stateRaw = "todo"
        func item(_ title: String, _ raw: String) -> Node { let n = s.create(title: title, parentID: p.id); n.stateRaw = raw; return n }
        let old = item("Old", "todo"), review = item("Review", "review+todo"), done = item("Done", "done")
        let dated = item("Dated", "todo"); dated.due = Date()
        let target = item("Target", "none"); s.setTodo(target, true)
        let typed = item("Typed", "none"); s.setTitle(typed: "Typed #todo", on: typed)
        let entries = s.recentActivity(limit: 1000).count
        XCTAssertEqual(s.clearUnchosenTodos(), 3)
        for n in [p, old, review] { XCTAssertFalse(n.isTodo, n.title) }
        XCTAssertEqual(review.state, .review)
        for n in [dated, target, typed, done] { XCTAssertTrue(n.isTodo, n.title) }
        XCTAssertTrue(done.isChecked)
        XCTAssertEqual(s.recentActivity(limit: 1000).count, entries, "History does not show it")
        XCTAssertEqual(s.clearUnchosenTodos(), 0)
    }

    func testUnseenTopLevelCompletionsAreCleared() throws {
        let (c, s) = try makeStore(); _ = c
        let old = s.create(title: "Old"), checked = s.create(title: "Checked"), child = s.create(title: "Child", parentID: old.id)
        s.update(old, detail: "checked off on the widget") { $0.state = .done }
        s.update(child) { $0.state = .done }
        s.setTodo(checked, true); s.setChecked(checked, true)
        XCTAssertEqual(s.clearUnseenCompletions(), 1)
        XCTAssertFalse(old.isTodo); XCTAssertTrue(checked.isChecked); XCTAssertTrue(child.isChecked)
        XCTAssertEqual(s.clearUnseenCompletions(), 0)
        try s.applyUndo(try XCTUnwrap(s.lastActivity(for: old.id)))
        XCTAssertTrue(old.isChecked)
    }
}
