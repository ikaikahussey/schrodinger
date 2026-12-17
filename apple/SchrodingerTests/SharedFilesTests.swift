import XCTest
import SwiftData
@testable import Schrodinger

/// Files shared to the app from the share sheet (or Open With on the Mac) become quick notes with the file attached.
@MainActor
final class SharedFilesTests: XCTestCase {
    func makeContainer() throws -> ModelContainer {
        let schema = Schema([Node.self, Proposal.self, ActivityEntry.self, Digest.self, WorkspaceFile.self, HarnessRun.self, Attachment.self])
        return try ModelContainer(for: schema, configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
    }

    private func tempFile(_ name: String, _ contents: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(name)
        try Data(contents.utf8).write(to: url)
        return url
    }

    func testASharedFileBecomesAQuickNoteWithTheFile() throws {
        let c = try makeContainer()
        let s = Store(c.mainContext)
        let url = try tempFile("Trip plan.pdf", "%PDF-1.4 test")
        let got = SharedFiles.receive(url, store: s)
        s.save()
        XCTAssertNil(got.problem)
        let id = try XCTUnwrap(got.noteID)
        XCTAssertEqual(s.quickNotes().map(\.id), [id])
        XCTAssertEqual(s.quickNotes().first?.title, "Trip plan")
        let files = s.attachments(for: id)
        XCTAssertEqual(files.count, 1)
        XCTAssertEqual(files.first?.kindRaw, Attachment.Kind.file.rawValue)
        XCTAssertEqual(files.first?.urlString, "Trip plan.pdf")
        XCTAssertEqual(files.first?.data, Data("%PDF-1.4 test".utf8))
        // A file outside Documents/Inbox is the sender's: it is left where it was.
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
    }

    func testAFolderOrMissingFileIsNotTaken() throws {
        let c = try makeContainer()
        let s = Store(c.mainContext)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let a = SharedFiles.receive(folder, store: s)
        XCTAssertNil(a.noteID)
        XCTAssertNotNil(a.problem)
        let b = SharedFiles.receive(folder.appendingPathComponent("gone.txt"), store: s)
        XCTAssertNil(b.noteID)
        XCTAssertNotNil(b.problem)
        XCTAssertTrue(s.quickNotes().isEmpty)
    }

    func testTitles() {
        XCTAssertEqual(SharedFiles.title(for: "Receipt.jpeg"), "Receipt")
        XCTAssertEqual(SharedFiles.title(for: "archive.tar.gz"), "archive.tar")
        XCTAssertEqual(SharedFiles.title(for: ".env"), ".env")
        XCTAssertEqual(SharedFiles.title(for: "  "), "Shared file")
        XCTAssertTrue(SharedFiles.isIncomingFile(URL(fileURLWithPath: "/tmp/a.txt")))
        XCTAssertFalse(SharedFiles.isIncomingFile(URL(string: "item:1A2B3C4D")!))
    }
}
