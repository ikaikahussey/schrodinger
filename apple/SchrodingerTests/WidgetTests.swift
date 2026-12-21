import XCTest
import SwiftData
@testable import Schrodinger

@MainActor
final class WidgetTests: XCTestCase {
    /// Held for the whole test: a context whose container is gone traps on its next fetch.
    private var container: ModelContainer?

    func makeStore() throws -> (ModelContainer, Store) {
        let schema = Schema([Node.self, Proposal.self, ActivityEntry.self, Digest.self, WorkspaceFile.self, HarnessRun.self, Attachment.self])
        let c = try ModelContainer(for: schema, configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
        container = c
        return (c, Store(c.mainContext))
    }

    func testSnapshotKeepsOutlineOrderThenQuickNotes() throws {
        let (_, s) = try makeStore()
        let home = s.create(title: "Home")
        let garden = s.create(title: "Garden", parentID: home.id)
        _ = s.create(title: "Plant", parentID: garden.id)
        _ = s.create(title: "Call", parentID: home.id)
        let work = s.create(title: "Work")
        _ = s.createQuickNote(title: "Jot")
        s.addLink("example.com", to: work.id)
        let snap = WidgetPublisher.snapshot(of: s, levelColors: ["CC5803"])
        XCTAssertEqual(snap.items.map(\.title), ["Home", "Garden", "Plant", "Call", "Work", "Jot"])
        XCTAssertEqual(snap.item(home.id)?.childCount, 2)
        XCTAssertEqual(snap.item(work.id)?.attachmentCount, 1)
        XCTAssertEqual(snap.levelColors, ["CC5803"])
        XCTAssertEqual(snap.depth(of: garden.id), 1)
    }

    func testOutlineRowsIndentDepthCollapseAndDone() throws {
        let (_, s) = try makeStore()
        let home = s.create(title: "Home")
        let garden = s.create(title: "Garden", parentID: home.id)
        let plant = s.create(title: "Plant", parentID: garden.id)
        let fence = s.create(title: "Fence", parentID: garden.id)
        s.update(fence) { $0.state = .done }
        let snap = WidgetPublisher.snapshot(of: s)
        // Whole outline, done items hidden.
        XCTAssertEqual(snap.outlineRows(root: nil, showDone: false).map(\.item.title), ["Home", "Garden", "Plant"])
        XCTAssertEqual(snap.outlineRows(root: nil, showDone: true).map(\.item.title), ["Home", "Garden", "Plant", "Fence"])
        // Zoomed into Home: its children at indent 0, at outline level 1.
        let rows = snap.outlineRows(root: home.id, showDone: false)
        XCTAssertEqual(rows.map(\.item.title), ["Garden", "Plant"])
        XCTAssertEqual(rows.map(\.indent), [0, 1])
        XCTAssertEqual(rows.map(\.level), [1, 2])
        // Depth limit.
        XCTAssertEqual(snap.outlineRows(root: nil, depth: 1, showDone: false).map(\.item.title), ["Home"])
        // A done parent with an open child stays.
        s.update(garden) { $0.state = .done }
        let snap2 = WidgetPublisher.snapshot(of: s)
        XCTAssertEqual(snap2.outlineRows(root: home.id, showDone: false).map(\.item.title), ["Garden", "Plant"])
        // Collapsed items do not list their children.
        garden.collapsed = true
        XCTAssertEqual(WidgetPublisher.snapshot(of: s).outlineRows(root: home.id, showDone: false).map(\.item.title), ["Garden"])
        XCTAssertTrue(snap.isInSubtree(plant.id, of: home.id))
        XCTAssertFalse(snap.isInSubtree(home.id, of: garden.id))
    }

    func testUpcomingAndQuickNotes() throws {
        let (_, s) = try makeStore()
        let p = s.create(title: "P")
        let later = s.create(title: "Later", parentID: p.id, due: Date().addingTimeInterval(86400 * 3))
        _ = s.create(title: "Soon", parentID: p.id, due: Date().addingTimeInterval(3600))
        let done = s.create(title: "Done", parentID: p.id, due: Date())
        s.update(done) { $0.state = .done }
        let note = s.createQuickNote(title: "Note")
        note.due = Date()
        let snap = WidgetPublisher.snapshot(of: s)
        XCTAssertEqual(snap.upcomingRows().map(\.item.title), ["Soon", "Later"])
        XCTAssertEqual(snap.quickNoteRows(showDone: false).map(\.item.title), ["Note"])
        XCTAssertEqual(snap.upcomingRows().last?.id, later.id)
    }

    func testApplyOpsChecksOffAndIsIdempotent() throws {
        let (_, s) = try makeStore()
        let p = s.create(title: "P")
        let a = s.create(title: "A", parentID: p.id)
        let ops = [WidgetOp(kind: .setDone, itemID: a.id), WidgetOp(kind: .setDone, itemID: UUID())]
        XCTAssertEqual(WidgetPublisher.apply(ops, to: s), 1)
        XCTAssertEqual(a.state, .done)
        XCTAssertEqual(WidgetPublisher.apply(ops, to: s), 0)   // already done; the missing item is skipped
        XCTAssertEqual(WidgetPublisher.apply([WidgetOp(kind: .setNotDone, itemID: a.id)], to: s), 1)
        XCTAssertEqual(a.state, .todo)
        XCTAssertEqual(s.lastActivity(for: a.id)?.detail, "marked not done on the widget")
    }

    func testSnapshotEncodingRoundTripsAndToggles() throws {
        let (_, s) = try makeStore()
        let p = s.create(title: String(repeating: "x", count: 400))
        var snap = WidgetPublisher.snapshot(of: s)
        XCTAssertEqual(snap.items.first?.title.count, WidgetSnapshot.maxTitle)
        let data = try XCTUnwrap(snap.encoded())
        XCTAssertEqual(WidgetSnapshot.decode(data), snap)
        XCTAssertTrue(snap.setDone(p.id, true))
        XCTAssertEqual(snap.item(p.id)?.isDone, true)
        XCTAssertFalse(snap.setDone(UUID(), true))
    }

    func testSnapshotFromAnOlderAppStillReads() throws {
        // Written before the snapshot carried the app's display mode and tile shape.
        let old = #"{"generated":0,"items":[],"levelColors":["CC5803"],"truncated":0}"#
        let snap = try XCTUnwrap(WidgetSnapshot.decode(Data(old.utf8)))
        XCTAssertNil(snap.display)
        XCTAssertEqual(snap.levelColors, ["CC5803"])
        var now = snap
        now.display = "console"; now.tileShape = "tessellation"; now.darkTheme = true
        XCTAssertEqual(WidgetSnapshot.decode(try XCTUnwrap(now.encoded()))?.display, "console")
    }

    func testWidgetLinks() {
        let id = UUID()
        XCTAssertEqual(WidgetLink.target(of: WidgetLink.item(id)), .item(id))
        XCTAssertEqual(WidgetLink.target(of: WidgetLink.newNote), .newNote)
        XCTAssertEqual(WidgetLink.target(of: WidgetLink.app), .app)
        XCTAssertNil(WidgetLink.target(of: URL(fileURLWithPath: "/tmp/x.txt")))
        XCTAssertNil(WidgetLink.target(of: URL(string: "https://example.com")!))
    }

    // MARK: Console Clock widget

    func testConsoleClockTicksTurnOverOnTheMinute() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Pacific/Honolulu")!
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 21, hour: 8, minute: 16, second: 33))!
        let ticks = ConsoleClock.ticks(from: now, minutes: 60, calendar: cal)
        XCTAssertEqual(ticks.count, 61)
        XCTAssertEqual(ticks[0], now)
        XCTAssertEqual(ticks[1], cal.date(from: DateComponents(year: 2026, month: 12, day: 21, hour: 8, minute: 17))!)
        XCTAssertEqual(ticks.last, cal.date(from: DateComponents(year: 2026, month: 12, day: 21, hour: 9, minute: 16))!)
        XCTAssertEqual(Set(ticks.dropFirst().map { cal.component(.second, from: $0) }), [0])
        XCTAssertEqual(ConsoleClock.ticks(from: now, minutes: 1, calendar: cal).count, 2)
    }

    func testConsoleClockTimeAndDate() throws {
        let hst = TimeZone(identifier: "Pacific/Honolulu")!
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = hst
        let evening = cal.date(from: DateComponents(year: 2026, month: 12, day: 21, hour: 18, minute: 5))!
        let us = Locale(identifier: "en_US")
        let t = ConsoleClock.time(evening, locale: us, timeZone: hst)
        XCTAssertEqual(t.clock, "6:05")
        XCTAssertEqual(t.period, "PM")
        let uk = ConsoleClock.time(evening, locale: Locale(identifier: "en_GB"), timeZone: hst)
        XCTAssertEqual(uk.clock, "18:05")
        XCTAssertNil(uk.period)
        XCTAssertEqual(ConsoleClock.weekday(evening, locale: us, timeZone: hst), "MONDAY")
        XCTAssertEqual(ConsoleClock.day(evening, locale: us, timeZone: hst), "DEC 21 2026")
    }

    func testCalendarLinkGoesThroughTheAppToCalendar() throws {
        let day = Date(timeIntervalSinceReferenceDate: 788_000_000)
        let link = WidgetLink.calendar(day)
        XCTAssertEqual(link.absoluteString, "schrodinger://calendar/788000000")
        XCTAssertEqual(WidgetLink.target(of: link), .calendar(day))
        XCTAssertEqual(WidgetLink.calendarApp(day).absoluteString, "calshow:788000000")
        // The other links are unchanged.
        XCTAssertEqual(WidgetLink.target(of: WidgetLink.newNote), .newNote)
        XCTAssertEqual(WidgetLink.target(of: WidgetLink.app), .app)
    }
}
