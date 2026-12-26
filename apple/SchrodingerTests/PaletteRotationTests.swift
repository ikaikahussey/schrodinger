import XCTest
@testable import Schrodinger

/// The palettes on offer and which one shows on a day (Shared/ColorSuite, WebPalettes, TrendingPalettes).
final class PaletteRotationTests: XCTestCase {
    func testEveryPaletteReadsOnItsPage() {
        let all = TrendingPalettes.all
        XCTAssertEqual(Set(all.map(\.id)).count, all.count)
        XCTAssertEqual(Set(all.map(\.name)).count, all.count)
        for s in all {
            XCTAssertTrue(s.hexes.allSatisfy { $0.count == 6 && UInt32($0, radix: 16) != nil }, s.name)
            XCTAssertGreaterThanOrEqual(s.items.count, 4, s.name)
            XCTAssertEqual(Set(s.items).count, s.items.count, s.name)
            for c in s.items { XCTAssertGreaterThanOrEqual(ColorSuite.contrast(c, s.canvas), ColorSuite.minContrast, "\(s.name) \(c)") }
            // Text is black or white by the page: it must read.
            XCTAssertGreaterThan(ColorSuite.contrast(s.dark ? "FFFFFF" : "000000", s.canvas), 7, s.name)
        }
        XCTAssertTrue(all.contains(where: \.dark) && all.contains { !$0.dark })
    }

    func testLevelsGoThroughEveryColor() {
        for n in 1...12 {
            let step = ColorSuite.levelStep(count: n)
            XCTAssertEqual(Set((0..<n).map { $0 * step % n }).count, n, "\(n) colors")
        }
    }

    private let all = TrendingPalettes.all

    func testAnotherPaletteEachDay() {
        var r = PaletteRotation(shown: all[2], day: 100)
        r.advance(to: 100, options: all)
        XCTAssertEqual(r.shown, all[2], "the same day changes nothing")
        for day in 101..<140 {
            let last = r.shown
            r.advance(to: day, options: Array(all[0..<6]))
            XCTAssertNotEqual(r.shown, last)
        }
        r.advance(to: -3, options: all)
        XCTAssertEqual(r.day, -3, "a clock set back still gives a palette")
        let last = r.shown
        r.advance(to: 5, options: [])
        XCTAssertEqual(r.shown, last)
        r.rotates = false
        r.advance(to: 900, options: all)
        XCTAssertEqual(r.shown, last, "held")
    }

    func testFiveNewPlacesADay() {
        XCTAssertEqual(WebPalettes.places(on: 0, count: 12), [0, 1, 2, 3, 4])
        XCTAssertEqual(WebPalettes.places(on: 2, count: 12), [10, 11, 0, 1, 2])
        XCTAssertEqual(WebPalettes.places(on: -1, count: 12), [7, 8, 9, 10, 11])
        XCTAssertEqual(WebPalettes.places(on: 9, count: 3).count, 3)
        XCTAssertEqual(WebPalettes.places(on: 9, count: 0), [])
    }

    func testWebListKeepsOnlyUsablePalettes() throws {
        let good = ["#69d2e7", "#a7dbd8", "#e0e4cc", "#f38630", "#fa6900"]
        let more = (1...5).map { ["#1\($0)2233", "#cc3344", "#33aa66", "#eecc44", "#4488ee"] }
        let bad = [["#111111", "#555555", "#999999", "#cccccc", "#ffffff"], ["#zzzzzz", "#cc3344", "#33aa66", "#eecc44"], ["#cc3344"], good]
        let list = try XCTUnwrap(WebPalettes.parse(JSONEncoder().encode([good] + bad + more)))
        XCTAssertEqual(list.count, 6)
        XCTAssertEqual(list[0], ["69D2E7", "A7DBD8", "E0E4CC", "F38630", "FA6900"])
        XCTAssertNil(WebPalettes.parse(Data("404: Not Found".utf8)))
        XCTAssertEqual(WebPalettes.name(list[0]), "Orange & Teal")
    }

    func testAKeptPaletteComesBackWhole() throws {
        let s = all[3]
        XCTAssertEqual(try JSONDecoder().decode(ColorSuite.self, from: JSONEncoder().encode(s)), s)
        let r = PaletteRotation(rotates: false, shown: s, day: 7)
        XCTAssertEqual(try JSONDecoder().decode(PaletteRotation.self, from: JSONEncoder().encode(r)), r)
    }

    func testTheDayTurnsAtLocalMidnight() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Pacific/Honolulu")!
        func at(_ d: Int, _ h: Int, _ m: Int) -> Int {
            PaletteRotation.dayNumber(cal.date(from: DateComponents(year: 2026, month: 12, day: d, hour: h, minute: m))!, calendar: cal)
        }
        XCTAssertEqual(at(25, 0, 0), at(25, 23, 59))
        XCTAssertEqual(at(26, 0, 0), at(25, 23, 59) + 1)
    }
}
