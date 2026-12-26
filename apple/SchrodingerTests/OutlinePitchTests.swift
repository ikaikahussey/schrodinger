import XCTest
@testable import Schrodinger

final class OutlinePitchTests: XCTestCase {
    func testIndentStepsAlongMajorScale() {
        // C5 D5 E5 F5 G5 A5 B5 C6
        XCTAssertEqual((0...7).map(OutlinePitch.depth), [72, 74, 76, 77, 79, 81, 83, 84])
        XCTAssertEqual(OutlinePitch.depth(-3), 72)
    }

    func testVerticalMovesAreChromatic() {
        XCTAssertEqual(OutlinePitch.position(0, depth: 1), 74)
        XCTAssertEqual(OutlinePitch.position(1, depth: 1), 73)
        XCTAssertEqual(OutlinePitch.position(2, depth: 1), 72)
        XCTAssertEqual(OutlinePitch.row(0), 84)
        XCTAssertEqual(OutlinePitch.row(1), 83)
        XCTAssertEqual(OutlinePitch.row(500), OutlinePitch.lowest)
    }

    func testFrequency() {
        XCTAssertEqual(OutlinePitch.frequency(69), 440, accuracy: 0.001)
        XCTAssertEqual(OutlinePitch.frequency(72), 523.251, accuracy: 0.01)
    }

    /// Zoomed in, the zoomed item is drawn as a top-level item and its descendants one level in per generation.
    @MainActor func testShownDepthCountsFromTheZoomedItem() {
        XCTAssertEqual(OutlineView.shownDepth(3, zoomBase: 0), 3)   // not zoomed: the real depth
        XCTAssertEqual(OutlineView.shownDepth(2, zoomBase: 2), 0)   // the zoomed item itself
        XCTAssertEqual(OutlineView.shownDepth(4, zoomBase: 2), 2)
        XCTAssertEqual(OutlineView.shownDepth(1, zoomBase: 2), 0)   // never negative
    }

    /// The count in an item's mark: its children when they are hidden, and always for the item zoomed into.
    @MainActor func testMarkCountStaysOnTheZoomedItem() {
        XCTAssertEqual(NodeRow.markCount(children: 3, shown: false, zoomed: false), 3)
        XCTAssertEqual(NodeRow.markCount(children: 3, shown: true, zoomed: false), 0)
        XCTAssertEqual(NodeRow.markCount(children: 3, shown: true, zoomed: true), 3)
        XCTAssertEqual(NodeRow.markCount(children: 0, shown: true, zoomed: true), 0)
    }

    func testKeyboardLaysNaturalsDownThePageWithSharpsOverTheGaps() {
        let keys = XyloKeyboard.keys(count: 13, origin: CGPoint(x: 12, y: 100), length: 300)
        XCTAssertEqual(keys.map(\.note), Array(60...72))
        XCTAssertEqual(keys.map(\.sharp), [false, true, false, true, false, false, true, false, true, false, true, false, false])
        // C, D, E: one pitch apart, full length.
        XCTAssertEqual(keys[0].frame, CGRect(x: 12, y: 100, width: 300, height: 24))
        XCTAssertEqual(keys[2].frame.minY, 126)
        XCTAssertEqual(keys[4].frame.minY, 152)
        // C sharp: shorter, centered on the gap between C and D.
        XCTAssertEqual(keys[1].frame.midY, 125)
        XCTAssertEqual(keys[1].frame.height, 16)
        XCTAssertEqual(keys[1].frame.width, 174, accuracy: 0.001)
        // Sharps sit at the right end of the naturals.
        XCTAssertEqual(keys[1].frame.maxX, keys[0].frame.maxX, accuracy: 0.001)
        XCTAssertEqual(keys[1].frame.minX, 138, accuracy: 0.001)
        // E and F are neighbours, with no sharp between them.
        XCTAssertEqual(keys[5].frame.minY, 178)
        XCTAssertTrue(XyloKeyboard.keys(count: 0, origin: .zero, length: 300).isEmpty)
    }

    /// Xylophone keys: naturals take the scheme's lightest color, sharps its darkest; a one-color scheme has no pick.
    func testKeyColorsAreLightestAndDarkestOfTheScheme() {
        let pick = Appearance.xyloPick([(0.8, 0.3, 0.1), (0.95, 0.9, 0.7), (0.1, 0.2, 0.4)])
        XCTAssertEqual(pick?.natural, 1)
        XCTAssertEqual(pick?.sharp, 2)
        XCTAssertNil(Appearance.xyloPick([(0.5, 0.5, 0.5), (0.5, 0.5, 0.5)]))
        XCTAssertNil(Appearance.xyloPick([]))
    }

    func testKeyboardStartsAgainAfterFourOctaves() {
        XCTAssertEqual(XyloKeyboard.note(47), 107)
        XCTAssertEqual(XyloKeyboard.note(48), 60)
        let keys = XyloKeyboard.keys(count: 50, origin: .zero, length: 200)
        // 28 naturals in four octaves; the next C follows the last B.
        XCTAssertEqual(keys[48].frame.minY, 28 * XyloKeyboard.pitch)
    }

    func testTouchFindsSharpOverNaturals() {
        let keys = XyloKeyboard.keys(count: 5, origin: CGPoint(x: 12, y: 100), length: 300)
        XCTAssertEqual(XyloKeyboard.hit(CGPoint(x: 50, y: 105), in: keys), 0)     // C
        XCTAssertEqual(XyloKeyboard.hit(CGPoint(x: 250, y: 125), in: keys), 1)    // on C sharp
        XCTAssertEqual(XyloKeyboard.hit(CGPoint(x: 50, y: 124.5), in: keys), 0)   // left of C sharp's start: still C
        XCTAssertEqual(XyloKeyboard.hit(CGPoint(x: 50, y: 125.5), in: keys), 2)   // D
        XCTAssertEqual(XyloKeyboard.hit(CGPoint(x: 330, y: 130), in: keys), 1)    // right of the keys: the sharp's band
        XCTAssertNil(XyloKeyboard.hit(CGPoint(x: 50, y: 90), in: keys))
        XCTAssertNil(XyloKeyboard.hit(CGPoint(x: 50, y: 300), in: keys))
    }

    /// The item focused on always shows its Control Strip; another item, only while it is open or typed in.
    func testControlStripShowsOnTheItemFocusedOn() {
        XCTAssertTrue(NodeRow.showsControls(infoOpen: false, typing: false, focusedOn: true))
        XCTAssertTrue(NodeRow.showsControls(infoOpen: true, typing: false, focusedOn: false))
        XCTAssertTrue(NodeRow.showsControls(infoOpen: false, typing: true, focusedOn: false))
        XCTAssertFalse(NodeRow.showsControls(infoOpen: false, typing: false, focusedOn: false))
    }

    /// The strip's checkmark: on the item focused on, only while there is typing to finish.
    func testDoneShowsOnlyWhenThereIsSomethingToEnd() {
        XCTAssertFalse(NodeRow.showsDone(typing: false, focusedOn: true))
        XCTAssertTrue(NodeRow.showsDone(typing: true, focusedOn: true))
        XCTAssertTrue(NodeRow.showsDone(typing: false, focusedOn: false))
    }

    func testNewItemBelowIsOfferedOnRowsOnly() {
        XCTAssertTrue(NodeRow.offersItemBelow(focusedOn: false))
        XCTAssertFalse(NodeRow.offersItemBelow(focusedOn: true), "inside an item, only New Child Item")
    }

    /// Console: the tiles under a focused item start further in than its header's edge, inside the item's page.
    @MainActor func testGridIsIndentedUnderFocusedItem() {
        XCTAssertGreaterThan(OutlineView.gridIndent + ConsoleDepth.gutter, StatusBar.margin)
    }

    func testFocusNotesTrimAndCloseUpBlankLines() {
        XCTAssertNil(NodeRow.focusNotes(""))
        XCTAssertNil(NodeRow.focusNotes("  \n \n"))
        XCTAssertEqual(NodeRow.focusNotes("\nFirst\n\n\n\nSecond\n\n"), "First\n\nSecond")
        XCTAssertEqual(NodeRow.focusNotes("One\n  indented"), "One\n  indented")
    }

    func testEmptyCursorOnlyWhenNothingIsBehindTheTitle() {
        func shows(children: Int = 0, notes: String = "", files: Int = 0, links: Int = 0, hasResult: Bool = false, suggested: Int = 0) -> Bool {
            OutlineView.showsEmptyCursor(children: children, notes: notes, files: files, links: links, hasResult: hasResult, suggested: suggested)
        }
        XCTAssertTrue(shows())
        XCTAssertTrue(shows(notes: "  \n"))
        XCTAssertFalse(shows(children: 1))
        XCTAssertFalse(shows(notes: "Call first"))
        XCTAssertFalse(shows(files: 1))
        XCTAssertFalse(shows(links: 1))
        XCTAssertFalse(shows(hasResult: true))
        XCTAssertFalse(shows(suggested: 2))
    }

    func testFocusDue() {
        let due = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 24))!
        XCTAssertTrue(NodeRow.focusDue(due).hasPrefix("DUE "))
        XCTAssertTrue(NodeRow.focusDue(due).hasSuffix("24"))
    }
}
