import XCTest
import SwiftData
@testable import Schrodinger

/// Shorter titles offered on Console tiles whose title does not fit.
@MainActor
final class TitleSuggestionTests: XCTestCase {
    private struct Canned: LanguageModelProvider {
        var name: String { "Canned" }
        let reply: String
        func draft(_ req: DraftRequest) async throws -> DraftResult { DraftResult(artifact: reply, log: []) }
        func complete(system: String, prompt: String) async throws -> String { reply }
    }

    private let long = "Call the insurance company about the claim for the roof"

    private func makeStore() throws -> (ModelContainer, Store) {
        let schema = Schema([Node.self, Proposal.self, ActivityEntry.self, Digest.self, WorkspaceFile.self, HarnessRun.self, Attachment.self])
        let c = try ModelContainer(for: schema, configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
        return (c, Store(c.mainContext))
    }

    private func makeDefaults() throws -> UserDefaults {
        let name = "TitleSuggestionTests-\(UUID().uuidString)"
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: name) }
        return try XCTUnwrap(UserDefaults(suiteName: name))
    }

    func testFit() {
        XCTAssertTrue(TileTitleFit.fits(44, room: 44))
        XCTAssertFalse(TileTitleFit.fits(66, room: 44))
        XCTAssertEqual(TileTitleFit.limit(count: 60, height: 100, room: 50), 27)
        XCTAssertEqual(TileTitleFit.limit(count: 60, height: 100, room: 5), 8, "never fewer than 8")
        XCTAssertEqual(TileTitleFit.limit(count: 6, height: 100, room: 90), 5, "always shorter than the title")
        let heights: [String: CGFloat] = ["Call about roof claim": 66, "Roof claim": 22]
        XCTAssertEqual(TileTitleFit.best(["Not measured", "Call about roof claim", "Roof claim"], heights: heights, room: 44), "Roof claim")
        XCTAssertNil(TileTitleFit.best(["Call about roof claim"], heights: heights, room: 44))
    }

    func testParse() {
        let reply = "Here are 3 titles:\n1. \"Call about roof claim\"\n- Roof claim.\n\nRoof claim\n\(long) today"
        XCTAssertEqual(TitleSuggestions.parse(reply, title: long), ["Call about roof claim", "Roof claim"])
        XCTAssertEqual(TitleSuggestions.parse("2026 taxes", title: "Do the 2026 taxes this week"), ["2026 taxes"], "a number that is not a list mark stays")
    }

    func testAskedOnceKeptAndDismissed() async throws {
        let d = try makeDefaults(), id = UUID()
        let t = TitleSuggestions(defaults: d, provider: Canned(reply: "Call about roof claim\nRoof claim"), available: { true })
        XCTAssertFalse(t.needs(id, title: "Buy milk", limit: 5), "short titles are left alone")
        t.ask(id, title: long, limit: 25)
        await t.worker?.value
        XCTAssertEqual(t.options(for: id, title: long), ["Call about roof claim", "Roof claim"])
        XCTAssertEqual(t.options(for: id, title: long + "s"), [], "only for the title they were made for")
        XCTAssertFalse(t.needs(id, title: long, limit: 25))
        XCTAssertTrue(t.needs(id, title: long, limit: 12), "the tile got much smaller")
        t.dismiss(id)
        let again = TitleSuggestions(defaults: d, provider: Canned(reply: ""), available: { true })
        XCTAssertEqual(again.options(for: id, title: long), [])
        XCTAssertFalse(again.needs(id, title: long, limit: 12), "turned down stays turned down")
        XCTAssertTrue(again.needs(id, title: long + " and the gutters", limit: 25))
    }

    func testNothingWithoutAppleIntelligence() throws {
        let t = TitleSuggestions(defaults: try makeDefaults(), provider: Canned(reply: "Roof claim"), available: { false })
        t.ask(UUID(), title: long, limit: 25)
        XCTAssertNil(t.worker)
        XCTAssertTrue(t.entries.isEmpty)
    }

    func testShortenKeepsTheFullTextAndUndoes() throws {
        let (c, s) = try makeStore(); _ = c
        let p = s.create(title: long + " #home")
        let n = s.create(title: long + " @keoni", parentID: p.id)
        n.notes = "Policy 12"
        s.shorten(n, from: long + " @keoni", to: "Roof claim")
        XCTAssertEqual(n.title, "Roof claim")
        XCTAssertEqual(n.notes, long + " @keoni\nPolicy 12")
        XCTAssertTrue(n.tags.contains { $0.contains("keoni") })
        s.shorten(n, from: long, to: "Other")
        XCTAssertEqual(n.title, "Roof claim", "the title has changed since")
        let id = n.id
        let entries = try c.mainContext.fetch(FetchDescriptor<ActivityEntry>(predicate: #Predicate { $0.nodeID == id }))
        try s.applyUndo(try XCTUnwrap(entries.first { $0.detail.hasPrefix("title shortened") }))
        XCTAssertEqual(n.title, long + " @keoni")
        XCTAssertEqual(n.notes, "Policy 12")
        s.shorten(p, from: p.title, to: "Roof claim")
        XCTAssertEqual(p.goal, long + " #home")
    }
}
