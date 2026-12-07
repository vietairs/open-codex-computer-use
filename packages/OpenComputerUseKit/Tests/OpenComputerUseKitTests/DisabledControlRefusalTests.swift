import ApplicationServices
import XCTest
@testable import OpenComputerUseKit

/// An element-index press on a control that says it is disabled is refused before any input goes out. AppKit answers
/// AXPress on a disabled button with success and runs nothing, so without the refusal the click reads as delivered.
final class DisabledControlRefusalTests: XCTestCase {
    func testPressOnADisabledControlIsRefusedBeforeInput() {
        XCTAssertEqual(
            disabledControlRefusal(enabled: false, role: kAXButtonRole as String, elementIndex: "3"),
            "element 3 is disabled, so nothing was sent. Wait for it to be enabled, or act on another element."
        )
        XCTAssertNil(disabledControlRefusal(enabled: true, role: kAXButtonRole as String, elementIndex: "3"))
    }

    func testAnElementWithoutAnEnabledValueIsNotRefused() {
        // A window or group without AXEnabled is not refused.
        XCTAssertNil(disabledControlRefusal(enabled: nil, role: kAXWindowRole as String, elementIndex: "0"))
    }

    func testMenuItemsAreLeftToTheApp() {
        // A closed menu reports its items as they were when it last opened, so the app decides.
        XCTAssertNil(disabledControlRefusal(enabled: false, role: kAXMenuItemRole as String, elementIndex: "9"))
        XCTAssertNil(disabledControlRefusal(enabled: false, role: kAXMenuBarItemRole as String, elementIndex: "8"))
    }

    func testAnUnknownRoleIsNotExempt() {
        XCTAssertEqual(
            disabledControlRefusal(enabled: false, role: nil, elementIndex: "5"),
            "element 5 is disabled, so nothing was sent. Wait for it to be enabled, or act on another element."
        )
    }
}
