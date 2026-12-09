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

    /// Design prompts are caught: by a designed thing named, by UI or UX in capitals, or by "design" in the visual sense.
    func testDesignPromptsAreDetected() {
        for text in ["Design a flyer for the open house", "Make a logo for the cafe", "mockup of the settings screen", "Redesign the menu",
                     "Wireframes for onboarding", "Landing page for the campaign", "Rework the UI of the calendar", "Use Claude Design for this poster",
                     "Pick a color palette", "Designing the storefront sign"] {
            XCTAssertTrue(DesignBrief.isDesign([text]), text)
        }
        for text in ["Break this into the steps it takes, in order.", "Write a first draft of this.", "Call Keoni about the venue",
                     "Research design for the voter study", "Design a survey of members", "Review the database design", "ui ana ka haumana",
                     "Designate a treasurer", "Safe by design", ""] {
            XCTAssertFalse(DesignBrief.isDesign([text]), text)
        }
        // Any one of the texts is enough (a hand-off looks at the title and the notes).
        XCTAssertTrue(DesignBrief.isDesign(["Open house", "Need a flyer by Friday"]))
    }

    /// A design prompt has the design rules put after its system prompt; any other prompt, or one with the guidance
    /// off, goes as it is. The owner's own words are never changed.
    func testDesignRulesAreAddedOnlyToDesignPrompts() throws {
        let c = try makeContainer(); let s = Store(c.mainContext)
        let p = s.create(title: "Cafe")
        let item = s.create(title: "Open house", parentID: p.id); s.save()
        let base = PromptBrief.system(project: p, spinOff: false, web: true)
        let edited = DesignBrief.edited(system: base, texts: ["Design a flyer for this"], enabled: true)
        XCTAssertTrue(edited.hasPrefix(base))
        XCTAssertTrue(edited.contains("Design rules:"))
        XCTAssertTrue(edited.contains("Prompt for Claude Design"))
        XCTAssertTrue(edited.contains("SVG"))
        XCTAssertFalse(edited.contains("Each part is one design"))
        XCTAssertTrue(DesignBrief.edited(system: base, texts: ["Design a flyer for this"], spinOff: true, enabled: true).contains("Each part is one design"))
        XCTAssertEqual(DesignBrief.edited(system: base, texts: ["Design a flyer for this"], enabled: false), base)
        XCTAssertEqual(DesignBrief.edited(system: base, texts: ["Summarize this"], enabled: true), base)
        // Through the brief: the rules are in the system prompt, and the prompt carries the owner's words as typed.
        AppSettings.shared.designGuidance = true
        let brief = try XCTUnwrap(PromptBrief.make(nodeID: item.id, prompt: "Design a flyer for this", spinOff: false, web: false, container: c))
        XCTAssertTrue(brief.system.contains("Design rules:"))
        XCTAssertTrue(brief.prompt.hasSuffix("The owner's prompt (do this):\nDesign a flyer for this"))
        let plain = try XCTUnwrap(PromptBrief.make(nodeID: item.id, prompt: "Summarize this", spinOff: false, web: false, container: c))
        XCTAssertFalse(plain.system.contains("Design rules:"))
        AppSettings.shared.designGuidance = false
        let off = try XCTUnwrap(PromptBrief.make(nodeID: item.id, prompt: "Design a flyer for this", spinOff: false, web: false, container: c))
        XCTAssertFalse(off.system.contains("Design rules:"))
        AppSettings.shared.designGuidance = true
    }

    /// What an item's photos and files become on the way to the model, by kind.
    func testAttachmentsBecomeImagesDocumentsTextOrANote() {
        typealias F = AttachmentPayload.File
        let parts = AttachmentPayload.parts([
            F(name: "", isPhoto: true, data: Data([0xFF, 0xD8, 0xFF])),
            F(name: "chart.png", isPhoto: false, data: Data([0x89, 0x50])),
            F(name: "notes.md", isPhoto: false, data: Data("# Agenda\n- venue".utf8)),
            F(name: "budget.xlsx", isPhoto: false, data: Data([1, 2, 3])),
            F(name: "broken.pdf", isPhoto: false, data: Data("not a pdf".utf8)),
            F(name: "empty.txt", isPhoto: false, data: Data("  ".utf8)),
        ])
        XCTAssertEqual(parts.count, 6)
        XCTAssertEqual(parts[0], .image(name: "Photo 1", mediaType: "image/jpeg", data: Data([0xFF, 0xD8, 0xFF])))
        XCTAssertEqual(parts[1], .image(name: "chart.png", mediaType: "image/png", data: Data([0x89, 0x50])))
        XCTAssertEqual(parts[2], .text(name: "notes.md", text: "# Agenda\n- venue"))
        for i in 3...5 { if case .unreadable = parts[i] {} else { XCTFail("part \(i) should be unreadable: \(parts[i].name)") } }

        // To Claude: a block for each thing it can read, in order; nothing for the rest.
        let blocks = AttachmentPayload.blocks(parts)
        XCTAssertEqual(blocks.map { $0["type"] as? String }, ["image", "image", "text"])
        let source = blocks[1]["source"] as? [String: Any]
        XCTAssertEqual(source?["media_type"] as? String, "image/png")
        XCTAssertEqual(source?["data"] as? String, Data([0x89, 0x50]).base64EncodedString())
        XCTAssertTrue((blocks[2]["text"] as? String ?? "").contains("# Agenda"))
        // The prompt says what was sent and what was not.
        let note = AttachmentPayload.note(parts) ?? ""
        XCTAssertTrue(note.contains("- chart.png (image)"))
        XCTAssertTrue(note.contains("- budget.xlsx:"))
        XCTAssertNil(AttachmentPayload.note([]))
        XCTAssertNil(AttachmentPayload.appendix([], budget: 1000))
        // To a model that reads text only: the text, and a line for what it cannot see.
        let appendix = AttachmentPayload.appendix(parts, budget: 1000) ?? ""
        XCTAssertTrue(appendix.contains("# Agenda"))
        XCTAssertTrue(appendix.contains("chart.png: an image, which you cannot see"))
        XCTAssertTrue(AttachmentPayload.appendix([.text(name: "long.txt", text: String(repeating: "x", count: 900))], budget: 300)?.contains("(its beginning)") ?? false)

        // Limits: only so many images go with one request, and a long text is cut.
        let many = AttachmentPayload.parts((0..<12).map { F(name: "p\($0).png", isPhoto: false, data: Data([1])) })
        XCTAssertEqual(AttachmentPayload.blocks(many).count, AttachmentPayload.maxImages)
        let long = AttachmentPayload.parts([F(name: "big.txt", isPhoto: false, data: Data(String(repeating: "a", count: AttachmentPayload.textLimit + 50).utf8))])
        if case .text(_, let text) = long[0] { XCTAssertTrue(text.hasSuffix("[cut here: the file is longer]")) } else { XCTFail("text expected") }
        XCTAssertTrue(AttachmentPayload.readable("scan.HEIC"))
        XCTAssertTrue(AttachmentPayload.readable("report.pdf"))
        XCTAssertFalse(AttachmentPayload.readable("deck.pptx"))
    }

    /// A request with attachments carries them before the prompt; without, the content is the prompt alone, as before.
    func testRequestsCarryAttachmentsBeforeThePrompt() throws {
        let plain = ClaudeRequest.promptBody(model: "m", system: "s", prompt: "p", serverTools: false)
        XCTAssertEqual((plain["messages"] as? [[String: Any]])?.first?["content"] as? String, "p")
        let blocks = AttachmentPayload.blocks([.text(name: "a.txt", text: "hello")])
        for body in [ClaudeRequest.promptBody(model: "m", system: "s", prompt: "p", serverTools: true, attachments: blocks),
                     ClaudeRequest.handoffBody(model: "m", system: "s", prompt: "p", serverTools: true, attachments: blocks)] {
            let content = try XCTUnwrap((body["messages"] as? [[String: Any]])?.first?["content"] as? [[String: Any]])
            XCTAssertEqual(content.count, 2)
            XCTAssertTrue((content[0]["text"] as? String ?? "").contains("hello"))
            XCTAssertEqual(content[1]["text"] as? String, "p")
            XCTAssertNoThrow(try JSONSerialization.data(withJSONObject: body))
            // Still a request with the server tools, and still one without them when they are taken away.
            XCTAssertTrue(ClaudeRequest.hasServerTools(body))
            XCTAssertFalse(ClaudeRequest.hasServerTools(ClaudeRequest.withoutServerTools(body)))
        }
    }

    /// An item takes any file, kept as it is under its name; the brief for a prompt on the item carries it.
    func testFilesOnAnItemGoWithItsPrompt() throws {
        let c = try makeContainer(); let s = Store(c.mainContext)
        let p = s.create(title: "Cafe")
        let item = s.create(title: "Open house", parentID: p.id)
        let file = s.addFile(name: "/tmp/folder/menu.csv", data: Data("item,price\nburger,12".utf8), to: item.id)
        s.addFile(name: "deck.pptx", data: Data([1, 2, 3]), to: item.id)
        s.addLink("example.com/venue", to: item.id)
        s.save()
        XCTAssertEqual(file.kind, .file)
        XCTAssertEqual(file.urlString, "menu.csv")
        XCTAssertEqual(s.attachments(for: item.id).count, 3)
        XCTAssertEqual(Set(s.payloadFiles(of: item.id).map(\.name)), ["menu.csv", "deck.pptx"])
        let brief = try XCTUnwrap(PromptBrief.make(nodeID: item.id, prompt: "Summarize this", spinOff: false, web: true, container: c))
        XCTAssertEqual(brief.attachments.count, 2)
        XCTAssertEqual(AttachmentPayload.blocks(brief.attachments).count, 1)
        XCTAssertTrue(brief.prompt.contains("- menu.csv (text)"))
        XCTAssertTrue(brief.prompt.contains("- deck.pptx:"))
        XCTAssertTrue(brief.prompt.contains("https://example.com/venue"))
        XCTAssertTrue(brief.prompt.hasSuffix("The owner's prompt (do this):\nSummarize this"))
        // A model that reads text only: the prompt does not claim anything was sent with it.
        let local = try XCTUnwrap(PromptBrief.make(nodeID: item.id, prompt: "Summarize this", spinOff: false, web: false, container: c))
        XCTAssertFalse(local.prompt.contains("sent with this message"))
        XCTAssertTrue((AttachmentPayload.appendix(local.attachments, budget: 2000) ?? "").contains("burger,12"))
        // The list's rows: one shape for every kind.
        XCTAssertEqual(AttachmentInfo.title(.file, name: "menu.csv", site: ""), "menu.csv")
        XCTAssertEqual(AttachmentInfo.detail(.file, name: "menu.csv", bytes: 20), "CSV \u{00B7} 20 bytes")
        XCTAssertTrue(AttachmentInfo.detail(.file, name: "deck.pptx", bytes: 2_500_000).hasSuffix("2.5 MB \u{00B7} not read by the AI"))
        XCTAssertEqual(AttachmentInfo.symbol(.file, name: "report.PDF"), "doc.richtext")
        XCTAssertEqual(AttachmentInfo.symbol(.link, name: ""), "link")
        XCTAssertEqual(AttachmentInfo.safeName("../../etc/passwd"), "passwd")
        XCTAssertEqual(MarkIndicator.present(hasDate: false, hasNotes: false, webLinks: 0, itemLinks: 0, photos: 0, files: 2, checkable: false), [.file])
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
