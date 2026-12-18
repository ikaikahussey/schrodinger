import XCTest
import SwiftData
@testable import Schrodinger

/// Files, photos and links dragged onto the app.
@MainActor
final class FileDropTests: XCTestCase {
    func makeContainer() throws -> ModelContainer {
        let schema = Schema([Node.self, Proposal.self, ActivityEntry.self, Digest.self, WorkspaceFile.self, HarnessRun.self, Attachment.self])
        return try ModelContainer(for: schema, configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
    }

    func testDroppedThingsGoOnTheItem() throws {
        let c = try makeContainer(); let s = Store(c.mainContext)
        let item = s.create(title: "Trip")
        XCTAssertNil(DropImport.take(.file(name: "plan.pdf", data: Data("x".utf8)), to: item.id, store: s).noteID)
        XCTAssertNil(DropImport.take(.link("https://example.com/fares"), to: item.id, store: s).problem)
        let got = s.attachments(for: item.id)
        XCTAssertEqual(got.map(\.kind), [.file, .link])
        XCTAssertEqual(got.first?.urlString, "plan.pdf")
        // A picture that is not one is refused, and nothing is added.
        XCTAssertNotNil(DropImport.take(.photo(Data("not an image".utf8)), to: item.id, store: s).problem)
        XCTAssertEqual(s.attachments(for: item.id).count, 2)
        XCTAssertEqual(DropImport.take(.problem("Nope"), to: item.id, store: s).problem, "Nope")
    }

    func testWithNoItemEachDropIsAQuickNote() throws {
        let c = try makeContainer(); let s = Store(c.mainContext)
        let got = DropImport.take(.file(name: "Minutes.docx", data: Data("x".utf8)), to: nil, store: s)
        let id = try XCTUnwrap(got.noteID)
        let note = try XCTUnwrap(s.node(id))
        XCTAssertTrue(note.isQuickNote)
        XCTAssertEqual(note.title, "Minutes")
        XCTAssertEqual(s.attachments(for: id).first?.urlString, "Minutes.docx")
        let link = try XCTUnwrap(DropImport.take(.link("https://www.example.com/a"), to: nil, store: s).noteID)
        XCTAssertEqual(s.node(link)?.title, "example.com")
        // Nothing usable: no empty note is made.
        let before = s.children(of: Node.quickNotesID).count
        XCTAssertNotNil(DropImport.take(.link("not a link"), to: nil, store: s).problem)
        XCTAssertEqual(s.children(of: Node.quickNotesID).count, before)
        // An item that no longer exists: a quick note instead.
        XCTAssertNotNil(DropImport.take(.link("example.com"), to: UUID(), store: s).noteID)
    }

    func testReadingAndNaming() throws {
        XCTAssertEqual(DropImport.read(URL(string: "https://example.com")!), .link("https://example.com"))
        if case .problem = DropImport.read(URL(string: "ftp://example.com/x")!) {} else { XCTFail("ftp is not taken") }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let f = dir.appendingPathComponent("notes.txt")
        try Data("hi".utf8).write(to: f)
        XCTAssertEqual(DropImport.read(f), .file(name: "notes.txt", data: Data("hi".utf8)))
        XCTAssertEqual(DropImport.fileName(suggested: "Report", ext: "pdf", fallback: "tmp123"), "Report.pdf")
        XCTAssertEqual(DropImport.fileName(suggested: "Report.pdf", ext: "pdf", fallback: "tmp123"), "Report.pdf")
        XCTAssertEqual(DropImport.fileName(suggested: nil, ext: "pdf", fallback: "tmp.pdf"), "tmp.pdf")
    }
}
