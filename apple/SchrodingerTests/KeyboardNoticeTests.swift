#if os(iOS)
import XCTest
import UIKit
@testable import Schrodinger

/// Which "keyboard will show" notices mean the keyboard is on screen (the nav hides its Outline/Console switch then).
final class KeyboardNoticeTests: XCTestCase {
    private func info(_ end: CGRect) -> [AnyHashable: Any] { [UIResponder.keyboardFrameEndUserInfoKey: end] }

    func testKeyboardWithHeightShows() {
        XCTAssertTrue(OutlineView.showsKeyboard(info(CGRect(x: 0, y: 601, width: 669, height: 350))))
    }

    /// What an open iPhone Duo sends when it is turned with no keyboard up.
    func testKeyboardOfNoHeightDoesNotShow() {
        XCTAssertFalse(OutlineView.showsKeyboard(info(CGRect(x: 0, y: 669, width: 951, height: 0))))
    }

    func testNoticeWithoutAFrameCountsAsShowing() {
        XCTAssertTrue(OutlineView.showsKeyboard(nil))
    }
}
#endif
