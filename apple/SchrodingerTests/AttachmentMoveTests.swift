import XCTest
import SwiftData
@testable import Schrodinger

/// Moving an attachment (photo, file or web link) from one item to another.
@MainActor
final class AttachmentMoveTests: XCTestCase {
    func makeContainer() throws -> ModelContainer {
        let schema = Schema([Node.self, Proposal.self, ActivityEntry.self, Digest.self, WorkspaceFile.self, HarnessRun.self, Attachment.self])
        return try ModelContainer(for: schema, configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
    }

    func testAFileMovesToAnotherItemAndBack() throws {
        let c = try makeContainer(); let s = Store(c.mainContext)
        let a = s.create(title: "Trip"), b = s.create(title: "Budget")
        let file = s.addFile(name: "receipts.pdf", data: Data("pdf".utf8), to: a.id)
        let link = s.addLink("example.com/fares", to: a.id)!
        s.save()

        XCTAssertTrue(s.moveAttachment(file, to: b.id))
        s.save()
        XCTAssertEqual(s.attachments(for: a.id).map(\.id), [link.id])
        XCTAssertEqual(s.attachments(for: b.id).map(\.id), [file.id])
        XCTAssertEqual(file.data, Data("pdf".utf8))   // the bytes go with it
        // Both items record it.
        XCTAssertEqual(s.activity(for: a.id).first?.action, Store.moveAttachmentAction)
        XCTAssertEqual(s.activity(for: a.id).first?.detail, "receipts.pdf moved to Budget")
        let entry = try XCTUnwrap(s.activity(for: b.id).first)
        XCTAssertEqual(entry.detail, "receipts.pdf moved here from Trip")

        // Undo puts it back where it was.
        try s.applyUndo(entry)
        s.save()
        XCTAssertEqual(Set(s.attachments(for: a.id).map(\.id)), [file.id, link.id])
        XCTAssertTrue(s.attachments(for: b.id).isEmpty)
    }

    func testNothingMovesToItsOwnItemOrNowhere() throws {
        let c = try makeContainer(); let s = Store(c.mainContext)
        let a = s.create(title: "A"), b = s.create(title: "B")
        let photo = s.addPhoto(Data([1, 2, 3]), to: a.id)
        XCTAssertFalse(s.moveAttachment(photo, to: a.id))
        XCTAssertFalse(s.moveAttachment(photo, to: UUID()))
        XCTAssertEqual(photo.nodeID, a.id)
        // A link between two items is not an attachment: it is not moved.
        let itemLink = try XCTUnwrap(s.link(a.id, b.id))
        let c2 = s.create(title: "C")
        XCTAssertFalse(s.moveAttachment(itemLink, to: c2.id))
        XCTAssertEqual(itemLink.nodeID, a.id)
        XCTAssertTrue(s.activity(for: c2.id).allSatisfy { $0.action != Store.moveAttachmentAction })
    }
}
