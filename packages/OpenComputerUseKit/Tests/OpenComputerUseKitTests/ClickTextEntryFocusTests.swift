import XCTest
@testable import OpenComputerUseKit

private struct ClickFocusTestUnlockedSessionProvider: MacSessionStateProvider {
    func currentSnapshot() -> MacSessionSnapshot {
        MacSessionSnapshot(isLocked: false, isUnknown: false, rawKeysSeen: ["CGSSessionScreenIsLocked"])
    }
}

final class ClickTextEntryFocusTests: XCTestCase {
    // MARK: - Decision

    func testTextEntryRolesAreTextEntry() {
        for role in ["AXTextField", "AXTextArea", "AXComboBox", "AXSecureTextField"] {
            XCTAssertTrue(isClickFocusTextEntry(role: role, subrole: nil), role)
        }
    }

    func testTextEntrySubrolesAreTextEntryEvenWithAnUnexpectedRole() {
        for subrole in ["AXSearchField", "AXSecureTextField"] {
            XCTAssertTrue(isClickFocusTextEntry(role: "AXGroup", subrole: subrole), subrole)
        }
    }

    func testNonTextControlsAreNeverTextEntry() {
        for role in ["AXButton", "AXRow", "AXCell", "AXStaticText", "AXWindow"] {
            XCTAssertFalse(isClickFocusTextEntry(role: role, subrole: nil), role)
        }
        XCTAssertFalse(isClickFocusTextEntry(role: nil, subrole: nil))
    }

    // MARK: - Before the click

    func testButtonCostsOneReadAndIsNotATarget() {
        var subroleReads = 0
        var focusReads = 0
        let target = clickTextEntryTargetBeforeClick(
            role: "AXButton",
            clickCount: 1,
            readSubrole: { subroleReads += 1; return nil },
            readFocused: { focusReads += 1; return false }
        )

        XCTAssertNil(target)
        XCTAssertEqual(subroleReads, 1)
        XCTAssertEqual(focusReads, 0)
    }

    func testUnfocusedFieldMovesTheCaretOnASingleClick() {
        let target = clickTextEntryTargetBeforeClick(
            role: "AXTextField",
            clickCount: 1,
            readSubrole: { nil },
            readFocused: { false }
        )

        XCTAssertEqual(target, ClickTextEntryTarget(movesCaretToEnd: true))
    }

    func testFieldThatAlreadyHadFocusKeepsItsSelection() {
        let target = clickTextEntryTargetBeforeClick(
            role: "AXTextArea",
            clickCount: 1,
            readSubrole: { nil },
            readFocused: { true }
        )

        XCTAssertEqual(target, ClickTextEntryTarget(movesCaretToEnd: false))
    }

    func testSubroleStillMakesATarget() {
        let target = clickTextEntryTargetBeforeClick(
            role: "AXGroup",
            clickCount: 1,
            readSubrole: { "AXSearchField" },
            readFocused: { false }
        )

        XCTAssertEqual(target, ClickTextEntryTarget(movesCaretToEnd: true))
    }

    func testPasswordFieldNeverMovesTheCaretAndSkipsTheFocusRead() {
        for (role, subrole) in [("AXTextField", "AXSecureTextField"), ("AXSecureTextField", nil)] as [(String, String?)] {
            var focusReads = 0
            let target = clickTextEntryTargetBeforeClick(
                role: role,
                clickCount: 1,
                readSubrole: { subrole },
                readFocused: { focusReads += 1; return false }
            )

            XCTAssertEqual(target, ClickTextEntryTarget(movesCaretToEnd: false), role)
            XCTAssertEqual(focusReads, 0, role)
        }
    }

    func testMultiClickKeepsTheSelectionItMakes() {
        for clickCount in [2, 3] {
            var focusReads = 0
            let target = clickTextEntryTargetBeforeClick(
                role: "AXTextField",
                clickCount: clickCount,
                readSubrole: { nil },
                readFocused: { focusReads += 1; return false }
            )

            XCTAssertEqual(target, ClickTextEntryTarget(movesCaretToEnd: false), "\(clickCount)")
            XCTAssertEqual(focusReads, 0, "\(clickCount)")
        }
    }

    // MARK: - After the click

    func testRunnerWritesFocusThenMovesTheCaret() {
        var steps: [String] = []
        let written = focusTextEntryAfterClick(
            ClickTextEntryTarget(movesCaretToEnd: true),
            isFocusSettable: { true },
            setFocused: { steps.append("focus"); return true },
            moveCaretToEnd: { steps.append("caret"); return true }
        )

        XCTAssertTrue(written)
        XCTAssertEqual(steps, ["focus", "caret"])
    }

    func testRunnerDoesNotMoveTheCaretOfAFieldThatHadFocus() {
        var caretMoves = 0
        let written = focusTextEntryAfterClick(
            ClickTextEntryTarget(movesCaretToEnd: false),
            isFocusSettable: { true },
            setFocused: { true },
            moveCaretToEnd: { caretMoves += 1; return true }
        )

        XCTAssertTrue(written)
        XCTAssertEqual(caretMoves, 0)
    }

    func testRunnerDoesNotWriteWhenFocusIsNotSettable() {
        var writes = 0
        var caretMoves = 0
        let written = focusTextEntryAfterClick(
            ClickTextEntryTarget(movesCaretToEnd: true),
            isFocusSettable: { false },
            setFocused: { writes += 1; return true },
            moveCaretToEnd: { caretMoves += 1; return true }
        )

        XCTAssertFalse(written)
        XCTAssertEqual(writes, 0)
        XCTAssertEqual(caretMoves, 0)
    }

    func testRefusedFocusWriteIsReportedWithoutThrowingAndLeavesTheCaret() {
        var caretMoves = 0
        let written = focusTextEntryAfterClick(
            ClickTextEntryTarget(movesCaretToEnd: true),
            isFocusSettable: { true },
            setFocused: { false },
            moveCaretToEnd: { caretMoves += 1; return true }
        )

        XCTAssertFalse(written)
        XCTAssertEqual(caretMoves, 0)
    }

    // MARK: - Caret to the end

    func testCaretGoesToTheCharacterCount() {
        var valueReads = 0
        var ranges: [CFRange] = []
        let moved = moveTextEntryCaretToEnd(
            readCharacterCount: { 5 },
            readValue: { valueReads += 1; return "hello" },
            isSelectionSettable: { true },
            writeSelection: { ranges.append($0); return true }
        )

        XCTAssertTrue(moved)
        XCTAssertEqual(ranges.map(\.location), [5])
        XCTAssertEqual(ranges.map(\.length), [0])
        // The count already answers, so the value is not read.
        XCTAssertEqual(valueReads, 0)
    }

    func testCaretFallsBackToTheValueLengthInUTF16Units() {
        var ranges: [CFRange] = []
        let moved = moveTextEntryCaretToEnd(
            readCharacterCount: { nil },
            readValue: { "a\u{1F44B}\u{E9}" },
            isSelectionSettable: { true },
            writeSelection: { ranges.append($0); return true }
        )

        XCTAssertTrue(moved)
        // One UTF-16 unit for "a", two for the emoji, one for the precomposed "é": 4, not 3 characters.
        XCTAssertEqual(ranges.map(\.location), [4])
        XCTAssertEqual(ranges.map(\.length), [0])
    }

    func testCaretIsLeftWhenTheLengthIsUnknown() {
        var writes = 0
        let moved = moveTextEntryCaretToEnd(
            readCharacterCount: { nil },
            readValue: { nil },
            isSelectionSettable: { true },
            writeSelection: { _ in writes += 1; return true }
        )

        XCTAssertFalse(moved)
        XCTAssertEqual(writes, 0)
    }

    func testCaretIsLeftWhenTheCountIsNegative() {
        var writes = 0
        let moved = moveTextEntryCaretToEnd(
            readCharacterCount: { -1 },
            readValue: { nil },
            isSelectionSettable: { true },
            writeSelection: { _ in writes += 1; return true }
        )

        XCTAssertFalse(moved)
        XCTAssertEqual(writes, 0)
    }

    func testCaretIsLeftWhenTheSelectionIsNotSettable() {
        var writes = 0
        let moved = moveTextEntryCaretToEnd(
            readCharacterCount: { 5 },
            readValue: { nil },
            isSelectionSettable: { false },
            writeSelection: { _ in writes += 1; return true }
        )

        XCTAssertFalse(moved)
        XCTAssertEqual(writes, 0)
    }

    func testRefusedCaretWriteIsReportedWithoutThrowing() {
        let moved = moveTextEntryCaretToEnd(
            readCharacterCount: { 5 },
            readValue: { nil },
            isSelectionSettable: { true },
            writeSelection: { _ in false }
        )

        XCTAssertFalse(moved)
    }

    // MARK: - set_value arguments

    private func makeDispatcher() -> ComputerUseToolDispatcher {
        ComputerUseToolDispatcher(guard: MacSessionGuard(provider: ClickFocusTestUnlockedSessionProvider()))
    }

    /// A blocked password-manager bundle id: app lookup refuses it before looking for, launching, or touching any
    /// app, so an accepted argument surfaces as that refusal instead of reaching a real app.
    private let refusedApp = "com.bitwarden.desktop"

    func testSetValueAcceptsEmptyStringToClearAField() {
        let result = makeDispatcher().callToolAsResult(
            name: "set_value",
            arguments: ["app": refusedApp, "element_index": "1", "value": ""]
        )

        XCTAssertTrue(result.isError)
        XCTAssertNotEqual(result.primaryText, "Missing required argument: value")
    }

    func testSetValueStillRejectsMissingValue() {
        let result = makeDispatcher().callToolAsResult(
            name: "set_value",
            arguments: ["app": refusedApp, "element_index": "1"]
        )

        XCTAssertTrue(result.isError)
        XCTAssertEqual(result.primaryText, "Missing required argument: value")
    }

    func testSetValueRejectsNonStringValueAsMissing() {
        let result = makeDispatcher().callToolAsResult(
            name: "set_value",
            arguments: ["app": refusedApp, "element_index": "1", "value": 5]
        )

        XCTAssertTrue(result.isError)
        XCTAssertEqual(result.primaryText, "Missing required argument: value")
    }

    func testBatchSetValueStepAcceptsEmptyString() throws {
        let steps = try makeDispatcher().parseBatchSteps([
            ["tool": "set_value", "args": ["element_index": "3", "value": ""]],
        ])

        XCTAssertEqual(steps, [.setValue(elementIndex: "3", value: "")])
    }

    func testBatchSetValueStepStillRejectsMissingValue() {
        XCTAssertThrowsError(
            try makeDispatcher().parseBatchSteps([
                ["tool": "set_value", "args": ["element_index": "3"]],
            ])
        ) { error in
            XCTAssertTrue(String(describing: error).contains("Missing required argument: value"), "\(error)")
        }
    }
}
