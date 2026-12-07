import ApplicationServices
import XCTest
@testable import OpenComputerUseKit

/// Pins which elements count as password fields and which attributes count as their secret text.
final class SecureTextFieldTests: XCTestCase {
    func testSecureSubroleAloneIsSecure() {
        XCTAssertTrue(isSecureTextElement(role: nil, subrole: kAXSecureTextFieldSubrole as String))
    }

    func testSecureRoleAloneIsSecure() {
        XCTAssertTrue(isSecureTextElement(role: "AXSecureTextField", subrole: nil))
    }

    func testSecureRoleAndSubroleTogetherAreSecure() {
        XCTAssertTrue(isSecureTextElement(role: "AXSecureTextField", subrole: kAXSecureTextFieldSubrole as String))
        XCTAssertTrue(
            isSecureTextElement(role: kAXTextFieldRole as String, subrole: kAXSecureTextFieldSubrole as String)
        )
    }

    func testSearchFieldIsNotSecure() {
        XCTAssertFalse(isSecureTextElement(role: kAXTextFieldRole as String, subrole: kAXSearchFieldSubrole as String))
        XCTAssertFalse(isSecureTextElement(role: kAXTextFieldRole as String, subrole: nil))
    }

    /// Known limit: when neither role nor subrole can be read, the element is not treated as secure.
    func testUnreadableRoleAndSubroleFailOpenAsNotSecure() {
        XCTAssertFalse(isSecureTextElement(role: nil, subrole: nil))
    }

    func testOnlyValueAndSelectedTextAreSecretAttributes() {
        XCTAssertTrue(isSecretTextAttribute(kAXValueAttribute as String))
        XCTAssertTrue(isSecretTextAttribute(kAXSelectedTextAttribute as String))
        XCTAssertFalse(isSecretTextAttribute(kAXTitleAttribute as String))
        XCTAssertFalse(isSecretTextAttribute(kAXRoleAttribute as String))
        XCTAssertFalse(isSecretTextAttribute(kAXSubroleAttribute as String))
        XCTAssertFalse(isSecretTextAttribute(kAXSelectedTextRangeAttribute as String))
    }
}
