import XCTest
import SwiftData
@testable import Schrodinger

/// Applying a prompt to an item, and spinning a result off into items under it.
@MainActor
final class PromptTests: XCTestCase {
    func makeContainer() throws -> ModelContainer {
        let schema = Schema([Node.self, Proposal.self, ActivityEntry.self, Digest.self, WorkspaceFile.self, HarnessRun.self, Attachment.self])
        return try ModelContainer(for: schema, configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
    }

    /// A result with headings is cut at the shallowest level used twice; a title above them is not a part.
    func testPartsAreCutAtHeadings() {
        let parts = PromptParts.split("# Plan\n\n## 1. First step\nDo a thing.\n\n- sub\n\n## Second **step**\n\n```\n## not a heading\n```\n\n## Third\n")
        XCTAssertEqual(parts, [
            PromptParts.Part(title: "First step", body: "Do a thing.\n\n- sub"),
            PromptParts.Part(title: "Second step", body: "```\n## not a heading\n```"),
            PromptParts.Part(title: "Third"),
        ])
        // Text before the first part is kept, as a part of its own.
        XCTAssertEqual(PromptParts.split("Read this first.\n\n## A\nx\n## B\ny").map(\.title), ["Read this first.", "A", "B"])
        // A reply wrapped whole in a code fence is read as what is inside it.
        XCTAssertEqual(PromptParts.split("```markdown\n## A\nx\n## B\ny\n```").map(\.title), ["A", "B"])
        // One heading only: not cut by headings.
        XCTAssertEqual(PromptParts.split("## Only\n### a\nx\n### b\ny").map(\.title), ["a", "b"])
        XCTAssertNil(PromptParts.heading("#call them"), "a tag is not a heading")
    }

    /// With no headings to cut at: top-level list items, then paragraphs, then the whole text.
    func testPartsAreCutAtListItemsThenParagraphs() {
        let list = PromptParts.split("Here are the steps:\n\n1. **Call Keoni**: ask about the venue\n   - bring notes\n2. Draft the [agenda](http://x.y)\n3. [ ] Send it\n\nThat is all.")
        XCTAssertEqual(list, [
            PromptParts.Part(title: "Call Keoni", body: "ask about the venue\n\n- bring notes"),
            PromptParts.Part(title: "Draft the agenda"),
            PromptParts.Part(title: "Send it"),
        ])
        XCTAssertEqual(PromptParts.split("- one\n- two\n  more on two\n- three"),
                       [PromptParts.Part(title: "one"), PromptParts.Part(title: "two", body: "more on two"), PromptParts.Part(title: "three")])
        XCTAssertEqual(PromptParts.split("**Option A**\nCheap and slow.\n\n**Option B**\nFast."),
                       [PromptParts.Part(title: "Option A", body: "Cheap and slow."), PromptParts.Part(title: "Option B", body: "Fast.")])
        XCTAssertEqual(PromptParts.split("Just a single line"), [PromptParts.Part(title: "Just a single line")])
        XCTAssertTrue(PromptParts.split("  \n ").isEmpty)
        // A long first line is cut for the title and kept whole in the body.
        let long = String(repeating: "word ", count: 40).trimmingCharacters(in: .whitespaces)
        let one = PromptParts.split(long)
        XCTAssertEqual(one.count, 1)
        XCTAssertTrue(one[0].title.hasSuffix("\u{2026}"))
        XCTAssertLessThanOrEqual(one[0].title.count, PromptParts.titleLength + 1)
        XCTAssertEqual(one[0].body, long)
        // Never more than the limit.
        let many = (1...60).map { "- item \($0)" }.joined(separator: "\n")
        XCTAssertEqual(PromptParts.split(many).count, PromptParts.limit)
    }

    /// Spinning a result off adds one item per part under the item, after what is there, and nothing twice.
    func testSpinOffAddsItemsUnderTheItem() throws {
        let c = try makeContainer(); let s = Store(c.mainContext)
        let p = s.create(title: "Launch")
        let t = s.create(title: "Plan the event", parentID: p.id)
        let was = s.create(title: "Book the room", parentID: t.id)
        t.collapsed = true
        t.artifact = "## Book the room\nAlready here.\n\n## Invite people\nList of names.\n\n## Order food"
        s.save()
        let state = t.stateRaw, holder = t.assigneeRaw
        XCTAssertEqual(s.spinOffCount(t.artifact ?? "", under: t), 2)
        let made = s.spinOff(t.artifact ?? "", under: t)
        s.save()
        XCTAssertEqual(made.map(\.title), ["Invite people", "Order food"])
        XCTAssertEqual(s.children(of: t.id).map(\.title), ["Book the room", "Invite people", "Order food"])
        XCTAssertEqual(made[0].artifact, "List of names.")
        XCTAssertNil(made[1].artifact)
        XCTAssertNil(was.artifact, "an item that was already there is left as it is")
        XCTAssertFalse(t.collapsed, "the new items are shown")
        XCTAssertEqual(t.stateRaw, state); XCTAssertEqual(t.assigneeRaw, holder)
        XCTAssertNotNil(t.artifact, "the result stays on the item")
        // Again: nothing new.
        XCTAssertEqual(s.spinOffCount(t.artifact ?? "", under: t), 0)
        XCTAssertTrue(s.spinOff(t.artifact ?? "", under: t).isEmpty)
        XCTAssertEqual(s.children(of: t.id).count, 3)
        // A woven piece's list of threads is not spun off.
        let w = s.create(title: "Essay", parentID: p.id)
        XCTAssertEqual(s.spinOff("## One\na\n\n## Two\nb\n\n" + WeaveLinks.listHeading + "\n- [x](item:ABCDEF12)", under: w).map(\.title), ["One", "Two"])
    }

    /// A prompt's result goes on the item, with the earlier text kept for undo; status and holder do not change.
    func testPromptResultGoesOnTheItem() throws {
        let c = try makeContainer(); let s = Store(c.mainContext)
        let p = s.create(title: "Launch")
        let t = s.create(title: "Write the invitation", parentID: p.id)
        t.artifact = "Old text"
        s.save()
        let state = t.stateRaw, holder = t.assigneeRaw
        XCTAssertEqual(s.applyPromptResult("```\nDear all,\n```", to: t, prompt: "Write a first draft of this."), "Dear all,")
        XCTAssertEqual(t.artifact, "Dear all,")
        XCTAssertEqual(t.stateRaw, state); XCTAssertEqual(t.assigneeRaw, holder)
        let entry = s.lastActivity(for: t.id)
        XCTAssertEqual(entry?.actor, .ai)
        XCTAssertTrue(entry?.detail.contains("Write a first draft") ?? false)
        XCTAssertEqual(entry?.undo?["artifact"] as? String, "Old text")
        XCTAssertNil(s.applyPromptResult("  ", to: t, prompt: "x"))
        XCTAssertEqual(t.artifact, "Dear all,")
    }

    /// The model is given the item, what is on it, the items under it and the prompt; spin-off asks for headed parts.
    func testBriefCarriesTheItemAndThePrompt() throws {
        let c = try makeContainer(); let s = Store(c.mainContext)
        let p = s.create(title: "Launch"); p.goal = "Open by June"
        let t = s.create(title: "Plan the event", parentID: p.id); t.notes = "Fifty people."
        t.artifact = "Earlier result."
        let k = s.create(title: "Book the room", parentID: t.id)
        s.save()
        let brief = try XCTUnwrap(PromptBrief.make(nodeID: t.id, prompt: "  Break this into steps.  ", spinOff: true, web: true, container: c))
        XCTAssertTrue(brief.prompt.contains("The item: \"Plan the event\""))
        XCTAssertTrue(brief.prompt.contains("Where it sits in the outline: Launch"))
        XCTAssertTrue(brief.prompt.contains("Fifty people."))
        XCTAssertTrue(brief.prompt.contains("Earlier result."))
        XCTAssertTrue(brief.prompt.contains("1 [\(WeaveLinks.ref(k.id))] Book the room"))
        XCTAssertTrue(brief.prompt.hasSuffix("The owner's prompt (do this):\nBreak this into steps."))
        XCTAssertTrue(brief.system.contains("Open by June"))
        XCTAssertTrue(brief.system.contains("\"## \""))
        XCTAssertTrue(brief.system.contains("search the web"))
        let plain = try XCTUnwrap(PromptBrief.make(nodeID: t.id, prompt: "Draft it", spinOff: false, web: false, container: c))
        XCTAssertFalse(plain.system.contains("\"## \""))
        XCTAssertFalse(plain.system.contains("search the web"))
        // No prompt, or no item: nothing to send.
        XCTAssertNil(PromptBrief.make(nodeID: t.id, prompt: "   ", spinOff: false, web: false, container: c))
        XCTAssertNil(PromptBrief.make(nodeID: UUID(), prompt: "Draft it", spinOff: false, web: false, container: c))
    }

    /// The request: text back, web tools when asked for, and none left (no empty list) when they are taken out.
    func testPromptRequestAndReply() throws {
        let body = ClaudeRequest.promptBody(model: "m", system: "s", prompt: "p", serverTools: true)
        XCTAssertTrue(ClaudeRequest.hasServerTools(body))
        XCTAssertNoThrow(try JSONSerialization.data(withJSONObject: body))
        let bare = ClaudeRequest.withoutServerTools(body)
        XCTAssertFalse(ClaudeRequest.hasServerTools(bare))
        XCTAssertNil(bare["tools"])
        XCTAssertNil(ClaudeRequest.promptBody(model: "m", system: "s", prompt: "p", serverTools: false)["tools"])
        // What was said before a search is not the result; what follows the last search is, across its text blocks.
        let reply: [String: Any] = ["stop_reason": "end_turn", "content": [
            ["type": "text", "text": "I'll look that up."],
            ["type": "server_tool_use", "id": "s1", "name": "web_search", "input": ["query": "q"]],
            ["type": "web_search_tool_result", "tool_use_id": "s1", "content": [["type": "web_search_result", "url": "https://example.com"]]],
            ["type": "text", "text": "## A\nx\n"], ["type": "text", "text": "## B\ny"]]]
        XCTAssertEqual(ClaudeRequest.finalText(reply), "## A\nx\n## B\ny")
        XCTAssertEqual(ClaudeRequest.finalText(["content": [["type": "text", "text": " Plain. "]]]), "Plain.")
        XCTAssertNil(ClaudeRequest.finalText(["content": [["type": "server_tool_use", "id": "s1", "name": "web_search", "input": ["query": "q"]]]]))
    }

    /// A queue saved before prompts existed still loads, and a prompt job keeps what was asked.
    func testJobsCarryThePrompt() throws {
        let old = #"{"id":"\#(UUID().uuidString)","kind":"weave","title":"Essay","status":"done","route":"background","priorState":"","summary":"","error":"","continuations":0,"createdAt":0}"#
        let job = try JSONDecoder().decode(AgentJob.self, from: Data(old.utf8))
        XCTAssertNil(job.prompt)
        var asked = AgentJob(kind: .prompt, nodeID: UUID(), title: "Plan")
        asked.prompt = "Break this into steps."; asked.spinOff = true
        let back = try JSONDecoder().decode(AgentJob.self, from: JSONEncoder().encode(asked))
        XCTAssertEqual(back.kind, .prompt)
        XCTAssertEqual(back.prompt, "Break this into steps.")
        XCTAssertEqual(back.spinOff, true)
        XCTAssertEqual(back.nodeID, asked.nodeID)
        XCTAssertEqual(back.failedLead, "The prompt failed")
        asked.status = .working; asked.route = .inProcess
        XCTAssertTrue(asked.statusLine.contains("applying your prompt"))
    }

    /// Saved prompts: kept in order, the same words saved again replace the earlier one, and a deleted one is gone.
    func testSavedPromptsSaveReplaceDelete() throws {
        let c = try makeContainer(); let s = Store(c.mainContext)
        XCTAssertTrue(s.savedPrompts().isEmpty)
        XCTAssertNil(s.savePrompt(text: "   ", spinOff: false))
        let a = try XCTUnwrap(s.savePrompt(text: "Break this into steps.", spinOff: true)); s.save()
        let b = try XCTUnwrap(s.savePrompt(text: "Write a first draft.", spinOff: false)); s.save()
        XCTAssertEqual(s.savedPrompts().map(\.text), ["Break this into steps.", "Write a first draft."])
        let again = try XCTUnwrap(s.savePrompt(text: "  break this  into steps. ", spinOff: false)); s.save()
        XCTAssertEqual(again.id, a.id)
        XCTAssertEqual(s.savedPrompts().count, 2)
        XCTAssertEqual(s.savedPrompts().first?.spinOff, false)
        s.deletePrompt(b.id); s.save()
        XCTAssertEqual(s.savedPrompts().map(\.id), [a.id])
        // Saved views and saved prompts are kept apart.
        s.saveView(name: "Calls", search: "#call", filter: "all", tag: nil, zoomID: nil); s.save()
        XCTAssertEqual(s.savedPrompts().count, 1)
        XCTAssertEqual(s.savedViews().count, 1)
    }
}
