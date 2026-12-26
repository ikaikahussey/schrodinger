import XCTest
import SwiftData
@testable import Schrodinger

/// Tags as links, and the page each leads to.
@MainActor
final class TagCollectionTests: XCTestCase {
    private func links(_ text: AttributedString) -> [String] {
        text.runs.compactMap { r in r.link.map { String(text[r.range].characters) + " " + (TagLink.tag(of: $0) ?? "-") } }
    }

    func testEachTagInATextIsALink() {
        XCTAssertEqual(links(TagLink.linked("Buy plug #Errand, ask @Keoni")), ["#Errand errand", "@Keoni @keoni"])
        XCTAssertEqual(links(TagLink.linked("#a#b")), ["#a a", "#b b"])
        XCTAssertEqual(links(TagLink.linked("C# # bob@example.com @ai @")), [])
        XCTAssertEqual(String(TagLink.linked("Buy plug #errand").characters), "Buy plug #errand", "the text is as typed")
    }

    func testALinkInNotesIsLeftAlone() throws {
        let notes = try AttributedString(markdown: "[see #one](https://example.com) and #two")
        XCTAssertEqual(links(TagLink.linked(notes)), ["see #one -", "#two two"])
    }

    func testLinksReadBack() throws {
        for tag in ["errand", "q3-budget", "@keoni", "h\u{101}lau", "\u{8CB7}\u{7269}"] {
            XCTAssertEqual(TagLink.tag(of: try XCTUnwrap(TagLink.url(tag))), tag)
        }
        XCTAssertNil(TagLink.tag(of: WidgetLink.newNote))
        XCTAssertNil(TagLink.tag(of: try XCTUnwrap(URL(string: "https://tag/errand"))))
        XCTAssertNil(TagLink.tag(of: try XCTUnwrap(URL(string: "schrodinger://tag/"))))
    }

    func testThePageListsEveryItemWithTheTag() throws {
        let schema = Schema([Node.self, Proposal.self, ActivityEntry.self, Digest.self, WorkspaceFile.self, HarnessRun.self, Attachment.self])
        let c = try ModelContainer(for: schema, configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
        let s = Store(c.mainContext)
        let biz = s.create(title: "BIZ"), life = s.create(title: "LIFE")
        let kvs = s.create(title: "KVS", parentID: biz.id)
        let plug = s.create(title: "Buy plug #errand", parentID: kvs.id)
        let sink = s.create(title: "Sink", parentID: life.id)
        s.update(sink) { $0.notes = "#Errand" }
        let dryer = s.create(title: "Dryer #errand", parentID: life.id)
        s.update(dryer) { $0.state = .done }
        _ = s.create(title: "Run errands #errands", parentID: life.id)
        let note = s.createQuickNote(title: "Tape #errand")

        let page = TagCollection(tag: "errand", nodes: s.allNodes())
        XCTAssertEqual(page.open.map(\.id), [plug.id, sink.id, note.id])
        XCTAssertEqual(page.open.map(\.path), [["BIZ", "KVS"], ["LIFE"], ["Quick notes"]])
        XCTAssertEqual(page.done.map(\.id), [dryer.id])
    }

    func testATagOpensItsPageAndAPersonTheirs() {
        let sel = Selection()
        sel.panel = .settings; sel.resultID = UUID()
        sel.openTag("errand")
        XCTAssertEqual(sel.collectionTag, "errand")
        XCTAssertEqual(sel.panel, .outline); XCTAssertNil(sel.resultID)
        sel.open(UUID())
        XCTAssertNil(sel.collectionTag, "going to an item closes the page")
        sel.openTag("@keoni")
        XCTAssertNil(sel.collectionTag)
        XCTAssertEqual(sel.personHandle, "keoni"); XCTAssertEqual(sel.panel, .people)
    }
}
