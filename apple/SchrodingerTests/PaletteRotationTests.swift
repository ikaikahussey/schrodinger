import XCTest
@testable import Schrodinger

/// The trending palettes and which one shows on a day (Shared/ColorSuite.swift, Shared/TrendingPalettes.swift).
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

    func testANewPaletteEachDayThroughTheWholeSuite() {
        let r = PaletteRotation(rotates: true, index: 2, day: 100)
        XCTAssertEqual((100..<105).map { r.current(on: $0, count: 4) }, [2, 3, 0, 1, 2])
        XCTAssertEqual(r.current(on: 97, count: 4), 3, "a clock set back still gives a palette")
        XCTAssertEqual(PaletteRotation(rotates: false, index: 2, day: 100).current(on: 900, count: 4), 2)
        XCTAssertEqual(PaletteRotation(rotates: false, index: 9, day: 0).current(on: 0, count: 4), 1, "a shorter suite")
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
