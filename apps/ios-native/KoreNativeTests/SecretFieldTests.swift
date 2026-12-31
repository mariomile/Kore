@testable import Kore_Native
import UIKit
import XCTest

/// iOS reads a secure field as it leaves the window, to offer its text to Passwords.
@MainActor
final class SecretFieldTests: XCTestCase {
    /// Notes what it holds when its own turn to leave comes.
    private final class Field: UITextField {
        var left: String?
        override func willMove(toWindow newWindow: UIWindow?) {
            if newWindow == nil { left = text }
            super.willMove(toWindow: newWindow)
        }
    }

    func testTheFieldLeavesTheWindowEmptyAndComesBackFull() {
        let window = UIWindow(), page = UIView(), row = UIView(), field = Field()
        field.isSecureTextEntry = true
        row.addSubview(SecretGuardView())
        page.addSubview(row)
        page.addSubview(field)
        window.addSubview(page)
        field.text = "github_pat_example"

        page.removeFromSuperview()
        XCTAssertEqual(field.left, "")

        window.addSubview(page)
        XCTAssertEqual(field.text, "github_pat_example")
    }
}
