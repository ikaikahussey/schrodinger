import XCTest
import SwiftData
import SwiftUI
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
        XCTAssertEqual(WidgetPublisher.apply(ops, to: s), 0, "not a to-do: it has no box to check")
        XCTAssertEqual(a.state, .unset)
        s.setTodo(a, true)
        XCTAssertEqual(WidgetPublisher.apply(ops, to: s), 1)
        XCTAssertEqual(a.state, .done)
        XCTAssertEqual(WidgetPublisher.apply(ops, to: s), 0)   // already done; the missing item is skipped
        XCTAssertEqual(WidgetPublisher.apply([WidgetOp(kind: .setNotDone, itemID: a.id)], to: s), 1)
        XCTAssertEqual(a.state, .todo)
        XCTAssertEqual(s.lastActivity(for: a.id)?.detail, "box unchecked on the widget")
    }

    func testSnapshotEncodingRoundTripsAndToggles() throws {
        let (_, s) = try makeStore()
        let p = s.create(title: String(repeating: "x", count: 400))
        var snap = WidgetPublisher.snapshot(of: s)
        XCTAssertEqual(snap.items.first?.title.count, WidgetSnapshot.maxTitle)
        let data = try XCTUnwrap(snap.encoded())
        XCTAssertEqual(WidgetSnapshot.decode(data), snap)
        XCTAssertFalse(snap.setDone(p.id, true), "not a to-do")
        s.setTodo(p, true)
        snap = WidgetPublisher.snapshot(of: s)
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

    // MARK: The widget's colors and tiles, by the app's rules

    /// The widget works out an item's color from the snapshot; it is the color the app gives it.
    func testWidgetShadesAndSlotsAreTheApps() throws {
        let look = Appearance.shared
        let (palette, rotation) = (look.palette, look.rotation)
        defer { look.restore(palette: palette, rotation: rotation) }
        for index in TrendingPalettes.all.indices {
            look.choose(suite: index)
            let suite = TrendingPalettes.all[index]
            let tree = WidgetTree(WidgetSnapshot(levelColors: WidgetPublisher.levelColorHexes(), canvas: suite.canvas))
            for place in look.paletteChoices { XCTAssertEqual(tree.slot(showing: place), look.colorSlot(showing: place), suite.name) }
            for state in TaskState.allCases {
                for holder in Assignee.allCases {
                    let shade = ItemShade(state: state.rawValue, holder: holder.rawValue, top: false)
                    let want = look.itemColor(depth: 2, state: state, assignee: holder).resolve(in: EnvironmentValues())
                    let base = ColorSuite.rgb(suite.items[tree.paletteIndex(depth: 2) % suite.items.count])
                    if ItemShade.isGray(base[0], base[1], base[2]) {
                        XCTAssertEqual(Double(want.opacity), shade.grayOpacity, accuracy: 0.01, suite.name)
                    } else {
                        XCTAssertEqual(Double(want.red), shade.channel(base[0]), accuracy: 0.01, suite.name)
                        XCTAssertEqual(Double(want.green), shade.channel(base[1]), accuracy: 0.01, suite.name)
                        XCTAssertEqual(Double(want.blue), shade.channel(base[2]), accuracy: 0.01, suite.name)
                    }
                }
            }
        }
    }

    func testWidgetColorSlotsAreAnAssortment() throws {
        let (_, s) = try makeStore()
        let a = s.create(title: "A"), b = s.create(title: "B")
        let kids = (0..<4).map { s.create(title: "\($0)", parentID: b.id) }
        s.setColor(3, for: kids[2].id); s.save()
        let snap = WidgetPublisher.snapshot(of: s, levelColors: ["111111", "222222", "333333", "444444", "555555"])
        let tree = WidgetTree(snap)
        XCTAssertEqual([a, b].map { tree.slot(of: $0.id) }, [0, 1])
        XCTAssertEqual(kids.map { tree.slot(of: $0.id) }, [2, 3, 3, 5])   // counted on from B's; the third was picked
        XCTAssertEqual(tree.path(to: kids[0].id).map(\.title), ["B", "0"])
        XCTAssertTrue(tree.path(to: nil).isEmpty)
        // Top-level items have no shade of their own; the others have.
        XCTAssertEqual(ItemShade(try XCTUnwrap(tree.item(a.id))), ItemShade(state: "todo", holder: "human", top: true))
    }

    /// What is drawn inside a tile is what the widget shows when it is opened there: the same items, the same places.
    func testNestIsTheNextLevelInMiniature() throws {
        let (_, s) = try makeStore()
        let top = s.create(title: "Top")
        let big = s.create(title: "Big", parentID: top.id)
        for i in 0..<9 { _ = s.create(title: "\(i)", parentID: big.id) }
        _ = s.create(title: "Small", parentID: top.id)
        let gone = s.create(title: "Gone", parentID: top.id)
        s.update(gone) { $0.state = .done }
        let snap = WidgetPublisher.snapshot(of: s), tree = WidgetTree(snap)
        let rows = snap.outlineRows(root: top.id, depth: 1, showDone: false)
        let nest = tree.nest(under: top.id, showDone: false, limit: 6, aspect: 2)
        XCTAssertEqual(nest.map(\.weight), rows.map { WidgetTree.weight(count: $0.item.childCount) })
        XCTAssertEqual(nest.count, 2)
        XCTAssertEqual(nest[0].children.count, 6)          // the first page of what is under it
        XCTAssertTrue(nest[0].children.allSatisfy { $0.children.isEmpty })
        XCTAssertEqual(tree.nest(under: top.id, showDone: true, limit: 6, aspect: 2).map(\.done), [false, false, true])
        // In a box of the page's shape, the pieces are where the page's tiles are.
        let box = CGRect(x: 0, y: 0, width: 400, height: 200)
        let units = ConsoleDepth.arrange(nest.map(\.weight), aspect: 2)
        let pieces = TileNest.boxes(nest, aspect: 2, in: box).filter { $0.depth == 1 }
        for (unit, piece) in zip(units, pieces) {
            let r = ConsoleDepth.place(unit, in: box, gutter: TileNest.gutter)
            XCTAssertEqual(r.minX, piece.rect.minX, accuracy: 0.01)
            XCTAssertEqual(r.maxY, piece.rect.maxY, accuracy: 0.01)
        }
    }

    /// Tiles on a widget stay wide enough for a word of their title, whatever is under each.
    func testWidgetTilesAreWideEnoughToRead() {
        let levels = [[0, 6, 6, 0, 0, 0, 0, 0, 2, 0], [12, 3, 2, 0], [3, 0, 0, 0, 0, 0], Array(repeating: 0, count: 10), [0, 9, 0, 1, 25, 0, 4, 0, 0, 2]]
        // Small, medium and large: the tiles' area, how many are shown, the least width.
        for (w, h, shown, least) in [(126.0, 99.0, 4, 40.0), (306.0, 95.0, 6, 48.0), (306.0, 291.0, 10, 70.0)] {
            for counts in levels {
                let place = CGRect(x: -5, y: -5, width: w + 10, height: h + 10)
                let units = ConsoleDepth.arrange(counts.prefix(shown).map { WidgetTree.weight(count: $0) }, aspect: WidgetTree.aspect(width: w + 5, height: h + 5))
                for u in units { XCTAssertGreaterThan(ConsoleDepth.place(u, in: place, gutter: 5).width, least, "\(counts) in \(w)") }
            }
        }
        XCTAssertEqual(WidgetTree.fitted("Buy the milk", size: 12, width: 40), "Buy the milk")
        XCTAssertEqual(WidgetTree.fitted("Quarterly taxes", size: 15, width: 60), "Quarte\u{2026} taxes")
        XCTAssertEqual(WidgetTree.fitted("Schrodinger", size: 15, width: 92), "Schrodinger")
        XCTAssertEqual(WidgetTree.fitted("", size: 15, width: 0), "")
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
        XCTAssertEqual(ConsoleClock.day(evening, year: false, locale: us, timeZone: hst), "DEC 21")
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
