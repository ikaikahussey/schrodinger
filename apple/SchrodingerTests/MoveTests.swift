import XCTest
import SwiftData
@testable import Schrodinger

/// The AI moving items in the outline when the owner asks it to.
@MainActor
final class MoveTests: XCTestCase {
    func makeContainer() throws -> ModelContainer {
        let schema = Schema([Node.self, Proposal.self, ActivityEntry.self, Digest.self, WorkspaceFile.self, HarnessRun.self, Attachment.self])
        return try ModelContainer(for: schema, configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
    }

    /// Only words that ask for items to be put somewhere else count as asking for moves.
    func testOnlyMoveRequestsAskForMoves() {
        for text in ["Sort these by due date", "Move this under Errands", "Reorder the steps", "Put the calls first", "Group these by theme",
                     "Organize the items under this", "Rearrange into phases", "List these in alphabetical order"] {
            XCTAssertTrue(MoveBrief.asked([text]), text)
        }
        for text in ["Write a first draft of this.", "Break this into the steps it takes, in order.", "Summarize this and everything under it in one paragraph.",
                     "Email the group about Friday", "Find the weak points in this and say how to fix each one."] {
            XCTAssertFalse(MoveBrief.asked([text]), text)
        }
    }

    /// A prompt's reply: the moves block is read and taken out of the result.
    func testMovesAreReadFromAReply() {
        let reply = "Sorted by date.\n\n```moves\n[{\"item\": \"[1A2B3C4D]\", \"under\": \"9f8e7d6c\", \"after\": \"first\"},\n {\"item\": \"AAAABBBB\", \"after\": \"1a2b3c4d\"},\n {\"item\": \"CCCCDDDD\", \"under\": \"top\"},\n {\"item\": \"short\"}]\n```"
        let read = MoveBrief.extract(reply)
        XCTAssertEqual(read.text, "Sorted by date.")
        XCTAssertEqual(read.moves, [
            OutlineMove(item: "1A2B3C4D", under: .item("9F8E7D6C"), place: .first),
            OutlineMove(item: "AAAABBBB", under: .same, place: .after("1A2B3C4D")),
            OutlineMove(item: "CCCCDDDD", under: .top, place: .last),
        ])
        // Moving was all that was asked: nothing is left of the reply.
        let only = MoveBrief.extract("```moves\n[{\"item\":\"1A2B3C4D\",\"after\":\"last\"}]\n```")
        XCTAssertEqual(only.text, "")
        XCTAssertEqual(only.moves, [OutlineMove(item: "1A2B3C4D", under: .same, place: .last)])
        // No block: the reply as it is.
        let plain = MoveBrief.extract("Just text.")
        XCTAssertEqual(plain.text, "Just text.")
        XCTAssertTrue(plain.moves.isEmpty)
        // A block cut off before its end gives no moves and does not stay in the result.
        let cutOff = MoveBrief.extract("Text.\n\n```moves\n[{\"item\":\"1A2B")
        XCTAssertEqual(cutOff.text, "Text.")
        XCTAssertTrue(cutOff.moves.isEmpty)
    }

    /// A hand-off's moves come in through submit_result, which takes them only when they were asked for.
    func testMovesAreReadFromAHandoff() throws {
        let input: [String: Any] = ["summary": "x", "result_markdown": "y", "done": true,
                                    "moves": [["item": "1A2B3C4D", "under": "top", "after": "first"]]]
        XCTAssertEqual(HandoffResult.parse(input).moves, [OutlineMove(item: "1A2B3C4D", under: .top, place: .first)])
        XCTAssertNil((HandoffResult.schema()["properties"] as? [String: Any])?["moves"])
        XCTAssertNotNil((HandoffResult.schema(moves: true)["properties"] as? [String: Any])?["moves"])
        XCTAssertNoThrow(try JSONSerialization.data(withJSONObject: ClaudeRequest.handoffBody(model: "m", system: "s", prompt: "p", serverTools: false, moves: true)))
    }

    /// The moves are made in order, as the AI; what cannot be done is skipped; a move can be undone.
    func testMovesAreMadeInTheOutline() throws {
        let c = try makeContainer(); let s = Store(c.mainContext)
        let p = s.create(title: "P")
        let a = s.create(title: "A", parentID: p.id)
        let b = s.create(title: "B", parentID: p.id)
        let d = s.create(title: "D", parentID: p.id)
        let q = s.create(title: "Q")
        s.save()
        func ref(_ n: Node) -> String { WeaveLinks.ref(n.id) }
        // A new order under P: D, B, A. A is already last by the time its move comes, so two moves are made.
        let sorted = s.applyMoves([
            OutlineMove(item: ref(d), under: .item(ref(p)), place: .first),
            OutlineMove(item: ref(b), under: .item(ref(p)), place: .after(ref(d))),
            OutlineMove(item: ref(a), under: .item(ref(p)), place: .after(ref(b))),
        ])
        XCTAssertEqual(sorted, 2)
        XCTAssertEqual(s.children(of: p.id).map(\.title), ["D", "B", "A"])
        // Under another item, and to the top level.
        let placed = s.applyMoves([
            OutlineMove(item: ref(a), under: .item(ref(q)), place: .last),
            OutlineMove(item: ref(b), under: .top, place: .first),
        ])
        XCTAssertEqual(placed, 2)
        XCTAssertEqual(s.children(of: q.id).map(\.title), ["A"])
        XCTAssertEqual(s.projects().map(\.title), ["B", "P", "Q"])
        // Skipped: an id that fits no item, an item into its own subtree, an item after itself.
        let skipped = s.applyMoves([
            OutlineMove(item: "0000000Z", under: .top, place: .last),
            OutlineMove(item: ref(p), under: .item(ref(d)), place: .last),
            OutlineMove(item: ref(d), under: .same, place: .after(ref(d))),
        ])
        XCTAssertEqual(skipped, 0)
        XCTAssertEqual(s.children(of: p.id).map(\.title), ["D"])
        // The move is the AI's, and can be undone.
        let entry = try XCTUnwrap(s.activity(for: a.id).first { $0.action == "move" })
        XCTAssertEqual(entry.actor, .ai)
        try s.applyUndo(entry)
        XCTAssertEqual(s.children(of: p.id).map(\.title), ["D", "A"])
    }

    /// The model is shown the outline with an id on each item, the item in question marked.
    func testTheOutlineIsShownWithIds() throws {
        let c = try makeContainer(); let s = Store(c.mainContext)
        let p = s.create(title: "Trip")
        let item = s.create(title: "Pack", parentID: p.id)
        _ = s.createQuickNote(title: "Sunscreen")
        s.save()
        let map = MoveBrief.map(store: s, focus: item.id)
        XCTAssertTrue(map.contains("[\(WeaveLinks.ref(p.id))] Trip"))
        XCTAssertTrue(map.contains("  [\(WeaveLinks.ref(item.id))] Pack   <- this item"))
        XCTAssertTrue(map.contains("Sunscreen"))
        let text = PromptBrief.prompt(item: item, ask: "Move this to the top", store: s, outline: MoveBrief.section(store: s, focus: item.id))
        XCTAssertTrue(text.contains("The whole outline, with an id on each item."))
        XCTAssertTrue(text.contains("Move this to the top"))
        XCTAssertTrue(MoveBrief.block(tool: false).contains("labelled moves"))
        XCTAssertTrue(MoveBrief.block(tool: true).contains("submit_result"))
    }
}
