import XCTest
import SwiftUI
@testable import Schrodinger

/// Text on an item's screen: white on a dark color, black on a light one.
@MainActor
final class PageInkTests: XCTestCase {
    private let pale = Color(hex: "FBF0D9"), maroon = Color(hex: "520000"), blue = Color(hex: "8FB8DE")

    func testDarkItemOnALightPalette() {
        XCTAssertEqual(PanelPalette.scheme(on: TileNest.screen([], canvas: pale, dark: false)), .light)
        XCTAssertEqual(PanelPalette.scheme(on: TileNest.screen([maroon], canvas: pale, dark: false)), .dark)
        XCTAssertEqual(PanelPalette.scheme(on: TileNest.screen([blue], canvas: pale, dark: false)), .light)
    }

    func testLightItemOnADarkPalette() {
        XCTAssertEqual(PanelPalette.scheme(on: TileNest.screen([pale], canvas: Color(hex: "0A0A12"), dark: true)), .light)
    }

    /// Each item's color lies over the ones above it, so the last one counts most, and all of them count.
    func testScreenIsEveryLayer() {
        let env = EnvironmentValues()
        let two = TileNest.screen([maroon, blue], canvas: pale, dark: false).resolve(in: env)
        let one = TileNest.screen([blue], canvas: pale, dark: false).resolve(in: env)
        XCTAssertLessThan(two.green, one.green)
        XCTAssertEqual(PanelPalette.scheme(on: TileNest.screen([blue, maroon], canvas: pale, dark: false)), .dark)
    }

    /// On every item color of every palette the chosen text reads (WCAG large text: 3).
    func testReadsOnEveryPalette() {
        for s in TrendingPalettes.all {
            for hex in s.items {
                let c = TileNest.screen([Color(hex: hex)], canvas: Color(hex: s.canvas), dark: s.dark).resolve(in: EnvironmentValues())
                let l = 0.2126 * Double(c.linearRed) + 0.7152 * Double(c.linearGreen) + 0.0722 * Double(c.linearBlue)
                let contrast = PanelPalette.scheme(on: Color(c)) == .dark ? 1.05 / (l + 0.05) : (l + 0.05) / 0.05
                XCTAssertGreaterThanOrEqual(contrast, 3, "\(s.name) \(hex)")
            }
        }
    }
}
