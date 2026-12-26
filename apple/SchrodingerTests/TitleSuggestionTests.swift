import XCTest
import SwiftData
@testable import Schrodinger

/// Shorter titles offered for items whose title is long, or cut short on its Console tile.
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
        XCTAssertEqual(t.options(for: id, title: long), ["Call the insurance company", "Call about roof claim", "Roof claim"])
        XCTAssertEqual(t.options(for: id, title: long + "s"), ["Call the insurance company"], "the model's only for the title they were made for")
        XCTAssertFalse(t.needs(id, title: long, limit: 25))
        XCTAssertTrue(t.needs(id, title: long, limit: 12), "the tile got much smaller")
        t.dismiss(id, title: long)
        let again = TitleSuggestions(defaults: d, provider: Canned(reply: ""), available: { true })
        XCTAssertEqual(again.options(for: id, title: long), [])
        XCTAssertFalse(again.needs(id, title: long, limit: 12), "turned down stays turned down")
        XCTAssertTrue(again.needs(id, title: long + " and the gutters", limit: 25))
    }

    func testAnErrorIsNotKept() async throws {
        struct Failing: LanguageModelProvider {
            var name: String { "Failing" }
            func draft(_ req: DraftRequest) async throws -> DraftResult { throw ProviderError.turnLimit }
            func complete(system: String, prompt: String) async throws -> String { throw ProviderError.unavailable("loading") }
        }
        let d = try makeDefaults(), id = UUID()
        let t = TitleSuggestions(defaults: d, provider: Failing(), available: { true })
        for _ in 0..<TitleSuggestions.tries {
            t.ask(id, title: long, limit: 25)
            XCTAssertTrue(t.worker != nil)
            await t.worker?.value
        }
        XCTAssertTrue(t.entries.isEmpty)
        t.ask(id, title: long, limit: 25)
        XCTAssertNil(t.worker, "left alone until the next launch")
        let again = TitleSuggestions(defaults: d, provider: Canned(reply: "Roof claim"), available: { true })
        again.ask(id, title: long, limit: 25)
        await again.worker?.value
        XCTAssertTrue(again.options(for: id, title: long).contains("Roof claim"))
    }

    func testNothingWithoutAppleIntelligence() throws {
        let t = TitleSuggestions(defaults: try makeDefaults(), provider: Canned(reply: "Roof claim"), available: { false })
        t.ask(UUID(), title: long, limit: 25)
        XCTAssertNil(t.worker)
        XCTAssertTrue(t.entries.isEmpty)
        // The title's own opening still is, until it is turned down.
        let id = UUID(), title = "Call the insurer: ask what the roof claim still needs"
        XCTAssertEqual(t.options(for: id, title: title).first, "Call the insurer")
        XCTAssertEqual(t.options(for: id, title: "Reorganize everything stored underneath the basement stairs"), [])
        t.dismiss(id, title: title)
        XCTAssertEqual(t.options(for: id, title: title), [])
    }

    func testOpening() {
        XCTAssertEqual(ShortTitle.opening("Call Bo. Then ask about the roof"), nil, "seven characters: too short to name it")
        XCTAssertEqual(ShortTitle.opening("Ask Dr. Kim: is the dose right"), "Ask Dr. Kim")
        XCTAssertEqual(ShortTitle.opening("Is the roof covered? Call the insurer"), "Is the roof covered?")
        XCTAssertEqual(ShortTitle.opening("Plan the trip \u{2014} flights, hotel"), "Plan the trip")
        XCTAssertEqual(ShortTitle.opening("Renew passport (bring two photos)"), "Renew passport")
        XCTAssertNil(ShortTitle.opening("After lunch, call Bo about the roof"))
        XCTAssertNil(ShortTitle.opening(long))
    }

    func testCuts() {
        XCTAssertEqual(ShortTitle.cuts("Pick up the repaired bicycle from the shop on King Street before they close on Saturday"), ["Pick up the repaired bicycle"])
        XCTAssertEqual(ShortTitle.cuts("Ask the landlord whether the kitchen sink can be replaced before the new tenants move in"), ["Ask the landlord"])
        XCTAssertEqual(ShortTitle.cuts("Send the signed lease agreement to the property manager together with the deposit receipt"), ["Send the signed lease agreement"])
        XCTAssertEqual(ShortTitle.cuts("Book a table for six people at the noodle restaurant near the harbor for next Thursday evening"), ["Book a table for six people", "Book a table"])
        XCTAssertEqual(ShortTitle.cuts("Figure out how to fix the leaking faucet in the upstairs bathroom"), ["Figure out how to fix the leaking faucet"])
        XCTAssertEqual(ShortTitle.cuts("After lunch, call Bo"), [])
    }

    func testRanked() {
        XCTAssertEqual(ShortTitle.ranked(["Roof claim", "Call the", "Call the insurance company"], for: long), ["Call the insurance company", "Roof claim"])
        let title = "Call the insurer: ask what the roof claim still needs"
        XCTAssertEqual(ShortTitle.ranked(["Insurer: roof claim", "Call the insurer"], for: title), ["Call the insurer", "Insurer: roof claim"])
    }

    func testBalance() {
        XCTAssertEqual(ShortTitle.balance(of: long, short: "Call the insurance company"), "about the claim for the roof")
        XCTAssertEqual(ShortTitle.balance(of: "Plan the trip \u{2014} flights, hotel #travel", short: "Plan the trip"), "flights, hotel #travel")
        XCTAssertEqual(ShortTitle.balance(of: "Renew passport (bring two photos)", short: "renew passport"), "(bring two photos)")
        XCTAssertEqual(ShortTitle.balance(of: long, short: "Roof claim"), long, "reworded: the sentence is kept whole")
        XCTAssertEqual(ShortTitle.balance(of: "Planning day. Plan the trip. Book it", short: "Plan"), "Planning day. Plan the trip. Book it", "not in the middle of a word")
        XCTAssertEqual(ShortTitle.balance(of: "Trip to Hilo: plan it. Ask Keoni for the car", short: "Plan trip to Hilo, it"), "Ask Keoni for the car")
        XCTAssertEqual(ShortTitle.balance(of: "Roof claim", short: "Claim roof"), "Roof claim", "no word is missing, but the order is")
    }

    func testShortenKeepsTheFullTextAndUndoes() throws {
        let (c, s) = try makeStore(); _ = c
        let p = s.create(title: long + " #home")
        let n = s.create(title: long + " @keoni", parentID: p.id)
        n.notes = "Policy 12"
        s.shorten(n, from: long + " @keoni", to: "Roof claim")
        XCTAssertEqual(n.title, "Roof claim")
        XCTAssertEqual(n.notes, long + " @keoni\nPolicy 12", "reworded, so kept whole above the notes there were")
        XCTAssertTrue(n.tags.contains { $0.contains("keoni") })
        s.shorten(n, from: long, to: "Other")
        XCTAssertEqual(n.title, "Roof claim", "the title has changed since")
        let id = n.id
        let entries = try c.mainContext.fetch(FetchDescriptor<ActivityEntry>(predicate: #Predicate { $0.nodeID == id }))
        try s.applyUndo(try XCTUnwrap(entries.first { $0.detail.hasPrefix("title shortened") }))
        XCTAssertEqual(n.title, long + " @keoni")
        XCTAssertEqual(n.notes, "Policy 12")
        s.shorten(p, from: p.title, to: "Call the insurance company")
        XCTAssertEqual(p.goal, "about the claim for the roof #home")
        XCTAssertTrue(p.tags.contains("home"))
    }
}
