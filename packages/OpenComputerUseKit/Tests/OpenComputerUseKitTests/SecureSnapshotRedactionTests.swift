import ApplicationServices
import XCTest
@testable import OpenComputerUseKit

/// A password field's text never reaches a snapshot. AppKit answers "" for a secure field's value, but an app that
/// answers in clear would otherwise put the secret into the rendered tree, row text and the focused selection. The
/// batched read still carries AXValue; the prefetch-aware accessor drops it once role or subrole says secure, so the
/// guard costs no extra round trip on the batched path.
final class SecureSnapshotRedactionTests: XCTestCase {
    struct Fixture {
        let tree: FakeAccessibilityTree
        let window: AXUIElement
        let secureBySubrole: AXUIElement
        let secureByRole: AXUIElement
        let plainField: AXUIElement
        let plainSelection: AXUIElement
        let rowSecureField: AXUIElement
    }

    static let windowBounds = CGRect(x: 0, y: 0, width: 800, height: 600)

    static func makeFixture(batched: Bool) -> Fixture {
        let tree = FakeAccessibilityTree()
        tree.supportsMultipleAttributeReads = batched

        let secureBySubrole = tree.node(
            kAXTextFieldRole,
            [
                kAXSubroleAttribute: kAXSecureTextFieldSubrole,
                kAXValueAttribute: "hunter2-planted",
                kAXSelectedTextAttribute: "hunter2-selected",
                kAXDescriptionAttribute: "Password",
            ],
            frame: CGRect(x: 20, y: 20, width: 200, height: 24),
            settable: [kAXValueAttribute]
        )
        let secureByRole = tree.node(
            "AXSecureTextField",
            [kAXValueAttribute: "hunter2-role", kAXSelectedTextAttribute: "hunter2-role-selected"],
            frame: CGRect(x: 20, y: 60, width: 200, height: 24),
            settable: [kAXValueAttribute]
        )
        let plainField = tree.node(
            kAXTextFieldRole,
            [kAXValueAttribute: "visible-text", kAXDescriptionAttribute: "Name"],
            frame: CGRect(x: 20, y: 100, width: 200, height: 24),
            settable: [kAXValueAttribute]
        )
        let plainSelection = tree.node(
            kAXTextFieldRole,
            [kAXValueAttribute: "plain value", kAXSelectedTextAttribute: "plain-selected"],
            frame: CGRect(x: 20, y: 140, width: 200, height: 24),
            settable: [kAXValueAttribute]
        )

        // One visible table row whose cell holds a secure field, so the row-text walk is covered.
        let rowLabel = tree.node(kAXStaticTextRole, [kAXValueAttribute: "Account row"])
        let rowSecureField = tree.node(
            kAXTextFieldRole,
            [kAXSubroleAttribute: kAXSecureTextFieldSubrole, kAXValueAttribute: "hunter2-row"]
        )
        let cell = tree.node(kAXCellRole, children: [rowLabel, rowSecureField])
        let row = tree.node(
            kAXRowRole,
            [kAXSelectedAttribute: false],
            frame: CGRect(x: 0, y: 260, width: 600, height: 20),
            children: [cell]
        )
        let table = tree.node(
            kAXTableRole,
            [kAXRowsAttribute: [row], kAXDescriptionAttribute: "Accounts"],
            frame: CGRect(x: 0, y: 250, width: 600, height: 200),
            children: [row]
        )

        let window = tree.node(
            kAXWindowRole,
            [kAXTitleAttribute: "Sign in", kAXSubroleAttribute: kAXStandardWindowSubrole],
            frame: windowBounds,
            children: [secureBySubrole, secureByRole, plainField, plainSelection, table]
        )

        return Fixture(
            tree: tree,
            window: window,
            secureBySubrole: secureBySubrole,
            secureByRole: secureByRole,
            plainField: plainField,
            plainSelection: plainSelection,
            rowSecureField: rowSecureField
        )
    }

    /// The same renderer setup the read-cost tests use, without a focused element.
    static func render(_ fixture: Fixture) -> [String] {
        fixture.tree.serving {
            var renderer = TreeRenderer(
                context: RenderContext(
                    windowBounds: windowBounds,
                    focusedElement: nil,
                    textLimit: .defaults,
                    treeLimits: .defaults
                )
            )
            renderer.render(fixture.window)
            return renderer.buffer.lines
        }
    }

    // MARK: - Rendered tree

    func testSecureValuesNeverRenderWithBatchedReads() {
        let lines = Self.render(Self.makeFixture(batched: true))
        let text = lines.joined(separator: "\n")
        XCTAssertTrue(text.contains("visible-text"), text)
        XCTAssertTrue(text.contains("Account row"), text)
        XCTAssertFalse(text.contains("hunter2"), text)
    }

    func testSecureValuesNeverRenderWithSingleReads() {
        let lines = Self.render(Self.makeFixture(batched: false))
        let text = lines.joined(separator: "\n")
        XCTAssertTrue(text.contains("visible-text"), text)
        XCTAssertTrue(text.contains("Account row"), text)
        XCTAssertFalse(text.contains("hunter2"), text)
    }

    /// On the batched path the guard reads role and subrole from the same batch that carries the value, so a secure
    /// field costs exactly what a plain field costs and never issues a single value or selected-text read.
    func testSecureFieldCostsTheSameRoundTripsAsAPlainFieldWhenBatched() {
        let fixture = Self.makeFixture(batched: true)
        _ = Self.render(fixture)

        XCTAssertEqual(fixture.tree.calls(on: fixture.secureBySubrole), fixture.tree.calls(on: fixture.plainField))
        XCTAssertEqual(fixture.tree.callCount(.single(kAXValueAttribute), on: fixture.secureBySubrole), 0)
        XCTAssertEqual(fixture.tree.callCount(.single(kAXSelectedTextAttribute), on: fixture.secureBySubrole), 0)
    }

    /// Accepted cost of the guard when the batch call fails: every guarded value read first reads role and subrole
    /// live. Pinned per rendered node so the fallback cost cannot grow unnoticed.
    func testFallbackRenderReadCostPerNodeIsPinned() {
        let tree = FakeAccessibilityTree()
        tree.supportsMultipleAttributeReads = false
        let settableEmptyField = tree.node(
            kAXTextFieldRole,
            [kAXDescriptionAttribute: "Empty"],
            frame: CGRect(x: 20, y: 20, width: 200, height: 24),
            settable: [kAXValueAttribute]
        )
        let settableTextField = tree.node(
            kAXTextFieldRole,
            [kAXValueAttribute: "visible-text", kAXDescriptionAttribute: "Name"],
            frame: CGRect(x: 20, y: 60, width: 200, height: 24),
            settable: [kAXValueAttribute]
        )
        let group = tree.node(
            kAXGroupRole,
            [kAXDescriptionAttribute: "Box"],
            frame: CGRect(x: 20, y: 100, width: 200, height: 24)
        )
        let window = tree.node(
            kAXWindowRole,
            [kAXTitleAttribute: "Form", kAXSubroleAttribute: kAXStandardWindowSubrole],
            frame: Self.windowBounds,
            children: [settableEmptyField, settableTextField, group]
        )
        _ = tree.serving {
            var renderer = TreeRenderer(
                context: RenderContext(
                    windowBounds: Self.windowBounds,
                    focusedElement: nil,
                    textLimit: .defaults,
                    treeLimits: .defaults
                )
            )
            renderer.render(window)
            return renderer.buffer.lines
        }

        func guardReads(_ element: AXUIElement) -> [Int] {
            [
                tree.callCount(.single(kAXRoleAttribute), on: element),
                tree.callCount(.single(kAXSubroleAttribute), on: element),
                tree.callCount(.single(kAXValueAttribute), on: element),
            ]
        }
        // Each live AXValue read is preceded by one live role read and one live subrole read for the secure check,
        // so the guard adds two single reads per AXValue read. A node without a string value reads AXValue twice
        // (string attempt, then number attempt): 4 extra reads. A settable node adds the value-type read: a settable
        // field without a value reads AXValue 3 times (6 extra), one with a string value twice (4 extra).
        // Columns: single AXRole reads, single AXSubrole reads, single AXValue reads.
        XCTAssertEqual(guardReads(settableEmptyField), [5, 5, 3])
        XCTAssertEqual(guardReads(settableTextField), [4, 4, 2])
        XCTAssertEqual(guardReads(group), [4, 3, 2])
    }

    // MARK: - Focused selection

    /// One `copySelectedText` call, with the counts reset first, so the call log is that call's alone.
    private func selectedText(of element: AXUIElement, in fixture: Fixture) -> (text: String?, calls: [FakeAccessibilityTree.Call: Int]) {
        fixture.tree.resetCounts()
        let text = fixture.tree.serving { copySelectedText(element) }
        return (text, fixture.tree.calls(on: element))
    }

    /// Batched: role, subrole and the selected text come back in one round trip, and the secure guard drops the text
    /// without another read.
    func testSelectedTextOfASecureFieldIsDroppedInOneBatchedRead() {
        let fixture = Self.makeFixture(batched: true)
        for element in [fixture.secureBySubrole, fixture.secureByRole] {
            let read = selectedText(of: element, in: fixture)
            XCTAssertNil(read.text)
            XCTAssertEqual(read.calls, [.multiple: 1])
            XCTAssertEqual(fixture.tree.callCount(.single(kAXSelectedTextAttribute), on: element), 0)
        }

        let plain = selectedText(of: fixture.plainSelection, in: fixture)
        XCTAssertEqual(plain.text, "plain-selected")
        XCTAssertEqual(plain.calls, [.multiple: 1])
    }

    /// Single reads, after the batch call fails: no selected-text read is ever issued for a secure field.
    func testSelectedTextOfASecureFieldIsNeverReadWhenTheBatchFails() {
        let fixture = Self.makeFixture(batched: false)
        for element in [fixture.secureBySubrole, fixture.secureByRole] {
            let read = selectedText(of: element, in: fixture)
            XCTAssertNil(read.text)
            XCTAssertEqual(fixture.tree.callCount(.single(kAXSelectedTextAttribute), on: element), 0)
        }
    }

    /// Accepted cost of the guard when the batch call fails: a plain field's selected text needs its role and subrole
    /// read live first, two single reads more than the one selected-text read.
    func testSelectedTextOfAPlainFieldCostsTwoExtraSingleReadsWhenTheBatchFails() {
        let fixture = Self.makeFixture(batched: false)
        let guardReadsWhenTheBatchFails: [FakeAccessibilityTree.Call: Int] = [
            .single(kAXRoleAttribute): 1,
            .single(kAXSubroleAttribute): 1,
        ]
        var expected = guardReadsWhenTheBatchFails
        expected[.multiple] = 1
        expected[.single(kAXSelectedTextAttribute)] = 1

        let plain = selectedText(of: fixture.plainSelection, in: fixture)
        XCTAssertEqual(plain.text, "plain-selected")
        XCTAssertEqual(plain.calls, expected)
    }
}
