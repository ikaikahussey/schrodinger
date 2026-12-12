import XCTest
import SwiftData
@testable import Schrodinger

/// The AI putting files on an item and flagging items for deletion.
@MainActor
final class FilesAndFlagsTests: XCTestCase {
    func makeContainer() throws -> ModelContainer {
        let schema = Schema([Node.self, Proposal.self, ActivityEntry.self, Digest.self, WorkspaceFile.self, HarnessRun.self, Attachment.self])
        return try ModelContainer(for: schema, configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
    }

    /// A prompt's reply: the files are read and taken out of the result.
    func testFilesAreReadFromAReply() {
        let reply = "Here is the table.\n\n<<<file: plan/guests.csv\nname,seat\nAna,1\n<<<end file\n\nAnd a note.\n\n<<<file: \"notes.md\"\n# Notes\n```swift\nlet x = 1\n```\n<<<end file"
        let read = FileBrief.extract(reply)
        XCTAssertEqual(read.text, "Here is the table.\n\nAnd a note.")
        XCTAssertEqual(read.files, [
            AIFile(name: "guests.csv", content: "name,seat\nAna,1"),
            AIFile(name: "notes.md", content: "# Notes\n```swift\nlet x = 1\n```"),
        ])
        // No file: the reply as it is.
        let plain = FileBrief.extract("Just text.")
        XCTAssertEqual(plain.text, "Just text.")
        XCTAssertTrue(plain.files.isEmpty)
        // A file cut off before its closing line is taken with what there is of it.
        let cutOff = FileBrief.extract("Text.\n<<<file: a.md\nhalf")
        XCTAssertEqual(cutOff.text, "Text.")
        XCTAssertEqual(cutOff.files, [AIFile(name: "a.md", content: "half")])
        XCTAssertEqual(FileBrief.cleanName("  "), "Untitled.md")
    }

    /// A prompt's reply: the flags block is read and taken out of the result.
    func testFlagsAreReadFromAReply() {
        let read = FlagBrief.extract("Done.\n\n```flags\n[{\"item\":\"[1a2b3c4d]\",\"reason\":\"Duplicate of Pack.\"},{\"reason\":\"x\"}]\n```")
        XCTAssertEqual(read.text, "Done.")
        XCTAssertEqual(read.flags, [DeleteFlag(item: "1A2B3C4D", reason: "Duplicate of Pack.")])
        XCTAssertTrue(FlagBrief.extract("Just text.").flags.isEmpty)
        for text in ["Clean up this list", "Remove the duplicates", "Tidy this up"] { XCTAssertTrue(FlagBrief.asked([text]), text) }
        for text in ["Write a first draft of this.", "Sort these by date"] { XCTAssertFalse(FlagBrief.asked([text]), text) }
        XCTAssertTrue(FlagBrief.block(tool: false).contains("<<<file:"))
        XCTAssertTrue(FlagBrief.block(tool: true).contains("delete_flags"))
    }

    /// A hand-off's files and flags come in through submit_result.
    func testFilesAndFlagsAreReadFromAHandoff() {
        let input: [String: Any] = ["summary": "x", "result_markdown": "y", "done": true,
                                    "files": [["name": "list.csv", "content": "a,b"], ["name": "empty.txt", "content": " "]],
                                    "delete_flags": [["item": "1A2B3C4D", "reason": "Done long ago."]]]
        let r = HandoffResult.parse(input)
        XCTAssertEqual(r.files, [AIFile(name: "list.csv", content: "a,b")])
        XCTAssertEqual(r.flags, [DeleteFlag(item: "1A2B3C4D", reason: "Done long ago.")])
        let properties = HandoffResult.schema()["properties"] as? [String: Any]
        XCTAssertNotNil(properties?["files"])
        XCTAssertNotNil(properties?["delete_flags"])
        XCTAssertNoThrow(try JSONSerialization.data(withJSONObject: ClaudeRequest.handoffBody(model: "m", system: "s", prompt: "p", serverTools: false)))
    }

    /// The AI's files go on the item as file attachments; the same file is not added twice.
    func testFilesGoOnTheItem() throws {
        let c = try makeContainer(); let s = Store(c.mainContext)
        let p = s.create(title: "P")
        let a = s.create(title: "A", parentID: p.id)
        let files = [AIFile(name: "x.csv", content: "a,b"), AIFile(name: "x.csv", content: "a,b"), AIFile(name: "e.txt", content: "")]
        XCTAssertEqual(s.addAIFiles(files, to: a), 1)
        s.save()
        let on = s.attachments(for: a.id)
        XCTAssertEqual(on.map(\.urlString), ["x.csv"])
        XCTAssertEqual(on.first?.kind, .file)
        XCTAssertEqual(on.first?.data, Data("a,b".utf8))
        XCTAssertEqual(s.addAIFiles(files, to: a), 0)
    }

    /// The result listed with an item's attachments can be deleted, and the deletion undone.
    func testAnItemsResultCanBeDeleted() throws {
        let c = try makeContainer(); let s = Store(c.mainContext)
        let p = s.create(title: "P")
        let a = s.create(title: "A", parentID: p.id)
        s.update(a) { $0.artifact = "# A\n\nText." }
        s.save()
        XCTAssertNotNil(AttachmentInfo.resultRow(title: a.title, artifact: a.artifact))
        s.removeResult(of: a); s.save()
        XCTAssertNil(a.artifact)
        XCTAssertNil(AttachmentInfo.resultRow(title: a.title, artifact: a.artifact))
        XCTAssertEqual(s.children(of: p.id).map(\.title), ["A"], "the item stays")
        let entry = try XCTUnwrap(s.activity(for: a.id).first { $0.detail == "result deleted" })
        try s.applyUndo(entry)
        XCTAssertEqual(a.artifact, "# A\n\nText.")
    }

    /// A flag deletes nothing. The owner keeps the item or deletes it, with what is under it.
    func testFlaggedItemsAreKeptOrDeletedByTheOwner() throws {
        let c = try makeContainer(); let s = Store(c.mainContext)
        let p = s.create(title: "P")
        let a = s.create(title: "A", parentID: p.id)
        let a1 = s.create(title: "A1", parentID: a.id)
        let b = s.create(title: "B", parentID: p.id)
        s.save()
        func ref(_ n: Node) -> String { WeaveLinks.ref(n.id) }
        let flagged = s.applyFlags([DeleteFlag(item: ref(a), reason: "Duplicate"), DeleteFlag(item: ref(a), reason: "again"),
                                    DeleteFlag(item: "0000000Z", reason: "no such item"), DeleteFlag(item: ref(b), reason: "Old"),
                                    DeleteFlag(item: ref(a1), reason: "Old too")])
        XCTAssertEqual(flagged, 3)
        s.save()
        XCTAssertEqual(s.children(of: p.id).count, 2, "flagging deletes nothing")
        let rows = FlaggedItem.items(from: s.inbox(), store: s)
        XCTAssertEqual(Set(rows.map(\.title)), ["A", "A1", "B"])
        let rowA = try XCTUnwrap(rows.first { $0.title == "A" })
        XCTAssertEqual(rowA.reason, "Duplicate")
        XCTAssertEqual(rowA.under, 1)
        XCTAssertEqual(FlagBox.detail(rowA), "Duplicate \u{00B7} with 1 item under it")
        XCTAssertEqual(FlagBox.askTitle(rows), "Delete 3 flagged items?")
        // Keep B: the flag closes and B stays.
        let flagB = try XCTUnwrap(s.deletionFlags().first { $0.nodeID == b.id })
        s.keepFlagged(flagB); s.save()
        XCTAssertEqual(s.deletionFlags().count, 2)
        XCTAssertEqual(s.children(of: p.id).map(\.title), ["A", "B"])
        // Delete A: A1 goes with it, and both flags close.
        let flagA = try XCTUnwrap(s.deletionFlags().first { $0.nodeID == a.id })
        s.deleteFlagged(flagA); s.save()
        XCTAssertEqual(s.children(of: p.id).map(\.title), ["B"])
        XCTAssertTrue(s.deletionFlags().isEmpty)
        XCTAssertTrue(s.inbox().filter { $0.type == .delete }.isEmpty)
        XCTAssertTrue(FlaggedItem.items(from: s.inbox(), store: s).isEmpty)
    }
}
