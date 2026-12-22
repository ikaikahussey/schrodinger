import XCTest
@testable import Schrodinger

/// Return in an item's text is OK; pasted lines are not Return.
final class ReturnKeyTests: XCTestCase {
    func testReturnIsRecognized() {
        XCTAssertEqual(NodeRow.returnTyped(from: "Buy milk", to: "Buy milk\n"), "Buy milk")
        XCTAssertEqual(NodeRow.returnTyped(from: "Buy milk", to: "Buy mi\nlk"), "Buy milk", "mid-word: the text is not split")
        XCTAssertEqual(NodeRow.returnTyped(from: "Buy mlik", to: "Buy milk\n"), "Buy milk", "corrected in the same change")
        XCTAssertEqual(NodeRow.returnTyped(from: "", to: "\n"), "")
    }

    func testPastedLinesAreNotReturn() {
        XCTAssertNil(NodeRow.returnTyped(from: "", to: "Buy milk\nBuy eggs"))
        XCTAssertNil(NodeRow.returnTyped(from: "", to: "Groceries\n- milk\n- eggs"))
        XCTAssertNil(NodeRow.returnTyped(from: "Buy", to: "Buy milk"))
    }
}
