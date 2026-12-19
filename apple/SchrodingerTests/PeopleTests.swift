import XCTest
import SwiftData
@testable import Schrodinger

@MainActor
final class PeopleTests: XCTestCase {
    func makeContainer() throws -> ModelContainer {
        let schema = Schema([Node.self, Proposal.self, ActivityEntry.self, Digest.self, WorkspaceFile.self, HarnessRun.self, Attachment.self])
        return try ModelContainer(for: schema, configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
    }

    func testHandleFromName() {
        XCTAssertEqual(Person.handle(for: "Keoni Kahale", taken: []), "keoni")
        XCTAssertEqual(Person.handle(for: "Keoni Kahale", taken: ["keoni"]), "keoni-kahale")
        XCTAssertEqual(Person.handle(for: "Keoni Kahale", taken: ["keoni", "keoni-kahale"]), "keoni-kahale2")
        XCTAssertEqual(Person.handle(for: "Me", taken: []), "me2")   // a holder word is never a person
        XCTAssertEqual(Person.handle(for: "O'Brien", taken: []), "obrien")
        XCTAssertEqual(Person.handle(for: "  ", taken: []), "")
        XCTAssertEqual(Person.cleanHandle(" @Leilani_K! "), "leilani_k")
    }

    func testInitials() {
        XCTAssertEqual(Person.initials(of: "Keoni Kahale"), "KK")
        XCTAssertEqual(Person.initials(of: "leilani"), "L")
        XCTAssertEqual(Person.initials(of: "Mary Ann de la Cruz"), "MC")
        XCTAssertEqual(Person.initials(of: ""), "?")
    }

    func testHueIsStable() {
        XCTAssertEqual(Person.hue(for: "keoni"), Person.hue(for: "keoni"))
        XCTAssertTrue((0.0..<1.0).contains(Person.hue(for: "keoni")))
        XCTAssertEqual(PeopleDirectory.implicitID("keoni"), PeopleDirectory.implicitID("keoni"))
        XCTAssertNotEqual(PeopleDirectory.implicitID("keoni"), PeopleDirectory.implicitID("leilani"))
    }

    func testTagTextAddAndRemove() {
        XCTAssertEqual(PersonTagText.adding("keoni", to: ""), "@keoni")
        XCTAssertEqual(PersonTagText.adding("keoni", to: "Call about the lease"), "Call about the lease\n@keoni")
        XCTAssertEqual(PersonTagText.adding("leilani", to: "Notes\n@keoni"), "Notes\n@keoni @leilani")
        XCTAssertEqual(PersonTagText.adding("keoni", to: "with @Keoni"), "with @Keoni")   // already there
        XCTAssertEqual(PersonTagText.removing("keoni", from: "Notes\n@keoni @leilani"), "Notes\n@leilani")
        XCTAssertEqual(PersonTagText.removing("keoni", from: "Lunch with @Keoni today"), "Lunch with today")
        XCTAssertEqual(PersonTagText.removing("keoni", from: "Notes\n@keoni"), "Notes")
        // Another tag that starts the same, and an email address, are left alone; so are indented lines elsewhere.
        XCTAssertEqual(PersonTagText.removing("keoni", from: "@keoni-k and keoni@example.com"), "@keoni-k and keoni@example.com")
        XCTAssertEqual(PersonTagText.removing("keoni", from: "  - item\n@keoni"), "  - item")
        XCTAssertEqual(PersonTagText.replacing("keoni", with: "keoni-k", in: "Call @keoni, then @Keoni again"), "Call @keoni-k, then @keoni-k again")
    }

    func testAttachDetachAndDirectory() throws {
        let c = try makeContainer(); let s = Store(c.mainContext)
        let p = s.create(title: "Project")
        let a = s.create(title: "Draft the letter", parentID: p.id)
        let b = s.create(title: "Call @mele", parentID: p.id)
        let keoni = try XCTUnwrap(s.addPerson(name: "Keoni Kahale", email: "k@example.com"))
        XCTAssertEqual(keoni.handle, "keoni")
        s.attach("keoni", to: a)
        XCTAssertEqual(a.people, ["keoni"])
        XCTAssertTrue(a.notes.contains("@keoni"))
        XCTAssertEqual(a.title, "Draft the letter")
        s.attach("keoni", to: p)   // a top-level item: its goal
        XCTAssertTrue(p.goal.contains("@keoni"))
        s.save()

        let dir = s.peopleDirectory()
        XCTAssertEqual(dir.people.map(\.handle), ["keoni", "mele"])   // Keoni Kahale, then the tagged-only mele
        XCTAssertTrue(dir.isStored("keoni"))
        XCTAssertFalse(dir.isStored("mele"))
        XCTAssertEqual(dir.people(on: b).map(\.handle), ["mele"])
        XCTAssertEqual(s.items(tagging: "keoni").map(\.id).sorted { $0.uuidString < $1.uuidString }, [p.id, a.id].sorted { $0.uuidString < $1.uuidString })

        s.detach("keoni", from: a)
        XCTAssertTrue(a.people.isEmpty)
        s.detach("mele", from: b)   // also from the title
        XCTAssertEqual(b.title, "Call")
    }

    func testAddingSomeoneAlreadyTaggedKeepsTheirHandle() throws {
        let c = try makeContainer(); let s = Store(c.mainContext)
        _ = s.create(title: "Ask @mele")
        let mele = try XCTUnwrap(s.addPerson(name: "Mele Akana", handle: "mele"))
        XCTAssertEqual(mele.handle, "mele")
        // From the name alone, the taken handle is skipped.
        let other = try XCTUnwrap(s.addPerson(name: "Mele"))
        XCTAssertEqual(other.handle, "mele2")
    }

    func testRenamingAHandleRetagsItems() throws {
        let c = try makeContainer(); let s = Store(c.mainContext)
        let n = s.create(title: "Lunch with @keoni")
        var keoni = try XCTUnwrap(s.addPerson(name: "Keoni", handle: "keoni"))
        let leilani = try XCTUnwrap(s.addPerson(name: "Leilani"))
        keoni.handle = "kk"
        XCTAssertTrue(s.updatePerson(keoni))
        XCTAssertEqual(n.title, "Lunch with @kk")
        keoni.handle = leilani.handle
        XCTAssertFalse(s.updatePerson(keoni))   // someone else's
        keoni.handle = "ai"
        XCTAssertFalse(s.updatePerson(keoni))   // a holder word
        XCTAssertEqual(s.storedPeople().first { $0.id == keoni.id }?.handle, "kk")
    }

    func testDeletePerson() throws {
        let c = try makeContainer(); let s = Store(c.mainContext)
        let n = s.create(title: "Call @keoni")
        let keoni = try XCTUnwrap(s.addPerson(name: "Keoni", handle: "keoni"))
        s.deletePerson(keoni.id, untag: false)
        XCTAssertTrue(s.storedPeople().isEmpty)
        XCTAssertEqual(n.people, ["keoni"])   // still tagged, so still listed
        XCTAssertFalse(s.peopleDirectory().isStored("keoni"))
        let again = try XCTUnwrap(s.addPerson(name: "Keoni", handle: "keoni"))
        s.deletePerson(again.id, untag: true)
        XCTAssertTrue(n.people.isEmpty)
    }

    func testPersonJSONRoundTripAndOldFiles() throws {
        let p = Person(handle: "keoni", name: "Keoni", email: "k@example.com", photo: Data([1, 2, 3]))
        let back = try XCTUnwrap(Person(json: p.json))
        XCTAssertEqual([back.handle, back.name, back.email], [p.handle, p.name, p.email])
        XCTAssertEqual(back.id, p.id)
        XCTAssertEqual(back.photo, p.photo)
        let old = try XCTUnwrap(Person(json: #"{"handle":"mele"}"#))
        XCTAssertEqual(old.displayName, "mele")
        XCTAssertNil(Person(json: #"{"name":"no handle"}"#))
    }

    func testFilter() {
        let people = [Person(handle: "keoni", name: "Keoni Kahale", organization: "DLNR"), Person(handle: "mele", name: "Mele Akana")]
        XCTAssertEqual(PeopleSheetLogic.filter(people, query: "").count, 2)
        XCTAssertEqual(PeopleSheetLogic.filter(people, query: "dlnr").map(\.handle), ["keoni"])
        XCTAssertEqual(PeopleSheetLogic.filter(people, query: "@mele").map(\.handle), ["mele"])
        XCTAssertEqual(PeopleSheetLogic.filter(people, query: "mele kahale").count, 0)
    }
}
