import XCTest
import SwiftUI
import SwiftData
@testable import Schrodinger

@MainActor
final class StoreTests: XCTestCase {
    func makeContainer() throws -> ModelContainer {
        let schema = Schema([Node.self, Proposal.self, ActivityEntry.self, Digest.self, WorkspaceFile.self, HarnessRun.self, Attachment.self])
        return try ModelContainer(for: schema, configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
    }

    func testTreeProgressAndMoveGuard() throws {
        let c = try makeContainer(); let s = Store(c.mainContext)
        let p = s.create(title: "P")
        let a = s.create(title: "A", parentID: p.id)
        let b = s.create(title: "B", parentID: p.id)
        let a1 = s.create(title: "A1", parentID: a.id)
        XCTAssertEqual(s.progress(of: p.id).total, 2)      // leaves: A1, B
        s.update(a1) { $0.state = .done }
        XCTAssertEqual(s.progress(of: p.id).pct, 50)
        try s.move(b, to: a.id, position: 0)
        XCTAssertEqual(s.children(of: a.id).map(\.title), ["B", "A1"])
        XCTAssertThrowsError(try s.move(a, to: a1.id, position: 0))
    }

    func testPruneDoneDatedRemovesOnlyOldCheckedLeaves() throws {
        let c = try makeContainer(); let s = Store(c.mainContext)
        let p = s.create(title: "P")
        let due = Date()
        let oldDone = s.create(title: "old done", parentID: p.id, due: due)
        let newDone = s.create(title: "new done", parentID: p.id, due: due)
        let undated = s.create(title: "undated done", parentID: p.id)
        let open = s.create(title: "open dated", parentID: p.id, due: due)
        let parent = s.create(title: "dated parent", parentID: p.id, due: due)
        _ = s.create(title: "child", parentID: parent.id)
        for n in [oldDone, newDone, undated, parent] { s.update(n) { $0.state = .done } }
        let tenDaysAgo = Date().addingTimeInterval(-10 * 86400)
        for n in [oldDone, undated, open, parent] { n.updatedAt = tenDaysAgo }
        XCTAssertEqual(s.pruneDoneDated(olderThan: 7), 1)
        XCTAssertEqual(Set(s.children(of: p.id).map(\.title)), ["new done", "undated done", "open dated", "dated parent"])
    }

    func testDeleteKeepingChildrenMovesThemUp() throws {
        let c = try makeContainer(); let s = Store(c.mainContext)
        let p = s.create(title: "P")
        let a = s.create(title: "A", parentID: p.id, position: 0)
        _ = s.create(title: "A1", parentID: a.id, position: 0)
        let a2 = s.create(title: "A2", parentID: a.id, position: 1)
        _ = s.create(title: "A2x", parentID: a2.id)
        _ = s.create(title: "B", parentID: p.id, position: 1)
        s.delete(a, keepChildren: true)
        XCTAssertEqual(s.children(of: p.id).map(\.title), ["A1", "A2", "B"])
        XCTAssertEqual(s.children(of: a2.id).map(\.title), ["A2x"])
        let b = s.children(of: p.id).last!
        _ = s.create(title: "B1", parentID: b.id)
        s.delete(b, keepChildren: false)
        XCTAssertEqual(s.children(of: p.id).map(\.title), ["A1", "A2"])
        XCTAssertEqual(s.descendants(of: p.id).count, 3)
    }

    func testDeleteLeavesOneEntryPerDeletedItem() throws {
        let c = try makeContainer(); let s = Store(c.mainContext)
        let p = s.create(title: "P")
        let a = s.create(title: "A", parentID: p.id)
        let a1 = s.create(title: "A1", parentID: a.id)
        s.update(a) { $0.title = "A renamed" }
        let ids = [a.id, a1.id]
        s.delete(a); s.save()
        for id in ids {
            let left = s.activity(for: id)
            XCTAssertEqual(left.map(\.action), [HistoryAction.delete])
        }
        XCTAssertEqual(s.activity(for: ids[0]).first?.detail, "A renamed")
        XCTAssertEqual(s.activity(for: ids[1]).first?.undo?["parent_id"] as? String, ids[0].uuidString)
        // Old entries are dropped after 90 days; recent ones stay.
        XCTAssertEqual(s.pruneHistory(olderThan: 90), 0)
        XCTAssertEqual(s.pruneHistory(olderThan: 90, now: Date().addingTimeInterval(91 * 86400)), 2)
    }

    func testReinstateBringsBackItemAndWhatWasDeletedWithIt() throws {
        let c = try makeContainer(); let s = Store(c.mainContext)
        let p = s.create(title: "P")
        _ = s.create(title: "first", parentID: p.id)
        let a = s.create(title: "A", parentID: p.id)
        _ = s.create(title: "last", parentID: p.id)
        let early = s.create(title: "removed earlier", parentID: a.id)
        let a1 = s.create(title: "A1", parentID: a.id)
        let a1x = s.create(title: "A1x", parentID: a1.id)
        let due = Date(timeIntervalSince1970: 1_800_000_000)
        s.update(a) { $0.notes = "note"; $0.due = due; $0.state = .done; $0.assignee = .shared }
        let aID = a.id, a1ID = a1.id, a1xID = a1x.id, earlyID = early.id
        s.delete(early); s.save()
        // That one was removed a while before the rest.
        for e in s.activity(for: earlyID) { e.createdAt = Date().addingTimeInterval(-3600) }
        s.delete(a); s.save()
        XCTAssertEqual(s.children(of: p.id).map(\.title), ["first", "last"])
        // Deleted items show where they were, in order.
        let rows = s.history(since: Date().addingTimeInterval(-86400))
        XCTAssertEqual(rows.map(\.title), ["P", "first", "A", "removed earlier", "A1", "A1x", "last"])
        XCTAssertEqual(rows.first { $0.id == a1ID }?.parentID, aID)

        // Reinstating the child of a deleted item brings its parent back first, and what was under the child.
        let back = try XCTUnwrap(s.reinstate(a1ID)); s.save()
        XCTAssertEqual(back.id, a1ID)
        XCTAssertEqual(s.children(of: p.id).map(\.title), ["first", "A", "last"])
        let ra = try XCTUnwrap(s.node(aID))
        XCTAssertEqual(ra.notes, "note"); XCTAssertEqual(ra.due, due); XCTAssertEqual(ra.state, .done); XCTAssertEqual(ra.assignee, .shared)
        XCTAssertEqual(s.children(of: aID).map(\.title), ["A1"])
        XCTAssertEqual(s.children(of: a1ID).map(\.id), [a1xID])
        // The one removed earlier stays deleted, and can be brought back by itself.
        XCTAssertNil(s.node(earlyID))
        XCTAssertEqual(s.history(since: Date().addingTimeInterval(-86400)).filter(\.deleted).map(\.title), ["removed earlier"])
        XCTAssertNotNil(s.reinstate(earlyID)); s.save()
        XCTAssertEqual(s.children(of: aID).map(\.title), ["removed earlier", "A1"])
        XCTAssertTrue(s.history(since: Date().addingTimeInterval(-86400)).allSatisfy { !$0.deleted })
        XCTAssertNil(s.reinstate(UUID()))
    }

    func testHistoryMarksAddedDeletedRenamedCompleted() throws {
        let c = try makeContainer(); let s = Store(c.mainContext)
        let longAgo = Date().addingTimeInterval(-30 * 86400)
        let p = s.create(title: "P")
        let keep = s.create(title: "keep", parentID: p.id)
        let rename = s.create(title: "old name", parentID: p.id)
        let finish = s.create(title: "finish", parentID: p.id)
        let gone = s.create(title: "gone", parentID: p.id)
        let goneChild = s.create(title: "gone child", parentID: gone.id)
        let goneID = gone.id, goneChildID = goneChild.id
        // Everything so far happened a month ago.
        for n in [p, keep, rename, finish, gone, goneChild] { n.createdAt = longAgo }
        for e in s.recentActivity(limit: 1000) { e.createdAt = longAgo }
        s.save()
        let since = Date().addingTimeInterval(-86400)

        s.update(rename) { $0.title = "new name" }
        s.update(finish) { $0.state = .done }
        s.delete(gone)
        let fresh = s.create(title: "fresh", parentID: p.id)
        let blank = s.create(title: "", parentID: p.id)
        s.delete(blank)   // typed nothing, removed: leaves no trace
        s.save()

        let rows = s.history(since: since)
        XCTAssertEqual(rows.map(\.title), ["P", "keep", "new name", "finish", "gone", "gone child", "fresh"])
        XCTAssertEqual(rows.map(\.depth), [0, 1, 1, 1, 1, 2, 1])
        func row(_ id: UUID) -> HistoryRow { rows.first { $0.id == id }! }
        XCTAssertTrue(row(p.id).changes.isEmpty)
        XCTAssertTrue(row(keep.id).changes.isEmpty)
        XCTAssertEqual(row(rename.id).changes, [.renamed]); XCTAssertEqual(row(rename.id).oldTitle, "old name")
        XCTAssertEqual(row(finish.id).changes, [.completed]); XCTAssertTrue(row(finish.id).done)
        XCTAssertEqual(row(goneID).changes, [.deleted]); XCTAssertTrue(row(goneID).deleted)
        XCTAssertTrue(row(goneChildID).deleted)
        XCTAssertEqual(row(fresh.id).changes, [.added])
        XCTAssertEqual(HistoryRow.summary(rows), "1 added · 2 deleted · 1 renamed · 1 completed")

        // Changes only: unchanged items go, except those holding a changed item.
        XCTAssertEqual(s.history(since: since, changesOnly: true).map(\.title), ["P", "new name", "finish", "gone", "gone child", "fresh"])
        // Nothing happened in the last minute of a period that starts in the future.
        XCTAssertTrue(s.history(since: Date().addingTimeInterval(60), changesOnly: true).isEmpty)
    }

    /// A handed-off item, with a model that runs in the app (a test double): the draft comes back for review; a shared
    /// item becomes the owner's turn; review notes go into the redo.
    func testInProcessHandoffWithTestProvider() async throws {
        let c = try makeContainer(); let s = Store(c.mainContext)
        let p = s.create(title: "P"); p.goal = "ship"
        let ai = s.create(title: "first", parentID: p.id, assignee: .ai)
        let sh = s.create(title: "Meet funder #meeting", parentID: p.id, assignee: .shared)
        let hum = s.create(title: "human thing", parentID: p.id, assignee: .human)
        s.save()
        XCTAssertTrue(ProjectAgent.aiTurn(ai)); XCTAssertTrue(ProjectAgent.aiTurn(sh)); XCTAssertFalse(ProjectAgent.aiTurn(hum))
        let r = try await InProcessAgent.handoff(nodeID: ai.id, container: c, provider: TestProvider())
        XCTAssertFalse(r.done, "an in-app draft goes to the owner for review")
        XCTAssertEqual(s.applyHandoff(r, to: ai), .needsYou)
        XCTAssertEqual(ai.state, .review)
        XCTAssertFalse(ProjectAgent.aiTurn(ai), "nothing left to hand off on a drafted item")
        XCTAssertEqual(hum.state, .unset)
        let r2 = try await InProcessAgent.handoff(nodeID: sh.id, container: c, provider: TestProvider())
        XCTAssertEqual(s.applyHandoff(r2, to: sh), .yourTurn)
        XCTAssertEqual(sh.state, .in_progress); XCTAssertEqual(sh.aiStatus, .done); XCTAssertTrue(sh.isYourTurn)
        XCTAssertTrue(s.byTag(assignee: .human).contains { $0.tag == "#meeting" && $0.tasks.contains { $0.0.id == sh.id } })
        // reject with note → redo includes the note
        try s.reject(ai, note: "make it shorter")
        let r3 = try await InProcessAgent.handoff(nodeID: ai.id, container: c, provider: TestProvider())
        s.applyHandoff(r3, to: ai)
        XCTAssertTrue(ai.artifact?.contains("make it shorter") ?? false)
        try s.approve(ai)
        XCTAssertEqual(ai.state, .unset, "approving accepts the result; only a check box marks an item done")
        XCTAssertFalse(ProjectAgent.aiTurn(ai), "an approved item is the owner's, not the AI's to do again")
        // send shared back → the AI's part is pending again
        try s.sendBackToAI(sh, note: "add parking")
        XCTAssertEqual(sh.aiStatus, .pending)
        let r4 = try await InProcessAgent.handoff(nodeID: sh.id, container: c, provider: TestProvider())
        s.applyHandoff(r4, to: sh)
        XCTAssertEqual(sh.aiStatus, .done); XCTAssertTrue(sh.artifact?.contains("add parking") ?? false)
        // Opening Digest writes the digest.
        try await ProjectAgent(container: c, projectID: p.id, provider: TestProvider()).writeDigest()
        XCTAssertFalse(s.digests(for: p.id).isEmpty)
    }

    /// Nothing looks over the outline on its own: writing the digest files no notices and adds no items.
    func testDigestFilesNoNoticesOrTasks() async throws {
        let c = try makeContainer(); let s = Store(c.mainContext)
        let p = s.create(title: "Quiet")
        let old = s.create(title: "Untouched for a month", parentID: p.id)
        old.lastActivityAt = Date().addingTimeInterval(-30 * 86400)
        s.save()
        try await ProjectAgent(container: c, projectID: p.id, provider: TestProvider()).writeDigest()
        XCTAssertTrue(s.inbox().isEmpty)
        XCTAssertEqual(s.children(of: p.id).count, 1)
        // Notices filed by an earlier version are closed at launch; suggestions asked for on an item are kept.
        s.propose(projectID: p.id, nodeID: old.id, type: .stale, summary: "old notice")
        s.propose(projectID: p.id, nodeID: old.id, type: .note, summary: "Add", payload: ["text": "x"])
        s.dismissAutomaticNotices()
        XCTAssertEqual(s.inbox().map(\.type), [.note])
        // The Inbox's Clear All dismisses what is left.
        s.dismissAll(s.inbox())
        XCTAssertTrue(s.inbox().isEmpty)
    }

    /// What each filter shows (and so what its button counts).
    func testFilterIncludes() throws {
        let c = try makeContainer(); let s = Store(c.mainContext)
        let p = s.create(title: "P")
        let mine = s.create(title: "Mine", parentID: p.id, assignee: .human); mine.state = .todo
        let ai = s.create(title: "AI", parentID: p.id, assignee: .ai); ai.state = .todo
        let back = s.create(title: "Returned", parentID: p.id, assignee: .ai); back.state = .review
        let stuck = s.create(title: "Stuck", parentID: p.id, assignee: .human); stuck.state = .blocked
        let soon = s.create(title: "Soon", parentID: p.id, assignee: .human, due: Date().addingTimeInterval(86400)); soon.state = .todo
        let finished = s.create(title: "Finished", parentID: p.id, assignee: .human); finished.state = .done
        s.save()
        let items = [mine, ai, back, stuck, soon, finished]
        func shown(_ f: OutlineView.Filter) -> [String] { items.filter { f.includes($0) }.map(\.title) }
        XCTAssertEqual(shown(.all).count, 6)
        XCTAssertEqual(shown(.mine), ["Mine", "Stuck", "Soon"])
        XCTAssertEqual(shown(.ai), ["AI"], "an item the AI has returned is in Review, not AI")
        XCTAssertEqual(shown(.review), ["Returned"])
        XCTAssertEqual(shown(.blocked), ["Stuck"])
        XCTAssertEqual(shown(.week), ["Soon"])
        XCTAssertEqual(shown(.done), ["Finished"])
        XCTAssertTrue(OutlineView.textMatches(mine, terms: ["min"]))
        XCTAssertFalse(OutlineView.textMatches(mine, terms: ["#nope"]))
    }

    /// Comments from the result's comment form go on the item, which is the AI's to redo.
    func testRequestEdits() throws {
        let c = try makeContainer(); let s = Store(c.mainContext)
        let p = s.create(title: "P")
        let t = s.create(title: "Draft the letter", parentID: p.id, assignee: .ai); t.artifact = "Dear all"; t.state = .review
        let sh = s.create(title: "Plan", parentID: p.id, assignee: .shared); sh.artifact = "Plan v1"; sh.aiStatus = .done
        s.save()
        s.requestEdits(t, note: "  Make it shorter \n")
        XCTAssertEqual(t.state, .unset)
        XCTAssertTrue(t.acceptanceNote.contains("Make it shorter"))
        XCTAssertTrue(ProjectAgent.aiTurn(t), "the item is the AI's to redo")
        s.requestEdits(sh, note: "Add parking")
        XCTAssertEqual(sh.aiStatus, .pending)
        XCTAssertTrue(sh.acceptanceNote.contains("Add parking"))
    }

    /// The review box lists the items in review, and nothing else.
    func testResultsToReview() throws {
        let c = try makeContainer(); let s = Store(c.mainContext)
        let p = s.create(title: "P")
        let review = s.create(title: "Needs me", parentID: p.id); review.artifact = "draft"; review.state = .review
        let approved = s.create(title: "Approved", parentID: p.id); approved.artifact = "result"; approved.state = .done
        let mine = s.create(title: "Plain to-do", parentID: p.id); mine.state = .todo
        s.save()
        XCTAssertEqual(ReviewBox.items(in: [p, review, approved, mine]).map(\.id), [review.id])
        try s.approve(review)
        XCTAssertTrue(ReviewBox.items(in: [p, review, approved, mine]).isEmpty)
    }

    /// The line an item's row shows for its hand-off.
    func testJobStatusLine() {
        var j = AgentJob(kind: .handoff, title: "Find the deadline")
        XCTAssertTrue(j.statusLine.hasPrefix("Waiting for the AI"))
        j.status = .working; j.route = .inProcess
        XCTAssertEqual(j.statusLine, "The AI is working on this. Keep the app open.")
        j.route = .background
        XCTAssertEqual(j.statusLine, "The AI is working on this")
        j.continuations = 2
        XCTAssertTrue(j.statusLine.contains("still going"))
        j.status = .needsYou; j.summary = "Which year?"
        XCTAssertEqual(j.statusLine, "🚦 Which year?")
        j.summary = ""
        XCTAssertEqual(j.statusLine, "🚦")
        j.status = .done; j.summary = "Due March 3."
        XCTAssertEqual(j.statusLine, "AI: Due March 3.")
        j.status = .failed; j.error = "No API key. Add one in Settings."
        XCTAssertEqual(j.statusLine, "The hand-off failed: No API key. Add one in Settings.")
    }

    /// The local model server's wire format: its address, tool calls with text or object arguments, hidden reasoning.
    func testLocalProviderWireFormat() {
        XCTAssertEqual(LocalProvider.url("", "/models")?.absoluteString, "http://localhost:11434/v1/models")
        XCTAssertEqual(LocalProvider.url("localhost:1234/", "/chat/completions")?.absoluteString, "http://localhost:1234/v1/chat/completions")
        XCTAssertEqual(LocalProvider.url("http://127.0.0.1:8080/v1", "/models")?.absoluteString, "http://127.0.0.1:8080/v1/models")
        let reply = JSONText.decode(#"""
            {"choices": [{"message": {"role": "assistant", "content": "<think>hmm</think>\n Draft. ", "tool_calls": [
              {"id": "a1", "type": "function", "function": {"name": "web_fetch", "arguments": "{\"url\":\"https://example.org\"}"}},
              {"type": "function", "function": {"name": "finish", "arguments": {"artifact": "Done"}}},
              {"type": "function", "function": {"name": ""}}]}}]}
            """#)
        let msg = LocalProvider.message(of: reply)
        XCTAssertEqual(LocalProvider.text(of: msg), "Draft.")
        let calls = LocalProvider.toolCalls(of: msg)
        XCTAssertEqual(calls.map(\.name), ["web_fetch", "finish"])
        XCTAssertEqual(calls[0].input["url"] as? String, "https://example.org")
        XCTAssertEqual(calls[1].id, "call_1"); XCTAssertEqual(calls[1].input["artifact"] as? String, "Done")
        XCTAssertTrue(LocalProvider.toolCalls(of: [:]).isEmpty)
        #if os(macOS)
        XCTAssertTrue(ProviderKind.offered.contains(.local))
        #else
        XCTAssertFalse(ProviderKind.offered.contains(.local))
        #endif
    }

    /// What the model hands in is read defensively and applied to the item as in-app changes.
    func testHandoffResultIsParsedAndApplied() throws {
        let c = try makeContainer(); let s = Store(c.mainContext)
        let p = s.create(title: "Grant")
        let t = s.create(title: "Find the deadline", parentID: p.id, assignee: .ai)
        let r = HandoffResult.parse([
            "summary": " Found it. ", "result_markdown": "Due March 3.", "done": true,
            "child_items": [["title": "Email the program officer", "assignee": "human", "due": "2027-03-01", "notes": "Ask about page limits"],
                            ["title": "  ", "assignee": "ai"], ["title": "Draft the budget", "assignee": "nobody"]],
            "notes_append": "Deadline: March 3", "links": ["https://example.org/rfp", "not a link"], "questions": []])
        XCTAssertEqual(r.summary, "Found it.")
        XCTAssertEqual(r.children.map(\.title), ["Email the program officer", "Draft the budget"])
        XCTAssertEqual(r.children.map(\.assignee), [.human, .human])
        XCTAssertNotNil(r.children[0].due)
        XCTAssertNil(HandoffResult.day("soon"))
        XCTAssertEqual(s.applyHandoff(r, to: t), .done)
        XCTAssertEqual(t.artifact, "Due March 3.")
        XCTAssertEqual(t.notes, "Deadline: March 3")
        XCTAssertEqual(s.children(of: t.id).map(\.title), ["Email the program officer", "Draft the budget"])
        XCTAssertEqual(s.children(of: t.id).first?.notes, "Ask about page limits")
        XCTAssertEqual(s.attachments(for: t.id).map(\.urlString), ["https://example.org/rfp"])
        XCTAssertEqual(t.state, .review, "whatever the AI returns waits for the owner's approval")
        // Applying the same result again adds nothing twice.
        s.applyHandoff(r, to: t)
        XCTAssertEqual(s.children(of: t.id).count, 2)
        XCTAssertEqual(s.attachments(for: t.id).count, 1)
        // Finished with nothing left: still in review until the owner approves it. Questions: listed on the item.
        let plain = s.create(title: "Look up the address", parentID: p.id, assignee: .ai)
        XCTAssertEqual(s.applyHandoff(HandoffResult(summary: "ok", markdown: "1 Main St", done: true), to: plain), .done)
        XCTAssertEqual(plain.state, .review)
        try s.approve(plain)
        XCTAssertEqual(plain.state, .unset)
        let asks = s.create(title: "Book the room", parentID: p.id, assignee: .ai)
        XCTAssertEqual(s.applyHandoff(HandoffResult(markdown: "Options", done: true, questions: ["Which day?"]), to: asks), .needsYou)
        XCTAssertEqual(asks.state, .review)
        XCTAssertTrue(asks.artifact?.contains("Which day?") ?? false)
    }

    /// The reply to a hand-off request: the tool call is the result; a paused turn is continued; text is a fallback.
    func testClaudeRepliesAreRead() throws {
        let body = ClaudeRequest.handoffBody(model: "m", system: "s", prompt: "p", serverTools: true)
        XCTAssertTrue(ClaudeRequest.hasServerTools(body))
        let bare = ClaudeRequest.withoutServerTools(body)
        XCTAssertFalse(ClaudeRequest.hasServerTools(bare))
        XCTAssertEqual((bare["tools"] as? [[String: Any]])?.compactMap { $0["name"] as? String }, [ClaudeRequest.submitResult])
        XCTAssertNoThrow(try JSONSerialization.data(withJSONObject: body))
        XCTAssertNoThrow(try JSONSerialization.data(withJSONObject: ClaudeRequest.suggestBody(model: "m", system: "s", prompt: "p")))

        let done: [String: Any] = ["stop_reason": "tool_use", "content": [["type": "text", "text": "Handing in."],
            ["type": "tool_use", "id": "t1", "name": ClaudeRequest.submitResult, "input": ["summary": "x", "result_markdown": "y", "done": true]]]]
        guard case .tool(let name, let input) = ClaudeRequest.interpret(done) else { return XCTFail("expected the tool call") }
        XCTAssertEqual(name, ClaudeRequest.submitResult)
        XCTAssertTrue(HandoffResult.parse(input).done)

        let paused: [String: Any] = ["stop_reason": "pause_turn", "content": [["type": "server_tool_use", "id": "s1", "name": "web_search", "input": ["query": "q"]]]]
        guard case .paused(let content) = ClaudeRequest.interpret(paused) else { return XCTFail("expected a paused turn") }
        let next = ClaudeRequest.continued(body, assistantContent: content)
        XCTAssertEqual((next["messages"] as? [[String: Any]])?.map { $0["role"] as? String }, ["user", "assistant"])

        guard case .text(let text) = ClaudeRequest.interpret(["stop_reason": "end_turn", "content": [["type": "text", "text": "Just "], ["type": "text", "text": "text."]]]) else { return XCTFail("expected text") }
        XCTAssertEqual(text, "Just text.")
        guard case .empty = ClaudeRequest.interpret([:]) else { return XCTFail("expected nothing") }
        XCTAssertEqual(ClaudeRequest.errorMessage(["error": ["message": "bad key"]]), "bad key")
    }

    /// Recommended tasks: filed under the item the model names, never twice, never a task the outline already has.
    func testRecommendedTasksAreFiledOnceAndAcceptAddsThem() throws {
        let c = try makeContainer(); let s = Store(c.mainContext)
        let p = s.create(title: "Grant"); p.goal = "Win the grant"
        let a = s.create(title: "Write narrative", parentID: p.id)
        s.save()
        let outline = SuggestBrief.outline(store: s)
        XCTAssertTrue(outline.contains("[\(a.id.uuidString.prefix(8))] Write narrative"))
        XCTAssertTrue(outline.contains("goal: Win the grant"))
        let pid = String(a.id.uuidString.prefix(8))
        let items: [[String: Any]] = [
            ["parent_id": pid, "title": "Collect letters of support", "assignee": "human", "reason": "The narrative cites them."],
            ["parent_id": "[\(pid.lowercased())]", "title": "collect letters of support!", "assignee": "ai", "reason": "again"],
            ["parent_id": pid, "title": "Write Narrative", "assignee": "ai", "reason": "already there"],
            ["parent_id": "00000000", "title": "Nowhere", "assignee": "ai", "reason": "no such item"]]
        XCTAssertEqual(SuggestBrief.file(items, store: s), 1)
        let g = try XCTUnwrap(s.openSuggestions().first)
        XCTAssertEqual(s.suggestionParent(of: g), a.id)
        XCTAssertTrue(s.children(of: a.id).isEmpty, "nothing is added until it is kept")
        try s.accept(g)
        XCTAssertEqual(s.children(of: a.id).map(\.title), ["Collect letters of support"])
        XCTAssertEqual(s.children(of: a.id).first?.assignee, .human)
        XCTAssertEqual(SuggestBrief.file(items, store: s), 0, "kept or dismissed, it is not recommended again")
        XCTAssertEqual(SuggestBrief.parse("Here: [{\"title\": \"x\"}] ok").count, 1)
    }

    func testTagsAreDetected() throws {
        XCTAssertEqual(Tags.hashtags(in: "Call the #Funder about #q3-budget, then #done."), ["funder", "q3-budget", "done"])
        XCTAssertEqual(Tags.hashtags(in: "no tags here # alone"), [])
        XCTAssertEqual(Tags.hashtags(in: "#a#b"), ["a", "b"])
        let c = try makeContainer(); let s = Store(c.mainContext)
        let p = s.create(title: "P #client"); p.goal = "ship #Q3"
        let t = s.create(title: "Draft letter #urgent #write", parentID: p.id); t.notes = "see #legal"
        XCTAssertEqual(p.tags, ["client", "q3"])
        XCTAssertEqual(t.tags, ["urgent", "legal", "write"])
    }

    func testPeopleAreTagged() throws {
        XCTAssertEqual(Tags.people(in: "Ask @Keoni and @sam-r, cc @keoni."), ["keoni", "sam-r", "keoni"])
        XCTAssertEqual(Tags.people(in: "mail bob@example.com or @ nobody"), [], "an email address is not a person tag")
        XCTAssertEqual(Tags.people(in: "@ai drafts, @me signs, @both @none"), [], "holder words are not people")
        XCTAssertEqual(Tags.people(in: "@a, (@b) @c@d"), ["a", "b", "c"])
        XCTAssertEqual(Tags.label("call"), "#call"); XCTAssertEqual(Tags.label("@keoni"), "@keoni")
        XCTAssertEqual(Tags.tag(term: "#call"), "call"); XCTAssertEqual(Tags.tag(term: "@keoni"), "@keoni"); XCTAssertNil(Tags.tag(term: "keoni"))
        let c = try makeContainer(); let s = Store(c.mainContext)
        let p = s.create(title: "Campaign"); p.goal = "with @Malia"
        let t = s.create(title: "Call @Keoni #call", parentID: p.id); t.notes = "loop in @sam"
        let u = s.create(title: "Email keoni@example.com", parentID: p.id)
        XCTAssertEqual(p.tags, ["@malia"])
        XCTAssertEqual(t.tags, ["call", "@keoni", "@sam"])
        XCTAssertEqual(t.people, ["keoni", "sam"])
        XCTAssertEqual(u.tags, [])
        // Searched and filtered like any tag.
        let idx = SearchIndex(); idx.refresh(s.allNodes())
        XCTAssertEqual(idx.tags(t), ["call", "@keoni", "@sam"])
        XCTAssertTrue(idx.matches(t, terms: ["@keoni", "#call"]))
        XCTAssertFalse(idx.matches(t, terms: ["@malia"]))
        XCTAssertFalse(idx.matches(u, terms: ["@keoni"]), "the word alone is not the tag")
        XCTAssertTrue(idx.matches(u, terms: ["keoni"]))
        XCTAssertTrue(s.byTag().contains { $0.tag == "@keoni" && $0.tasks.contains { $0.0.id == t.id } })
        XCTAssertEqual(SavedView.terms(" @ @Keoni "), ["@keoni"])
        XCTAssertEqual(SavedView.suggestedName(search: "", filterLabel: nil, tag: "@keoni", zoomTitle: nil), "@keoni")
    }

    func testAttachments() throws {
        XCTAssertEqual(Attachment.normalizedURL(" example.com/page ")?.absoluteString, "https://example.com/page")
        XCTAssertEqual(Attachment.normalizedURL("http://www.capitol.hawaii.gov/x?y=1")?.absoluteString, "http://www.capitol.hawaii.gov/x?y=1")
        XCTAssertNil(Attachment.normalizedURL("not a link"))
        XCTAssertNil(Attachment.normalizedURL("localhost"))
        XCTAssertNil(Attachment.normalizedURL("ftp://example.com/file"))
        let c = try makeContainer(); let s = Store(c.mainContext)
        let p = s.create(title: "P"); let t = s.create(title: "t", parentID: p.id)
        XCTAssertNil(s.addLink("nope", to: t.id))
        let link = try XCTUnwrap(s.addLink("www.example.org/a", to: t.id))
        XCTAssertEqual(link.displayTitle, "example.org")
        s.addPhoto(Data([1, 2, 3]), to: t.id)
        s.save()
        XCTAssertEqual(s.attachments(for: t.id).map(\.kind), [.link, .photo])
        s.delete(p); s.save()   // deleting an item removes the attachments of everything under it
        XCTAssertTrue(s.attachments(for: t.id).isEmpty)
    }

    func testItemLinks() throws {
        let c = try makeContainer(); let s = Store(c.mainContext)
        let p = s.create(title: "P")
        let a = s.create(title: "a", parentID: p.id), b = s.create(title: "b", parentID: p.id), x = s.create(title: "x", parentID: p.id)
        XCTAssertNil(s.link(a.id, a.id))            // not to itself
        XCTAssertNil(s.link(a.id, UUID()))          // not to an item that does not exist
        let l = try XCTUnwrap(s.link(a.id, b.id))
        XCTAssertEqual(s.link(b.id, a.id)?.id, l.id)   // already linked, from either side: no second link
        s.link(x.id, a.id); s.save()
        XCTAssertEqual(s.linkedItems(of: a.id).map(\.title), ["b", "x"])
        XCTAssertEqual(s.linkedItems(of: b.id).map(\.title), ["a"])   // seen from both items
        XCTAssertTrue(s.attachments(for: a.id).isEmpty)                // links are not photos or web links
        s.unlink(b.id, a.id); s.save()
        XCTAssertEqual(s.linkedItems(of: a.id).map(\.title), ["x"])
        XCTAssertTrue(s.linkedItems(of: b.id).isEmpty)
        s.delete(x); s.save()   // deleting an item removes its links, whichever side made them
        XCTAssertTrue(s.itemLinks(of: a.id).isEmpty)
    }

    func testUndoAndPathJail() throws {
        let c = try makeContainer(); let s = Store(c.mainContext)
        let p = s.create(title: "P"); let t = s.create(title: "t", parentID: p.id, assignee: .ai)
        s.update(t, actor: .ai, detail: "draft") { $0.state = .review; $0.artifact = "x" }
        let a = try XCTUnwrap(s.activity(for: t.id).first)
        try s.applyUndo(a)
        XCTAssertEqual(t.state, .unset); XCTAssertNil(t.artifact)
        XCTAssertThrowsError(try AgentTools.safePathThrowing("../../etc/passwd"))
        XCTAssertThrowsError(try AgentTools.safePathThrowing("/tmp/x"))
        XCTAssertEqual(try AgentTools.safePathThrowing("notes/./a.md"), "notes/a.md")
    }

    func testListLinesBecomeItems() {
        XCTAssertEqual(ListText.item("- call the lab"), .init(indent: 0, title: "call the lab"))
        XCTAssertEqual(ListText.item("  2) [x] order film"), .init(indent: 2, title: "order film", done: true))
        XCTAssertNil(ListText.item("-5 degrees"))
        XCTAssertNil(ListText.item("3.5 hours"))
        XCTAssertNil(ListText.item("- "))
        // The line still being typed stays; finished list lines come out; other text stays.
        let live = ListText.extract(from: "thoughts\n- one\n* two\n- thr", includeLastLine: false)
        XCTAssertEqual(live.items.map(\.title), ["one", "two"])
        XCTAssertEqual(live.rest, "thoughts\n- thr")
        // Lines that were already in the notes are not taken.
        let kept = ListText.extract(from: "- old\n- new\n", includeLastLine: false, keeping: ["- old"])
        XCTAssertEqual(kept.items.map(\.title), ["new"])
        XCTAssertEqual(kept.rest, "- old\n")
    }

    func testLinksComeOutOfText() {
        let r = LinkText.extract(from: "Read https://example.org/a?b=1, then update README.md and www.example.com.")
        XCTAssertEqual(r.links, ["https://example.org/a?b=1", "www.example.com"])
        XCTAssertEqual(r.rest, "Read then update README.md and")
        XCTAssertEqual(LinkText.extract(from: "no links here").rest, "no links here")
    }

    func testImportTextNestsListsUnderLines() throws {
        let note = """
        Campaign plan
        # Goals
        How do we get there
        - knock doors
          - Kailua
          ◦ Kaneohe
        - [x] file papers
        ## Principles
        Listen first
        """
        let e = Importer.parse(text: note)
        XCTAssertEqual(e.map(\.title), ["Campaign plan", "Goals", "How do we get there", "knock doors", "Kailua", "Kaneohe", "file papers", "Principles", "Listen first"])
        XCTAssertEqual(e.map(\.depth), [0, 0, 1, 2, 3, 3, 2, 1, 2])
        XCTAssertTrue(e[6].done)

        let c = try makeContainer(); let s = Store(c.mainContext)
        let top = Importer.importNote("Trip\n- pack\n  - socks\n- book", under: nil, store: s)
        XCTAssertEqual(s.node(top)?.title, "Trip")
        let kids = s.children(of: top)
        XCTAssertEqual(kids.map(\.title), ["pack", "book"])
        XCTAssertEqual(s.children(of: kids[0].id).map(\.title), ["socks"])
    }

    func testExportRoundTrips() throws {
        let c = try makeContainer(); let s = Store(c.mainContext)
        let top = s.create(title: "Shoot")
        s.update(top) { $0.notes = "film, \"lights\"" }
        let a = s.create(title: "Buy film", parentID: top.id, due: Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 1)))
        s.update(a) { $0.state = .done; $0.notes = "400 speed" }
        _ = s.create(title: "Kodak", parentID: a.id)
        s.save()
        for viaCSV in [false, true] {
            let id = viaCSV
                ? Importer.insert(Importer.parse(csv: Exporter.csv(top.id, store: s)), title: "copy", under: nil, store: s)
                : Importer.importNote(Exporter.text(top.id, store: s), under: nil, store: s)
            // CSV rows include the exported item itself (depth 0), under the new "copy" item.
            let root = viaCSV ? s.children(of: id)[0] : s.node(id)!
            XCTAssertEqual(root.title, "Shoot")
            XCTAssertEqual(root.notes, "film, \"lights\"")
            let kid = s.children(of: root.id)[0]
            XCTAssertEqual(kid.title, "Buy film")
            XCTAssertEqual(kid.notes, "400 speed")
            XCTAssertEqual(kid.state, .done)
            XCTAssertEqual(kid.due, a.due)
            XCTAssertEqual(s.children(of: kid.id).map(\.title), ["Kodak"])
        }
    }

    func testOutlineFileRoundTripsAndReplaces() throws {
        let c = try makeContainer(); let s = Store(c.mainContext)
        let top = s.create(title: "Shoot")
        let due = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 1))
        let a = s.create(title: "Buy film", parentID: top.id, assignee: .ai, due: due)
        s.update(a) { $0.state = .review; $0.notes = "400 speed #errand"; $0.artifact = "Found three shops."; $0.collapsed = true }
        let a1 = s.create(title: "Kodak", parentID: a.id)
        let b = s.create(title: "Scout", parentID: top.id)
        s.update(b) { $0.deps = [a.id] }
        let other = s.create(title: "Taxes")
        s.addLink("example.com/film", to: a.id)
        s.addPhoto(Data([1, 2, 3]), to: a1.id)
        s.link(b.id, other.id)
        s.save()

        let file = OutlineFile.snapshot(s)
        XCTAssertEqual(file.items.map(\.title), ["Shoot", "Buy film", "Kodak", "Scout", "Taxes"])   // outline order
        let read = try OutlineFile.read(file.data())
        XCTAssertEqual(read, file)

        // Into a store that holds a different outline: that one goes, this one comes in as it was.
        let c2 = try makeContainer(); let s2 = Store(c2.mainContext)
        let gone = s2.create(title: "Old")
        s2.create(title: "Old child", parentID: gone.id)
        s2.addLink("example.com/old", to: gone.id)
        s2.save()
        XCTAssertEqual(read.load(into: s2), 5)
        XCTAssertEqual(s2.children(of: nil).map(\.title), ["Shoot", "Taxes"])
        XCTAssertEqual(s2.allNodes().count, 5)
        XCTAssertEqual(s2.children(of: top.id).map(\.title), ["Buy film", "Scout"])
        let a2 = try XCTUnwrap(s2.node(a.id))
        XCTAssertEqual(a2.state, .review)
        XCTAssertEqual(a2.assignee, .ai)
        XCTAssertEqual(a2.due, due)
        XCTAssertEqual(a2.notes, "400 speed #errand")
        XCTAssertEqual(a2.artifact, "Found three shops.")
        XCTAssertTrue(a2.collapsed)
        XCTAssertEqual(s2.children(of: a.id).map(\.title), ["Kodak"])
        XCTAssertEqual(s2.node(b.id)?.deps, [a.id])
        XCTAssertEqual(s2.attachments(for: a.id).map(\.urlString), ["https://example.com/film"])
        XCTAssertEqual(s2.attachments(for: a1.id).first?.data, Data([1, 2, 3]))
        XCTAssertEqual(s2.linkedItems(of: b.id).map(\.title), ["Taxes"])
        XCTAssertTrue(s2.attachments(for: gone.id).isEmpty)
        XCTAssertTrue(s2.recentActivity().isEmpty)
        // Saving what was loaded gives the same outline; loading it over itself changes nothing.
        XCTAssertEqual(OutlineFile.snapshot(s2).items, file.items)
        read.load(into: s2)
        XCTAssertEqual(OutlineFile.snapshot(s2).items, file.items)
        XCTAssertEqual(OutlineFile.snapshot(s2).attachments.count, 3)
    }

    func testOutlineFileReadsShortFilesAndRefusesOthers() throws {
        let c = try makeContainer(); let s = Store(c.mainContext)
        let p = UUID(), k = UUID()
        // Written by hand: titles and parents only. A parent that is missing or comes later leaves the item top-level.
        let json = """
        {"format": "schrodinger-outline", "items": [
          {"id": "\(p.uuidString)", "title": "Trip"},
          {"id": "\(k.uuidString)", "parentID": "\(p.uuidString)", "title": "Book flights", "state": "done"},
          {"parentID": "\(p.uuidString)", "title": "Pack"},
          {"parentID": "\(UUID().uuidString)", "title": "Stray"}
        ]}
        """
        let file = try OutlineFile.read(Data(json.utf8))
        XCTAssertEqual(file.load(into: s), 4)
        XCTAssertEqual(s.children(of: nil).map(\.title), ["Trip", "Stray"])
        XCTAssertEqual(s.children(of: p).map(\.title), ["Book flights", "Pack"])
        XCTAssertEqual(s.node(k)?.state, .done)

        XCTAssertThrowsError(try OutlineFile.read(Data("{\"items\": []}".utf8)))
        XCTAssertThrowsError(try OutlineFile.read(Data("Title,Notes\nA,B\n".utf8)))
        XCTAssertThrowsError(try OutlineFile.read(Data("{\"format\": \"schrodinger-outline\", \"version\": 99, \"items\": []}".utf8))) {
            XCTAssertEqual($0.localizedDescription, OutlineFile.Failure.newer.localizedDescription)
        }
    }

    func testModesBecomeTags() throws {
        let c = try makeContainer(); let s = Store(c.mainContext)
        let p = s.create(title: "P")
        let a = s.create(title: "Call the lab", parentID: p.id); a.modeRaw = "call"
        let b = s.create(title: "Write it", parentID: p.id); b.notes = "draft"; b.modeRaw = "write"
        s.save()
        s.migrateModesToTags()
        XCTAssertEqual(a.notes, "#call"); XCTAssertEqual(a.modeRaw, "")
        XCTAssertEqual(b.notes, "draft\n#write")
        XCTAssertEqual(a.tags, ["call"])
    }

    func testImportCSV() {
        let csv = "Title,Notes,Due,Done,Parent\nShoot,\"film, lights\",2026-12-01,,\nBuy film,\"say \"\"400\"\"\",,yes,Shoot\n"
        let e = Importer.parse(csv: csv)
        XCTAssertEqual(e.map(\.title), ["Shoot", "Buy film"])
        XCTAssertEqual(e.map(\.depth), [0, 1])
        XCTAssertEqual(e[0].notes, "film, lights")
        XCTAssertEqual(e[1].notes, "say \"400\"")
        XCTAssertNotNil(e[0].due)
        XCTAssertTrue(e[1].done)
        // No header: first column title, second notes.
        XCTAssertEqual(Importer.parse(csv: "a,x\nb,y").map(\.notes), ["x", "y"])
    }

    func testItemAdvisorFilesSuggestionsAndAcceptApplies() async throws {
        let c = try makeContainer(); let s = Store(c.mainContext)
        let p = s.create(title: "P")
        let t = s.create(title: "Book the studio and order film", parentID: p.id, assignee: .human)
        let split2 = #"[{"type":"decompose","summary":"This reads as 2 steps. Split it?","payload":{"subtasks":[{"title":"Book the studio"},{"title":"order film"}]}}]"#
        let added = try await ItemAdvisor.advise(nodeID: t.id, container: c, provider: TestProvider(reply: split2))
        XCTAssertGreaterThan(added, 0)
        let split = try XCTUnwrap(s.inbox().first { $0.type == .decompose && $0.nodeID == t.id })
        try s.accept(split)
        XCTAssertEqual(s.children(of: t.id).map(\.title), ["Book the studio", "order film"])
        // Asking again raises nothing that was already raised.
        let again = try await ItemAdvisor.advise(nodeID: t.id, container: c, provider: TestProvider(reply: split2))
        XCTAssertEqual(again, 0)
        // Model output is checked before it is filed; accepting applies it.
        let (type, summary, payload) = try XCTUnwrap(ItemAdvisor.validated(["type": "retitle", "summary": "Clearer", "payload": ["title": "Book studio"]], for: t))
        let r = try XCTUnwrap(s.propose(projectID: p.id, nodeID: t.id, type: type, summary: summary, payload: payload))
        try s.accept(r)
        XCTAssertEqual(t.title, "Book studio")
        XCTAssertNil(ItemAdvisor.validated(["type": "retitle", "summary": "Same", "payload": ["title": "Book studio"]], for: t))
        let note = try XCTUnwrap(s.propose(projectID: p.id, nodeID: t.id, type: .note, summary: "Add", payload: ["text": "Done = confirmed booking"]))
        try s.accept(note)
        XCTAssertEqual(t.notes, "Done = confirmed booking")
    }

    func testSavedViewsSaveReplaceRenameDelete() throws {
        let c = try makeContainer(); let s = Store(c.mainContext)
        let p = s.create(title: "P")
        XCTAssertTrue(s.savedViews().isEmpty)
        XCTAssertNil(s.saveView(name: "  ", search: "x", filter: "all", tag: nil, zoomID: nil))
        let calls = try XCTUnwrap(s.saveView(name: "Calls", search: " #call  bob ", filter: "mine", tag: nil, zoomID: p.id))
        let week = try XCTUnwrap(s.saveView(name: "Week", search: "", filter: "week", tag: "errand", zoomID: nil))
        s.save()
        XCTAssertEqual(s.savedViews().map(\.name), ["Calls", "Week"])
        XCTAssertEqual(s.savedViews()[0], SavedView(id: calls.id, name: "Calls", search: "#call  bob", filter: "mine", zoomID: p.id, position: 0))
        // Same name, any case: replaced in place.
        let again = try XCTUnwrap(s.saveView(name: "calls", search: "alice", filter: "all", tag: nil, zoomID: nil))
        s.save()
        XCTAssertEqual(again.id, calls.id)
        XCTAssertEqual(s.savedViews().map(\.name), ["calls", "Week"])
        XCTAssertEqual(s.savedViews()[0].search, "alice")
        XCTAssertNil(s.savedViews()[0].zoomID)
        // Rename: not to blank, not to a name in use.
        XCTAssertFalse(s.renameView(week.id, to: "CALLS"))
        XCTAssertFalse(s.renameView(week.id, to: " "))
        XCTAssertTrue(s.renameView(week.id, to: "This week"))
        s.save()
        XCTAssertEqual(s.savedViews().map(\.name), ["calls", "This week"])
        s.deleteView(calls.id); s.save()
        XCTAssertEqual(s.savedViews().map(\.id), [week.id])
        // Saved views are not project files, and project files are not saved views.
        s.writeFile(p.id, "views/notes.json", "{}"); s.save()
        XCTAssertEqual(s.savedViews().count, 1)
        XCTAssertEqual(s.files(for: p.id).count, 1)
    }

    func testSavedViewMatchingNamingAndDecoding() throws {
        let z = UUID()
        let v = SavedView(name: "V", search: "Bob  #Call", filter: "mine", tag: "x", zoomID: z)
        XCTAssertTrue(v.matches(search: " bob #call ", filter: "mine", tag: "x", zoomID: z))
        XCTAssertFalse(v.matches(search: "bob", filter: "mine", tag: "x", zoomID: z))
        XCTAssertFalse(v.matches(search: "bob #call", filter: "all", tag: "x", zoomID: z))
        XCTAssertFalse(v.matches(search: "bob #call", filter: "mine", tag: "x", zoomID: nil))
        XCTAssertTrue(SavedView.isPlain(search: " # ", filter: "all", tag: nil, zoomID: nil))
        XCTAssertFalse(SavedView.isPlain(search: "", filter: "all", tag: nil, zoomID: z))
        // A view with a search or filter covers the whole outline; one with neither is a place to go to.
        XCTAssertTrue(v.isLimited)
        XCTAssertTrue(SavedView(name: "V", tag: "x").isLimited)
        XCTAssertFalse(SavedView(name: "V", search: " ", zoomID: z).isLimited)
        XCTAssertEqual(SavedView.suggestedName(search: " bob  #call ", filterLabel: "Mine", tag: "x", zoomTitle: "Campaign"), "Campaign \u{00B7} Mine \u{00B7} #x \u{00B7} bob #call")
        XCTAssertEqual(SavedView.suggestedName(search: "", filterLabel: nil, tag: nil, zoomTitle: nil), "")
        XCTAssertEqual(SavedView(json: v.json), v)
        // Keys missing from an older or newer build's record take defaults.
        let partial = try XCTUnwrap(SavedView(json: "{\"name\":\"N\",\"search\":\"q\"}"))
        XCTAssertEqual(partial.filter, "all")
        XCTAssertNil(partial.zoomID)
        XCTAssertNil(SavedView(json: "not json"))
    }

    /// The one nav (bottom right): put away with the bar (never while a search is on); the upward swipe test that,
    /// turned over, puts the bar away.
    func testNavHidingAndTheUpwardSwipe() {
        XCTAssertTrue(OutlineView.showsNav(hidden: false, searching: false))
        XCTAssertFalse(OutlineView.showsNav(hidden: true, searching: false))
        XCTAssertTrue(OutlineView.showsNav(hidden: true, searching: true))
        // The nav column goes in a system strip down the right edge only where the strip can hold it.
        XCTAssertFalse(OutlineView.hasSideStrip(0))
        XCTAssertFalse(OutlineView.hasSideStrip(20))
        XCTAssertTrue(OutlineView.hasSideStrip(56))
        // Outline/Console is one coin: the outline's side out at rest, the grid's once it has turned past its edge.
        XCTAssertFalse(FlipFace.isBack(0))
        XCTAssertFalse(FlipFace.isBack(89))
        XCTAssertTrue(FlipFace.isBack(91))
        XCTAssertTrue(FlipFace.isBack(180))
        // The calendar's button asks for action for what is due today, at any hour, or overdue; not for tomorrow.
        let cal = Calendar.current, noon = cal.date(bySettingHour: 12, minute: 0, second: 0, of: Date())!
        let days = [-1, 0, 1].map { cal.date(byAdding: .day, value: $0, to: noon)! }
        XCTAssertEqual(OutlineView.dueByToday(days, now: noon), 2)
        XCTAssertEqual(OutlineView.dueByToday([cal.date(byAdding: .hour, value: 6, to: noon)!], now: noon), 1)
        XCTAssertEqual(OutlineView.dueByToday([days[2]], now: noon), 0)
        // The arrow round each side stays inside the button and leaves the middle to the glyph.
        let button = CGRect(x: 0, y: 0, width: 36, height: 36)
        let arrow = RimArrow().path(in: button)
        XCTAssertTrue(button.contains(arrow.boundingRect))
        XCTAssertFalse(arrow.contains(CGPoint(x: 18, y: 18)))
        // It is whole: solid along the middle of the line from just before its end to well into the head.
        for step in stride(from: -6.0, through: 12.0, by: 1) {
            let a = (RimArrow.end + step) * .pi / 180, r = RimArrow().radius(in: button)
            XCTAssertTrue(arrow.contains(CGPoint(x: 18 + r * CGFloat(cos(a)), y: 18 + r * CGFloat(sin(a)))), "gap \(step) degrees from the line's end")
        }
        XCTAssertEqual(DisplayMode.allCases.map(\.label), ["Outline", "Console"])
        XCTAssertTrue(OutlineView.isBarDismissSwipe(dx: 4, dy: -40))
        XCTAssertFalse(OutlineView.isBarDismissSwipe(dx: 0, dy: -10), "too short")
        XCTAssertFalse(OutlineView.isBarDismissSwipe(dx: -80, dy: -30), "sideways")
        XCTAssertFalse(OutlineView.isBarDismissSwipe(dx: 0, dy: 40), "downward")
    }

    /// The row along the bottom is put away by a clear downward swipe, the top bar's swipe turned over.
    func testBottomBarSwipeThatDismissesIt() {
        XCTAssertTrue(OutlineView.isBottomBarDismissSwipe(dx: 4, dy: 40))
        XCTAssertFalse(OutlineView.isBottomBarDismissSwipe(dx: 0, dy: 10), "too short")
        XCTAssertFalse(OutlineView.isBottomBarDismissSwipe(dx: 80, dy: 30), "sideways")
        XCTAssertFalse(OutlineView.isBottomBarDismissSwipe(dx: 0, dy: -40), "upward")
    }

    /// The bottom bar's two ridges are always there: slim once the bar is put away, a taller target on top of it.
    func testBottomBarGripIsAnEasyTargetWhileTheBarShows() {
        XCTAssertGreaterThan(BottomBarGrip.height(hidden: true), 0)
        XCTAssertGreaterThanOrEqual(BottomBarGrip.height(hidden: false), 28)
        XCTAssertGreaterThan(BottomBarGrip.height(hidden: false), BottomBarGrip.height(hidden: true))
    }

    /// An item is removed when the keyboard leaves it only if nothing was typed in it: notes typed but not yet
    /// saved keep it.
    func testAnItemWithOnlyUnsavedNotesIsNotEmpty() {
        XCTAssertTrue(OutlineView.nothingTyped(title: "  ", note: "\n", storedNote: ""))
        XCTAssertFalse(OutlineView.nothingTyped(title: "", note: "call back Tuesday", storedNote: ""))
        XCTAssertFalse(OutlineView.nothingTyped(title: "", note: "", storedNote: "kept"))
        XCTAssertFalse(OutlineView.nothingTyped(title: "Call", note: "", storedNote: ""))
    }

    /// How the top bar moves under a finger: it lifts and fades with an upward drag (never down), and the grip
    /// stretches with a downward pull, up to a limit.
    func testTopBarFollowsTheFinger() {
        XCTAssertEqual(TopBarMotion.offset(pull: 0), 0)
        XCTAssertEqual(TopBarMotion.offset(pull: 30), 0, "a downward drag does not move the bar")
        XCTAssertEqual(TopBarMotion.offset(pull: -20), -20)
        XCTAssertEqual(TopBarMotion.offset(pull: -100), -70, "past 40 points it trails the finger")
        XCTAssertEqual(TopBarMotion.opacity(pull: 0), 1)
        XCTAssertEqual(TopBarMotion.opacity(pull: 50), 1)
        XCTAssertEqual(TopBarMotion.opacity(pull: -100), 0.35, accuracy: 0.001)
        XCTAssertEqual(TopBarMotion.opacity(pull: -500), 0.35, accuracy: 0.001)
        XCTAssertEqual(TopBarMotion.stretch(pull: -10), 0)
        XCTAssertEqual(TopBarMotion.stretch(pull: 24), 0.5)
        XCTAssertEqual(TopBarMotion.stretch(pull: 200), 1)
    }

    /// Saved schemes of earlier versions give a palette; Custom stays Custom.
    func testOldSchemesGiveAPalette() {
        for old in [nil, "retro70s", "lcars", "console", "neon", "trending"] { XCTAssertEqual(PaletteKind(stored: old), .trending) }
        XCTAssertEqual(PaletteKind(stored: "custom"), .custom)
    }

    /// A palette brings its page color and a fixed light or dark appearance, and siblings differ; custom colors have
    /// neither, and are one per level.
    func testTrendingPaletteSetsPageAndVariesSiblings() {
        let look = Appearance.shared
        let (palette, rotation) = (look.palette, look.rotation)
        defer { look.restore(palette: palette, rotation: rotation) }
        func hex(_ c: Color) -> String { let r = c.resolve(in: EnvironmentValues()); return "\(r.red),\(r.green),\(r.blue)" }
        for s in TrendingPalettes.all {
            look.choose(s)
            XCTAssertEqual(look.suite, s)
            XCTAssertEqual(look.colorScheme, s.dark ? .dark : .light, s.name)
            XCTAssertNotNil(Color.canvasOverride, s.name)
            let tone = { (d: Int, n: Int) in hex(look.itemColor(depth: d, state: .todo, assignee: .human, sibling: n)) }
            XCTAssertNotEqual(tone(1, 0), tone(1, 1), s.name)
            XCTAssertNotEqual(tone(0, 0), tone(1, 0), "\(s.name): a first child differs from its parent")
        }
        look.palette = .custom
        XCTAssertNil(look.colorScheme)
        XCTAssertNil(Color.canvasOverride)
        XCTAssertEqual(hex(look.itemColor(depth: 1, state: .todo, assignee: .human, sibling: 0)),
                       hex(look.itemColor(depth: 1, state: .todo, assignee: .human, sibling: 1)))
    }

    /// With rotation on, the next day shows another of that day's palettes; off, the one showing is held.
    func testAppMovesToTheDaysPalette() {
        let look = Appearance.shared
        let (palette, rotation) = (look.palette, look.rotation)
        defer { look.restore(palette: palette, rotation: rotation) }
        let now = Date(), tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: now)!
        look.refreshDay(now)
        look.rotates = true
        let mine = WebPalettes.suite(["112233", "CC3344", "33AA66", "EECC44", "4488EE"])
        look.choose(mine)
        let today = look.newPalettes
        look.refreshDay(now)
        XCTAssertEqual(look.suite, mine, "the same day keeps the choice")
        look.refreshDay(tomorrow)
        XCTAssertNotEqual(look.suite, mine)
        XCTAssertTrue(look.palettes.contains { $0 == look.suite })
        XCTAssertEqual(look.newPalettes.count, 5)
        XCTAssertTrue(Set(look.newPalettes.map(\.id)).isDisjoint(with: today.map(\.id)))
        look.rotates = false
        look.choose(mine)
        look.refreshDay(now)
        XCTAssertEqual(look.suite, mine)
    }

    /// The options are the day's five and the hearted ones; a heart taken back lets the palette go.
    func testHeartedPalettesStayOnOffer() {
        let look = Appearance.shared
        let mine = WebPalettes.suite(["112233", "CC3344", "33AA66", "EECC44", "4488EE"])
        let before = look.keptPalettes.count
        XCTAssertFalse(look.isHearted(mine))
        look.toggleHeart(mine)
        XCTAssertEqual(look.keptPalettes.first, mine)
        // Custom colors, chosen or copied from a palette, leave the hearts alone, also as stored.
        let (palette, rotation, contexts, modes, selected) = (look.palette, look.rotation, look.customContexts, look.customModes, look.customSelected)
        defer { look.restore(palette: palette, rotation: rotation); look.customContexts = contexts; look.customModes = modes; look.customSelected = selected }
        look.palette = .custom
        look.copyToCustom(mine)
        XCTAssertTrue(look.isHearted(mine))
        XCTAssertTrue(look.palettes.contains(mine))
        let kept = UserDefaults.standard.data(forKey: "heartedPalettes").flatMap { try? JSONDecoder().decode([ColorSuite].self, from: $0) }
        XCTAssertEqual(kept?.first, mine)
        XCTAssertEqual(look.palettes.count, 5 + before + 1)
        look.toggleHeart(mine)
        XCTAssertFalse(look.isHearted(mine))
        XCTAssertEqual(look.palettes.count, 5 + before)
        // Hearting one of the day's five does not list it twice.
        let new = look.newPalettes[0], had = look.isHearted(new)
        look.toggleHeart(new)
        XCTAssertEqual(Set(look.palettes.map(\.id)).count, look.palettes.count)
        look.toggleHeart(new)
        XCTAssertEqual(look.isHearted(new), had)
    }

    /// The Console display mode shows the outline as a grid, except while searching, filtering, in History or
    /// xylophone mode; List never does. The grid depends on the mode only, never on the color scheme.
    /// A tile's count is two digits, or dots for an item with nothing under it.
    func testConsoleOutlineIsAGrid() {
        XCTAssertTrue(OutlineView.usesGrid(mode: .console, searching: false, filtering: false, history: false, harp: false))
        XCTAssertFalse(OutlineView.usesGrid(mode: .console, searching: true, filtering: false, history: false, harp: false))
        XCTAssertFalse(OutlineView.usesGrid(mode: .console, searching: false, filtering: true, history: false, harp: false))
        XCTAssertFalse(OutlineView.usesGrid(mode: .console, searching: false, filtering: false, history: true, harp: false))
        XCTAssertFalse(OutlineView.usesGrid(mode: .console, searching: false, filtering: false, history: false, harp: true))
        XCTAssertFalse(OutlineView.usesGrid(mode: .list, searching: false, filtering: false, history: false, harp: false))
        XCTAssertEqual(ConsoleTile.countLabel(3), "03")
        XCTAssertEqual(ConsoleTile.countLabel(120), "120")
        XCTAssertEqual(ConsoleTile.countLabel(0), "\u{00B7}\u{00B7}")
    }

    /// Display mode and colors are separate: choosing colors never changes the mode, and the reverse. Someone who had
    /// the Console colors before the split starts in Console mode; a stored mode always wins.
    func testDisplayModeIsSeparateFromColors() {
        let look = Appearance.shared
        let (palette, rotation, mode) = (look.palette, look.rotation, look.displayMode)
        defer { look.restore(palette: palette, rotation: rotation); look.displayMode = mode }
        look.displayMode = .list
        look.choose(TrendingPalettes.all[1])
        XCTAssertEqual(look.displayMode, .list)
        look.displayMode = .console
        look.choose(TrendingPalettes.all[0])
        XCTAssertEqual(look.displayMode, .console)
        XCTAssertEqual(look.suite, TrendingPalettes.all[0])
        XCTAssertEqual(UserDefaults.standard.string(forKey: "displayMode"), "console")
        XCTAssertEqual(DisplayMode.initial(stored: nil, storedPalette: "console"), .console)
        XCTAssertEqual(DisplayMode.initial(stored: nil, storedPalette: "reef"), .list)
        XCTAssertEqual(DisplayMode.initial(stored: "list", storedPalette: "console"), .list)
        XCTAssertEqual(DisplayMode.initial(stored: "console", storedPalette: "mono"), .console)
        XCTAssertEqual(DisplayMode.initial(stored: "bogus", storedPalette: nil), .list)
    }

    /// Console's Move controls: earlier and later among siblings, out a level (just after the parent), into the
    /// sibling before (as its last child); each refused where it can't go. Move To puts an item last under another,
    /// or at the top level, and never under itself or an item under it.
    func testConsoleMoveSteps() throws {
        let c = try makeContainer(); let s = Store(c.mainContext)
        let p = s.create(title: "P")
        let q = s.create(title: "Q")
        let a = s.create(title: "A", parentID: p.id)
        let b = s.create(title: "B", parentID: p.id)
        let cc = s.create(title: "C", parentID: p.id)
        let a1 = s.create(title: "A1", parentID: a.id)
        func titles(_ id: UUID?) -> [String] { s.children(of: id).map(\.title) }

        XCTAssertFalse(s.step(a, .earlier), "first item has nothing before it")
        XCTAssertFalse(s.step(a, .into), "first item has no item before it to go into")
        XCTAssertFalse(s.step(cc, .later), "last item has nothing after it")
        XCTAssertFalse(s.step(p, .out), "top-level item has no level to go out to")

        XCTAssertTrue(s.step(b, .earlier)); XCTAssertEqual(titles(p.id), ["B", "A", "C"])
        XCTAssertTrue(s.step(b, .later)); XCTAssertEqual(titles(p.id), ["A", "B", "C"])
        XCTAssertTrue(s.step(cc, .into)); XCTAssertEqual(titles(p.id), ["A", "B"]); XCTAssertEqual(titles(b.id), ["C"])
        XCTAssertTrue(s.step(b, .into)); XCTAssertEqual(titles(a.id), ["A1", "B"])
        XCTAssertTrue(s.step(b, .out)); XCTAssertEqual(titles(p.id), ["A", "B"]); XCTAssertEqual(titles(a.id), ["A1"])
        XCTAssertTrue(s.step(a1, .out)); XCTAssertEqual(titles(p.id), ["A", "A1", "B"])
        XCTAssertTrue(s.step(a, .out)); XCTAssertEqual(titles(nil), ["P", "A", "Q"])

        XCTAssertTrue(s.moveToEnd(a, under: q.id)); XCTAssertEqual(titles(q.id), ["A"]); XCTAssertEqual(titles(nil), ["P", "Q"])
        XCTAssertTrue(s.moveToEnd(b, under: nil)); XCTAssertEqual(titles(nil), ["P", "Q", "B"])
        XCTAssertFalse(s.moveToEnd(b, under: b.id))
        XCTAssertFalse(s.moveToEnd(b, under: cc.id), "C is under B")
        XCTAssertEqual(titles(b.id), ["C"])
    }

    /// A swipe in from the left edge goes up a level when it is far or quick enough and level.
    func testEdgeSwipeUp() {
        XCTAssertTrue(OutlineView.isEdgeSwipeUp(dx: 100, dy: 10, vx: 50), "far, slow")
        XCTAssertTrue(OutlineView.isEdgeSwipeUp(dx: 40, dy: 5, vx: 600), "short, quick")
        XCTAssertFalse(OutlineView.isEdgeSwipeUp(dx: 40, dy: 5, vx: 100), "short, slow")
        XCTAssertFalse(OutlineView.isEdgeSwipeUp(dx: 100, dy: 90, vx: 600), "too steep")
        XCTAssertFalse(OutlineView.isEdgeSwipeUp(dx: 0, dy: 0, vx: 0), "cancelled")
    }

    /// Mac trackpad: a two-finger swipe left, long and level, goes up a level once per gesture; right, short, steep or
    /// a new gesture after the end behave as they should.
    func testTrackpadSwipeLeftGoesUpOnce() {
        var t = TrackpadSwipeTracker()
        XCTAssertFalse(t.feed(.began, dx: -20, dy: 1))
        XCTAssertFalse(t.feed(.changed, dx: -40, dy: 2))
        XCTAssertTrue(t.feed(.changed, dx: -40, dy: 0), "past the distance, level")
        XCTAssertFalse(t.feed(.changed, dx: -100, dy: 0), "only once per gesture")
        XCTAssertFalse(t.feed(.ended, dx: 0, dy: 0))
        XCTAssertFalse(t.feed(.began, dx: 50, dy: 0))
        XCTAssertFalse(t.feed(.changed, dx: 100, dy: 0), "rightward")
        XCTAssertFalse(t.feed(.ended, dx: 0, dy: 0))
        XCTAssertFalse(t.feed(.began, dx: -60, dy: -60))
        XCTAssertFalse(t.feed(.changed, dx: -60, dy: -60), "too steep: a scroll")
        XCTAssertFalse(t.feed(.ended, dx: 0, dy: 0))
        XCTAssertTrue(t.feed(.began, dx: -95, dy: 10), "a new gesture can fire again")
        XCTAssertTrue(TrackpadSwipeTracker.isUp(dx: -91, dy: 0))
        XCTAssertFalse(TrackpadSwipeTracker.isUp(dx: -80, dy: 0), "short")
    }

    /// Up-a-level swipe (leftward): quick and level anywhere; slow but long only where slow swipes count (the grid).
    /// It goes up one level, to the zoomed item's parent.
    func testBackSwipeGoesBackOneLevel() {
        XCTAssertTrue(OutlineView.isBackSwipe(dx: -80, dy: 5, vx: -600))
        XCTAssertFalse(OutlineView.isBackSwipe(dx: -80, dy: 5, vx: -100), "slow, in the list: an outdent pull, not up")
        XCTAssertFalse(OutlineView.isBackSwipe(dx: -150, dy: 5, vx: -50))
        XCTAssertTrue(OutlineView.isBackSwipe(dx: -150, dy: 5, vx: -50, allowSlow: true))
        XCTAssertFalse(OutlineView.isBackSwipe(dx: -90, dy: 5, vx: -50, allowSlow: true), "slow and short")
        XCTAssertFalse(OutlineView.isBackSwipe(dx: -150, dy: 120, vx: -900, allowSlow: true), "too steep")
        XCTAssertFalse(OutlineView.isBackSwipe(dx: 150, dy: 0, vx: 900, allowSlow: true), "rightward")
        XCTAssertFalse(OutlineView.isBackSwipe(dx: 80, dy: 5, vx: 600), "rightward, quick")
        let parent = UUID()
        XCTAssertEqual(OutlineView.backTarget(zoomedParent: parent), parent)
        XCTAssertNil(OutlineView.backTarget(zoomedParent: nil))
    }

    /// Grid tiles are sized by the items under them (1 to 3 cells across, area growing with the count), and packed
    /// in order into the first free spot, so small tiles fill the gaps beside big ones.
    func testGridTilesAreSizedByChildCountAndPacked() {
        XCTAssertEqual(TileMosaic.span(count: 0, maxCount: 10, columns: 4), 1)
        XCTAssertEqual(TileMosaic.span(count: 10, maxCount: 10, columns: 4), 3)
        XCTAssertEqual(TileMosaic.span(count: 3, maxCount: 12, columns: 4), 2)   // sqrt(0.25) = 0.5 of the way
        XCTAssertEqual(TileMosaic.span(count: 1, maxCount: 100, columns: 4), 1)
        XCTAssertEqual(TileMosaic.span(count: 5, maxCount: 0, columns: 4), 1)
        XCTAssertEqual(TileMosaic.span(count: 10, maxCount: 10, columns: 2), 2, "never wider than the grid")
        XCTAssertEqual(TileMosaic.span(count: 10, maxCount: 10, columns: 1), 1)
        // A 3-wide tile, then small ones: the first small one fills the gap to its right, the next rows after.
        let places = TileMosaic.place(spans: [3, 1, 1, 1, 1, 2], columns: 4)
        XCTAssertEqual(places.map(\.column), [0, 3, 3, 3, 0, 1])
        XCTAssertEqual(places.map(\.row), [0, 0, 1, 2, 3, 3])
        // Wider than the grid: clamped.
        XCTAssertEqual(TileMosaic.place(spans: [5], columns: 2).first?.column, 0)
        XCTAssertEqual(TileMosaic.columns(width: 300, minCell: 140, spacing: 8), 2)
        XCTAssertEqual(TileMosaic.columns(width: 100, minCell: 140, spacing: 8), 1)
    }

    /// The top page's tiles use the whole width and the whole height, whatever the screen, and scroll rather than get
    /// lower than they need.
    func testMosaicFillsThePlace() {
        let levels: [[Int]] = [[1], [1, 1, 1], [1, 1, 1, 1, 1], [1, 1, 1, 1, 1, 1], [1, 1, 3, 1, 2, 1, 1], [3, 1, 1], Array(repeating: 1, count: 23)]
        for spans in levels { for size in [CGSize(width: 292, height: 560), CGSize(width: 350, height: 640), CGSize(width: 1024, height: 700), CGSize(width: 1860, height: 1010)] {
            let plan = TileMosaic.plan(spans: spans, width: size.width, filling: size.height)
            XCTAssertEqual(plan.rects.count, spans.count)
            XCTAssertGreaterThanOrEqual(plan.height, size.height - 0.01)
            let all = plan.rects.reduce(CGRect.null) { $0.union($1) }
            XCTAssertEqual(all.width, size.width, accuracy: 0.01, "\(spans) \(size)")
            XCTAssertEqual(all.height, plan.height, accuracy: 0.01, "\(spans) \(size)")
            for r in plan.rects {
                XCTAssertGreaterThanOrEqual(r.height, TileMosaic.minRow - 0.01)
                XCTAssertGreaterThanOrEqual(r.width, TileMosaic.minCell - 0.01)
            }
            for i in plan.rects.indices { for j in plan.rects.indices where i < j { XCTAssertFalse(plan.rects[i].insetBy(dx: 0.1, dy: 0.1).intersects(plan.rects[j])) } }
        } }
        // Six tiles: three across on a wide window, two on a phone. A last row with one tile is that tile's.
        XCTAssertEqual(TileMosaic.plan(spans: [1, 1, 1, 1, 1, 1], width: 1860, filling: 1010).columns, 3)
        XCTAssertEqual(TileMosaic.plan(spans: [1, 1, 1, 1, 1, 1], width: 350, filling: 640).columns, 2)
        XCTAssertEqual(TileMosaic.filled(spans: [1, 1, 1, 1, 1], columns: 3).last, TileMosaic.Cell(column: 1, row: 1, across: 2, down: 1))
        // With no place to fill, still the whole width.
        XCTAssertEqual(TileMosaic.plan(spans: [1, 1, 1, 1, 1, 1], width: 1860, filling: nil).rects.map(\.maxX).max()!, 1860, accuracy: 0.01)
        XCTAssertLessThan(TileMosaic.plan(spans: [1, 1, 1, 1, 1, 1], width: 1860, filling: nil).height, 700)
        XCTAssertEqual(TileMosaic.plan(spans: [], width: 350, filling: 600), TileMosaic.Plan())
    }

    /// Zooming into an item bounces in the list, but not in the grid; zooming out never bounces.
    func testGridZoomHasNoBounce() {
        XCTAssertTrue(OutlineView.zoomBounces(inward: true, grid: false))
        XCTAssertFalse(OutlineView.zoomBounces(inward: true, grid: true))
        XCTAssertFalse(OutlineView.zoomBounces(inward: false, grid: false))
        XCTAssertFalse(OutlineView.zoomBounces(inward: false, grid: true))
    }

    /// Back and Forward through zooms, as in a browser: a new zoom after Back drops what was ahead, and deleted
    /// items are skipped.
    func testZoomHistoryBackAndForward() {
        let a = UUID(), b = UUID(), c = UUID()
        var h = ZoomHistory()
        XCTAssertFalse(h.canGoBack)
        h.visit(from: nil, to: a); h.visit(from: a, to: b); h.visit(from: b, to: b)   // the last is no move
        XCTAssertEqual(h.back, [nil, a])
        let all: (UUID) -> Bool = { _ in true }
        XCTAssertEqual(h.goBack(from: b, exists: all), .some(a))
        XCTAssertEqual(h.forward, [b])
        XCTAssertEqual(h.goForward(from: a, exists: all), .some(b))
        XCTAssertFalse(h.canGoForward)
        XCTAssertEqual(h.goBack(from: b, exists: all), .some(a))
        h.visit(from: a, to: c)
        XCTAssertFalse(h.canGoForward, "a new zoom drops what was ahead")
        XCTAssertEqual(h.goBack(from: c, exists: { $0 != a }), .some(nil), "a deleted item is skipped")
        XCTAssertEqual(h.goBack(from: nil, exists: all), UUID??.none)
        var long = ZoomHistory()
        for _ in 0..<150 { long.visit(from: UUID(), to: UUID()) }
        XCTAssertEqual(long.back.count, ZoomHistory.limit)
    }

    /// The tessellation fills its rectangle with no gaps or overlaps, keeps the order, and gives each tile an area in
    /// proportion to its weight.
    func testTessellationFillsTheSpaceInProportion() {
        let rect = CGRect(x: 0, y: 0, width: 360, height: 900)
        let weights: [Double] = [5, 1, 3, 1, 1, 8, 1]
        let rects = Treemap.layout(weights, in: rect)
        XCTAssertEqual(rects.count, weights.count)
        let total = weights.reduce(0, +)
        for (r, w) in zip(rects, weights) {
            XCTAssertTrue(rect.insetBy(dx: -0.5, dy: -0.5).contains(r), "inside: \(r)")
            XCTAssertEqual(Double(r.width * r.height), w / total * Double(rect.width * rect.height), accuracy: 1)
        }
        for i in rects.indices { for j in rects.indices where j > i {
            let overlap = rects[i].intersection(rects[j])
            XCTAssertTrue(overlap.isNull || overlap.width * overlap.height < 0.5, "\(i) and \(j) overlap")
        } }
        XCTAssertEqual(Treemap.weight(count: 0), 1)
        XCTAssertEqual(Treemap.weight(count: 4), 5)
        XCTAssertEqual(Treemap.layout([], in: rect), [])
    }

    /// Rectangle and Tessellation are one shape now; either saved choice is read as Rectangle.
    func testSavedTileShape() {
        XCTAssertEqual(ConsoleTileShape.allCases, [.rounded, .rectangle])
        XCTAssertEqual(ConsoleTileShape(saved: "tessellation"), .rectangle)
        XCTAssertEqual(ConsoleTileShape(saved: "rectangle"), .rectangle)
        XCTAssertEqual(ConsoleTileShape(saved: "rounded"), .rounded)
        XCTAssertEqual(ConsoleTileShape(saved: nil), .rounded)
    }

    /// The corner "OK" is there whenever an item is open or being typed in, and only then.
    func testOKShowsWheneverAnItemIsOpen() {
        let id = UUID()
        XCTAssertFalse(OutlineView.showsOK(focused: nil, editRequest: nil, open: nil))
        XCTAssertTrue(OutlineView.showsOK(focused: id, editRequest: nil, open: nil))    // typing in the title
        XCTAssertTrue(OutlineView.showsOK(focused: nil, editRequest: id, open: nil))    // about to take the keyboard
        XCTAssertTrue(OutlineView.showsOK(focused: nil, editRequest: nil, open: id))    // open: notes, or just its controls
    }

    /// An open item has its OK at the end of its own controls; the nav's checkmark is only for typing with no item open.
    func testNavOKOnlyWhenNoItemIsOpen() {
        let id = UUID()
        XCTAssertFalse(OutlineView.navShowsOK(focused: nil, editRequest: nil, open: nil))
        XCTAssertTrue(OutlineView.navShowsOK(focused: id, editRequest: nil, open: nil))
        XCTAssertTrue(OutlineView.navShowsOK(focused: nil, editRequest: id, open: nil))
        XCTAssertFalse(OutlineView.navShowsOK(focused: id, editRequest: nil, open: id))
        XCTAssertFalse(OutlineView.navShowsOK(focused: nil, editRequest: nil, open: id))
    }

    func testOpenTodosCountsEveryLevelBelow() throws {
        let c = try makeContainer(); let s = Store(c.mainContext)
        let p = s.create(title: "P")
        let a = s.create(title: "A", parentID: p.id)
        let a1 = s.create(title: "A1", parentID: a.id)
        let a1a = s.create(title: "A1a", parentID: a1.id)
        let b = s.create(title: "B", parentID: p.id)
        func open(_ n: Node) -> Int { OutlineView.openTodos(under: n.id, kids: Dictionary(grouping: s.allNodes(), by: { $0.parentID })) }
        XCTAssertEqual(open(p), 0)
        for n in [p, a, a1a, b] { s.setTodo(n, true) }
        XCTAssertEqual(open(p), 3)   // not itself, and not A1, an ordinary item
        XCTAssertEqual(open(a), 1)
        XCTAssertEqual(open(b), 0)
        s.setChecked(b, true)
        XCTAssertEqual(open(p), 2)
        s.setChecked(a, true)
        XCTAssertEqual(open(p), 1)   // an open to-do under a checked one still counts
        let tree = WidgetTree(WidgetPublisher.snapshot(of: s))
        XCTAssertEqual(tree.openTodos(under: p.id), 1)
        XCTAssertEqual(tree.openTodos(under: b.id), 0)
    }

    func testChildCountIsDirectChildrenOnly() throws {
        let c = try makeContainer(); let s = Store(c.mainContext)
        let p = s.create(title: "P")
        let a = s.create(title: "A", parentID: p.id)
        let b = s.create(title: "B", parentID: p.id)
        let a1 = s.create(title: "A1", parentID: a.id)
        _ = s.create(title: "A1a", parentID: a1.id)
        _ = s.create(title: "A2", parentID: a.id)
        let kids = Dictionary(grouping: s.allNodes(), by: { $0.parentID })
        XCTAssertEqual(OutlineView.childCount(of: p.id, kids: kids), 2)
        XCTAssertEqual(OutlineView.childCount(of: a.id, kids: kids), 2)
        XCTAssertEqual(OutlineView.childCount(of: a1.id, kids: kids), 1)
        XCTAssertEqual(OutlineView.childCount(of: b.id, kids: kids), 0)
    }

    // MARK: - Search index

    func testSearchIndexRebuildsOnlyWhenItemsChange() throws {
        let c = try makeContainer(); let s = Store(c.mainContext)
        let p = s.create(title: "Campaign")
        let a = s.create(title: "Call Bob #call", parentID: p.id)
        let idx = SearchIndex()
        XCTAssertTrue(idx.refresh(s.allNodes()))
        XCTAssertFalse(idx.refresh(s.allNodes()))            // nothing changed: not rebuilt
        XCTAssertEqual(idx.builds, 1)
        XCTAssertTrue(idx.matches(a, terms: ["bob", "#call"]))
        XCTAssertFalse(idx.matches(a, terms: ["alice"]))
        XCTAssertTrue(idx.matches(a, terms: []))
        XCTAssertEqual(idx.tags(a), ["call"])
        s.update(a) { $0.notes = "Ask about Alice #errand" }   // text changed: rebuilt, and the new text is found
        XCTAssertTrue(idx.refresh(s.allNodes()))
        XCTAssertTrue(idx.matches(a, terms: ["alice", "#errand"]))
        s.update(a) { $0.state = .done }                     // not something a search reads: not rebuilt
        XCTAssertFalse(idx.refresh(s.allNodes()))
        let b = s.create(title: "New", parentID: p.id)       // added: rebuilt
        XCTAssertTrue(idx.refresh(s.allNodes()))
        XCTAssertTrue(idx.matches(b, terms: ["new"]))
        let gone = b.id
        s.delete(b); s.save()                                // removed: rebuilt, and gone from the index
        XCTAssertTrue(idx.refresh(s.allNodes()))
        XCTAssertNil(idx.entries[gone])
        XCTAssertEqual(idx.builds, 4)
    }

    func testSpotlightDocsAndChanges() throws {
        let c = try makeContainer(); let s = Store(c.mainContext)
        let p = s.create(title: "Campaign")
        let a = s.create(title: "Call Bob #call", parentID: p.id)
        _ = s.create(title: "  ", parentID: p.id)            // nothing to find: not indexed
        let docs = SpotlightIndex.docs(s.allNodes())
        XCTAssertEqual(Set(docs.map(\.id)), [p.id, a.id])
        let doc = try XCTUnwrap(docs.first { $0.id == a.id })
        XCTAssertEqual(doc.path, "Campaign")
        XCTAssertEqual(doc.tags, ["call"])
        // First sync of a run: everything is indexed; identifiers left from an earlier launch that are gone are removed.
        let gone = UUID().uuidString
        let first = SpotlightIndex.changes(from: nil, to: docs, known: [gone, a.id.uuidString])
        XCTAssertEqual(first.index.count, 2)
        XCTAssertEqual(first.remove, [gone])
        // Later: only what changed is indexed again; a deleted item is removed.
        let old = Dictionary(uniqueKeysWithValues: docs.map { ($0.id, $0) })
        XCTAssertEqual(SpotlightIndex.changes(from: old, to: docs, known: []), SpotlightIndex.Changes())
        s.update(a) { $0.title = "Call Alice" }
        let parent = p.id.uuidString
        s.delete(p, keepChildren: true); s.save()
        let next = SpotlightIndex.changes(from: old, to: SpotlightIndex.docs(s.allNodes()), known: docs.map(\.id.uuidString))
        XCTAssertEqual(next.index.map(\.title), ["Call Alice"])
        XCTAssertEqual(next.remove, [parent])
    }

    // MARK: Quick notes

    func testQuickNotesStayOutOfTheOutlineUntilPlaced() throws {
        let c = try makeContainer(); let s = Store(c.mainContext)
        let p = s.create(title: "P")
        let a = s.create(title: "A", parentID: p.id)
        let n1 = s.createQuickNote(title: "call Keoni")
        let n2 = s.createQuickNote(title: "buy rice")
        let sub = s.create(title: "which kind", parentID: n2.id)
        XCTAssertEqual(s.projects().map(\.title), ["P"])
        XCTAssertEqual(s.quickNotes().map(\.title), ["call Keoni", "buy rice"])
        XCTAssertTrue(n1.isQuickNote); XCTAssertFalse(n1.isProject); XCTAssertFalse(sub.isQuickNote)
        XCTAssertTrue(s.isInQuickNotes(n1)); XCTAssertTrue(s.isInQuickNotes(sub))
        XCTAssertFalse(s.isInQuickNotes(a)); XCTAssertFalse(s.isInQuickNotes(p))
        // Placed under an item: at the end of its children, with what was under it.
        s.placeQuickNote(n2, under: p.id)
        XCTAssertEqual(s.children(of: p.id).map(\.title), ["A", "buy rice"])
        XCTAssertEqual(s.children(of: n2.id).map(\.title), ["which kind"])
        XCTAssertFalse(s.isInQuickNotes(sub))
        XCTAssertEqual(s.quickNotes().map(\.title), ["call Keoni"])
        // Placed with no item named: it becomes a top-level item, after the others.
        s.placeQuickNote(n1)
        XCTAssertEqual(s.projects().map(\.title), ["P", "call Keoni"])
        XCTAssertTrue(n1.isProject); XCTAssertEqual(n1.assignee, .unassigned)
        XCTAssertTrue(s.quickNotes().isEmpty)
        // An item that is not a quick note is left where it is; an unknown item to go under changes nothing.
        s.placeQuickNote(a)
        XCTAssertEqual(a.parentID, p.id)
        let n3 = s.createQuickNote(title: "later")
        s.placeQuickNote(n3, under: UUID())
        XCTAssertTrue(n3.isQuickNote)
        // An outline item can be moved among the quick notes (dragged below the outline).
        try s.move(a, to: Node.quickNotesID, position: 0)
        XCTAssertEqual(s.quickNotes().map(\.title), ["A", "later"])
        XCTAssertEqual(s.children(of: p.id).map(\.title), ["buy rice"])
    }

    /// Only a quick note with nothing in it at all is empty, and only old ones that are not open are cleared out.
    func testEmptyQuickNotesAreClearedOut() throws {
        let c = try makeContainer(); let s = Store(c.mainContext)
        let blank = s.createQuickNote(title: " "), open = s.createQuickNote()
        let titled = s.createQuickNote(title: "jot")
        let noted = s.createQuickNote(); noted.notes = "text"
        let dated = s.createQuickNote(); dated.due = Date()
        let parent = s.createQuickNote(); _ = s.create(title: "under", parentID: parent.id)
        let photo = s.createQuickNote(); s.addPhoto(Data([1]), to: photo.id)
        let outline = s.create(title: "")
        s.save()
        XCTAssertTrue(s.isEmptyNote(blank))
        for n in [titled, noted, dated, parent, photo, outline] { XCTAssertFalse(s.isEmptyNote(n)) }
        XCTAssertTrue(s.isEmptyItem(blank)); XCTAssertFalse(s.isEmptyItem(titled))
        s.deleteEmptyNotes(untouchedSince: Date().addingTimeInterval(-3600))
        XCTAssertEqual(s.quickNotes().count, 7, "just made: left alone")
        s.deleteEmptyNotes(untouchedSince: Date().addingTimeInterval(1), except: open.id)
        XCTAssertEqual(Set(s.quickNotes().map(\.id)), Set([open, titled, noted, dated, parent, photo].map(\.id)))
        XCTAssertNotNil(s.node(outline.id))
    }

    func testDeletedQuickNoteShowsInHistoryAndComesBackAsAQuickNote() throws {
        let c = try makeContainer(); let s = Store(c.mainContext)
        _ = s.create(title: "P")
        let n = s.createQuickNote(title: "jot"); s.save()
        let id = n.id
        let since = Date().addingTimeInterval(-3600)
        // Quick notes come after the outline, under their own reserved parent (never at the top level).
        var rows = s.history(since: since)
        XCTAssertEqual(rows.map(\.title), ["P", "jot"])
        XCTAssertEqual(rows.last?.parentID, Node.quickNotesID)
        s.delete(n); s.save()
        rows = s.history(since: since)
        let tomb = try XCTUnwrap(rows.first { $0.id == id })
        XCTAssertTrue(tomb.deleted)
        let h = OutlineHistory(rows)
        XCTAssertEqual(h.tombs[Node.quickNotesID]?.map(\.title), ["jot"])
        XCTAssertNil(h.tombs[nil])
        let back = try XCTUnwrap(s.reinstate(id)); s.save()
        XCTAssertTrue(back.isQuickNote)
        XCTAssertEqual(s.quickNotes().map(\.title), ["jot"])
        XCTAssertEqual(s.projects().map(\.title), ["P"])
    }

    func testOutlineFileKeepsQuickNotes() throws {
        let c = try makeContainer(); let s = Store(c.mainContext)
        let p = s.create(title: "P"); _ = s.create(title: "A", parentID: p.id)
        let q = s.createQuickNote(title: "jot"); _ = s.create(title: "under", parentID: q.id); s.save()
        let file = try OutlineFile.read(OutlineFile.snapshot(s).data())
        XCTAssertEqual(file.items.map(\.title), ["P", "A", "jot", "under"])
        let c2 = try makeContainer(); let s2 = Store(c2.mainContext)
        XCTAssertEqual(file.load(into: s2), 4)
        XCTAssertEqual(s2.projects().map(\.title), ["P"])
        XCTAssertEqual(s2.quickNotes().map(\.title), ["jot"])
        XCTAssertEqual(s2.children(of: q.id).map(\.title), ["under"])
        XCTAssertEqual(OutlineFile.snapshot(s2).items, file.items)
    }

    func testCursorBlinkIsOnForOnePeriodThenOff() {
        let p = CursorBlink.period
        func at(_ periods: Double) -> Bool { CursorBlink.visible(at: Date(timeIntervalSinceReferenceDate: 1000 * 2 * p + periods * p)) }
        XCTAssertTrue(at(0)); XCTAssertTrue(at(0.5))     // on from one tick…
        XCTAssertFalse(at(1)); XCTAssertFalse(at(1.5))   // …off from the next…
        XCTAssertTrue(at(2))                             // …and on again
    }

    // MARK: Calendar box, full view

    func testAgendaSwipeUpOpensFullViewAndDownPushes() {
        XCTAssertEqual(AgendaBox.swipe(dy: -40, predicted: -40), .expand)
        XCTAssertEqual(AgendaBox.swipe(dy: -10, predicted: -160), .expand)   // a short, fast flick up
        XCTAssertEqual(AgendaBox.swipe(dy: 40, predicted: 40), .push)
        XCTAssertEqual(AgendaBox.swipe(dy: 10, predicted: 200), .push)
        XCTAssertNil(AgendaBox.swipe(dy: -10, predicted: -20))
        XCTAssertNil(AgendaBox.swipe(dy: 8, predicted: 20))
    }

    func testAgendaFullViewGroupsByDaySoonestFirst() throws {
        let c = try makeContainer(); let s = Store(c.mainContext)
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "Pacific/Honolulu")!
        func at(_ d: Int, _ h: Int) -> Date { cal.date(from: DateComponents(year: 2026, month: 12, day: d, hour: h))! }
        let p = s.create(title: "P")
        _ = s.create(title: "late on the 2nd", parentID: p.id, due: at(2, 17))
        _ = s.create(title: "the 5th", parentID: p.id, due: at(5, 9))
        _ = s.create(title: "early on the 2nd", parentID: p.id, due: at(2, 8))
        _ = s.create(title: "the 1st", parentID: p.id, due: at(1, 0))
        _ = s.create(title: "no date", parentID: p.id)
        let days = AgendaFullView.days(s.allNodes(), calendar: cal)
        XCTAssertEqual(days.map(\.id), [at(1, 0), at(2, 0), at(5, 0)])
        XCTAssertEqual(days.map { $0.items.map(\.title) }, [["the 1st"], ["early on the 2nd", "late on the 2nd"], ["the 5th"]])
        XCTAssertTrue(AgendaFullView.title(at(2, 0), now: at(2, 13), calendar: cal).hasPrefix("Today"))
        XCTAssertTrue(AgendaFullView.title(at(3, 0), now: at(2, 13), calendar: cal).hasPrefix("Tomorrow"))
        XCTAssertTrue(AgendaFullView.title(at(1, 0), now: at(2, 13), calendar: cal).hasPrefix("Yesterday"))
        XCTAssertFalse(AgendaFullView.title(at(5, 0), now: at(2, 13), calendar: cal).contains("\u{00B7}"))
    }

    // MARK: Selected color (custom scheme)

    func testSelectedColorIsTheCustomSchemesOwnOnlyWhenSet() {
        let look = Appearance.shared, env = EnvironmentValues()
        let (palette, own, contexts, modes) = (look.palette, look.customSelected, look.customContexts, look.customModes)
        defer { look.palette = palette; look.customContexts = contexts; look.customModes = modes; look.customSelected = own }
        func same(_ a: Color, _ b: Color, line: UInt = #line) {
            let x = a.resolve(in: env), y = b.resolve(in: env)
            XCTAssertEqual(x.red, y.red, accuracy: 0.002, line: line)
            XCTAssertEqual(x.green, y.green, accuracy: 0.002, line: line)
            XCTAssertEqual(x.blue, y.blue, accuracy: 0.002, line: line)
        }
        let pick = Color(hex: "112233")
        // A palette keeps its own "on" color (its second level color), whatever the custom scheme holds.
        look.palette = .trending; look.customSelected = pick.resolve(in: env)
        same(look.selectedColor, look.contextColor(1))
        // The custom scheme uses the color chosen for selections.
        look.palette = .custom
        same(look.selectedColor, pick)
        same(PanelPalette.selected, pick)
        // None chosen: the scheme's second level color, as before.
        look.customSelected = nil
        same(look.selectedColor, look.contextColor(1))
        // Starting again from a palette drops the chosen color.
        look.customSelected = pick.resolve(in: env)
        look.copyToCustom(TrendingPalettes.all[2])
        XCTAssertNil(look.customSelected)
        same(look.selectedColor, Color(hex: TrendingPalettes.all[2].items[1]))
    }
}

/// The glyphs in an item's mark (date, notes, links, photos): which ones an item has, and which fit.
final class MarkIndicatorTests: XCTestCase {
    /// The count in a mark is exact up to 999, then in thousands; never more than three characters.
    @MainActor func testMarkCountTextAndWidth() {
        XCTAssertEqual(StatusBar.countText(7), "7")
        XCTAssertEqual(StatusBar.countText(99), "99")
        XCTAssertEqual(StatusBar.countText(100), "100")
        XCTAssertEqual(StatusBar.countText(999), "999")
        XCTAssertEqual(StatusBar.countText(1000), "1k")
        XCTAssertEqual(StatusBar.countText(1499), "1k")
        XCTAssertEqual(StatusBar.countText(1500), "2k")
        XCTAssertEqual(StatusBar.countText(250_000), "99k")
        XCTAssertEqual(StatusBar.countWidth(0), 0)
        XCTAssertEqual(StatusBar.countWidth(42), StatusBar.w)
        XCTAssertGreaterThan(StatusBar.countWidth(420), StatusBar.w)
        // A check box (one cell) and the widest count fit in the mark.
        XCTAssertLessThanOrEqual(StatusBar.w + StatusBar.countWidth(999) + 2, StatusBar.length)
    }

    func testPresentListsWhatTheItemHasInOrder() {
        XCTAssertEqual(MarkIndicator.present(hasDate: false, hasNotes: false, webLinks: 0, itemLinks: 0, photos: 0, checkable: false), [])
        XCTAssertEqual(MarkIndicator.present(hasDate: true, hasNotes: true, webLinks: 2, itemLinks: 1, photos: 3, checkable: false),
                       [.date, .note, .link, .itemLink, .photo])
        // The check box already says "dated": no date glyph beside it.
        XCTAssertEqual(MarkIndicator.present(hasDate: true, hasNotes: true, webLinks: 0, itemLinks: 1, photos: 0, checkable: true), [.note, .itemLink])
    }

    func testOnlyAsManyAsFitAreDrawn() {
        let all = MarkIndicator.allCases
        func fit(_ depth: Int, check: Bool = false, ai: Bool = false) -> [MarkIndicator] {
            MarkIndicator.fitting(all, width: Double(16 * (depth + 1)), cell: 16, checkable: check, aiGlyph: ai)
        }
        XCTAssertEqual(fit(0), [])                             // a circle is too short for a glyph
        XCTAssertEqual(fit(0, check: true), [])
        XCTAssertEqual(fit(0, ai: true), [])
        XCTAssertEqual(fit(1), [.date, .note])
        XCTAssertEqual(fit(1, check: true), [.date])
        XCTAssertEqual(fit(1, check: true, ai: true), [])
        XCTAssertEqual(fit(2), [.date, .note])                 // never more than two, however long the mark
        XCTAssertEqual(fit(2, check: true, ai: true), [.date])
        XCTAssertEqual(fit(4), [.date, .note])
        // The outline's mark is 40 wide.
        XCTAssertEqual(MarkIndicator.fitting(all, width: 40, cell: 16, checkable: false, aiGlyph: false), [.date, .note])
        XCTAssertEqual(MarkIndicator.fitting(all, width: 40, cell: 16, checkable: true, aiGlyph: false), [.date])
        XCTAssertEqual(MarkIndicator.fitting(all, width: 40, cell: 16, checkable: true, aiGlyph: true), [])
    }
}

final class DueLabelTests: XCTestCase {
    private var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Pacific/Honolulu")!; return c }
    private func at(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    func testOverdue() {
        let now = at(2026, 11, 22, 15)
        XCTAssertTrue(at(2026, 11, 18).isOverdue(now: now, calendar: cal))
        XCTAssertFalse(at(2026, 11, 22).isOverdue(now: now, calendar: cal))        // all day today: not late until tomorrow
        XCTAssertFalse(at(2026, 11, 23).isOverdue(now: now, calendar: cal))
    }

    func testLabels() {
        let now = at(2026, 11, 22, 15)
        XCTAssertEqual(at(2026, 11, 18).dueLabel(now: now, calendar: cal), "4d late")
        XCTAssertEqual(at(2026, 11, 21).dueLabel(now: now, calendar: cal), "1d late")
        XCTAssertEqual(at(2026, 11, 22).dueLabel(now: now, calendar: cal), "Today")
        XCTAssertEqual(at(2026, 11, 23).dueLabel(now: now, calendar: cal), "Tomorrow")
    }

    func testResultFileNameAndContents() throws {
        XCTAssertEqual(ResultFile.filename(for: "Draft: memo to A/B\nteam"), "Draft memo to A B team.md")
        XCTAssertEqual(ResultFile.filename(for: "  "), "Result.md")
        XCTAssertEqual(ResultFile.filename(for: "..hidden"), "hidden.md")
        XCTAssertEqual(ResultFile.filename(for: String(repeating: "x", count: 200)).count, 83)
        let url = try ResultFile(title: "Plan", markdown: "# Plan\n\n- one").write()
        XCTAssertEqual(url.lastPathComponent, "Plan.md")
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "# Plan\n\n- one")
    }

    func testMarkdownBlocks() {
        let md = "# Plan #\n\nFirst *line*\nsecond line\n\n- one\n  - [x] two\n  more\n- three\n\n1. a\n2) b\n\n> q1\n> q2\n\n```swift\nlet x = 1\n# not a heading\n```\n\n---\n\n| A | B |\n|---|:-:|\n| 1 | 2 |\nTitle\n==\nC# and #hashtag"
        XCTAssertEqual(Markdown.blocks(md), [
            .heading(level: 1, text: "Plan"),
            .paragraph("First *line*\nsecond line"),
            .listItem(depth: 0, marker: .bullet, text: "one"),
            .listItem(depth: 1, marker: .task(done: true), text: "two more"),
            .listItem(depth: 0, marker: .bullet, text: "three"),
            .listItem(depth: 0, marker: .number("1"), text: "a"),
            .listItem(depth: 0, marker: .number("2"), text: "b"),
            .quote("q1\nq2"),
            .code("let x = 1\n# not a heading"),
            .rule,
            .table(header: ["A", "B"], rows: [["1", "2"]]),
            .heading(level: 1, text: "Title"),
            .paragraph("C# and #hashtag"),
        ])
        XCTAssertEqual(Markdown.blocks(""), [])
        XCTAssertEqual(Markdown.blocks("```\nopen"), [.code("open")])
        // HTML and XML tags are read, not shown.
        XCTAssertEqual(Markdown.blocks("<h2>Title</h2><p>Hello <b>bold</b><br>next</p>"),
                       [.heading(level: 2, text: "Title"), .paragraph("Hello **bold**\nnext")])
        XCTAssertEqual(Markdown.blocks("<ul><li>One</li><li>Two</li></ul>"),
                       [.listItem(depth: 0, marker: .bullet, text: "One"), .listItem(depth: 0, marker: .bullet, text: "Two")])
        XCTAssertEqual(Markdown.blocks("See <a href=\"https://x.org\">the site</a>."), [.paragraph("See [the site](https://x.org).")])
        XCTAssertEqual(Markdown.blocks("<key_findings>\nAll good\n</key_findings>"), [.paragraph("**Key findings**"), .paragraph("All good")])
        XCTAssertEqual(Markdown.blocks("The <name>Ada</name> entry"), [.paragraph("The Ada entry")])
        XCTAssertEqual(Markdown.blocks("a &amp; b"), [.paragraph("a & b")])
        // Not tags: left as written. Code is never touched.
        XCTAssertEqual(Markdown.blocks("Use List<String> if a < b"), [.paragraph("Use List\\<String> if a < b")])
        XCTAssertEqual(Markdown.blocks("<https://x.org>"), [.paragraph("<https://x.org>")])
        XCTAssertEqual(Markdown.blocks("`<b>` stays"), [.paragraph("`<b>` stays")])
        XCTAssertEqual(Markdown.blocks("```\n<b>x</b>\n```"), [.code("<b>x</b>")])
        XCTAssertEqual(String(Markdown.inline("a **b** `c`").characters), "a b c")
    }
}

/// A stand-in for a model, for tests: drafts with the same tool loop, and answers `complete` with a fixed reply.
struct TestProvider: LanguageModelProvider {
    let name = "Test"
    var reply = "[]"
    func complete(system: String, prompt: String) async throws -> String { reply }
    func draft(_ req: DraftRequest) async throws -> DraftResult {
        var log: [String] = []
        if let ctx = req.tools.first(where: { $0.name == "project_context" }) { _ = try? await ctx.call([:]); log.append("project_context → ok") }
        if let w = req.tools.first(where: { $0.name == "write_file" }) { _ = try? await w.call(["path": "notes/test.md", "content": "# Notes\n\(req.prompt.prefix(200))"]); log.append("write_file → ok") }
        log.append("finish")
        let title = req.prompt.split(separator: "\n").first.map(String.init) ?? "task"
        let notes = req.prompt.contains("Prior review notes") ? "\n\n## Revisions addressing review notes\n" + (req.prompt.components(separatedBy: "Prior review notes from the owner (address these):\n").last?.components(separatedBy: "\n\n").first ?? "") : ""
        return DraftResult(artifact: "# Draft: \(title.replacingOccurrences(of: "Task: ", with: ""))\n\n## Content\n1. Scope the work.\(notes)\n\n## Needs from you\n- Confirm scope.", log: log)
    }
}

final class ClaudeModelsTests: XCTestCase {
    func testParseKeepsActiveModelsInOrder() {
        let json: [String: Any] = ["data": [
            ["id": "claude-opus-5-5", "display_name": "Claude Opus 5.5", "lifecycle": "active"],
            ["id": "claude-opus-4-1", "display_name": "Claude Opus 4.1", "lifecycle": "deprecated"],
            ["id": "claude-haiku-5-5", "display_name": "", "lifecycle": "active"],
            ["id": "claude-sonnet-5-5", "display_name": "Claude Sonnet 5.5"],
            ["display_name": "no id"],
        ]]
        XCTAssertEqual(ClaudeModels.parse(json), [
            ClaudeModel(id: "claude-opus-5-5", name: "Claude Opus 5.5"),
            ClaudeModel(id: "claude-haiku-5-5", name: "claude-haiku-5-5"),
            ClaudeModel(id: "claude-sonnet-5-5", name: "Claude Sonnet 5.5"),
        ])
        XCTAssertTrue(ClaudeModels.parse([:]).isEmpty)
        XCTAssertTrue(ClaudeModels.builtIn.contains { $0.id == ClaudeModels.defaultID })
    }
}
