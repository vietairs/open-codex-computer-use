import ApplicationServices
import XCTest
@testable import OpenComputerUseKit

/// Pins the order of reads, checks and writes in the accessibility text write. It returns false only when nothing
/// was written, so the caller may still post keys; once a write was attempted, any failure or unverifiable result
/// throws and nothing is sent again.
final class TypedTextWriteSequenceTests: XCTestCase {
    private final class FakeElement {
        var log: [String] = []
        var debugLines: [String] = []
        var selectedTextSettable = false
        var valueSettable = true
        var selectionSettable = true
        var values: [String?] = []
        var selections: [CFRange?] = []
        var focusAnswers: [Bool] = []
        var selectedTextResult: AXError = .success
        var valueResult: AXError = .success
        var selectionResult: AXError = .success
        var knownPlaceholders: Set<String> = []
        var placeholders: [String] = []
        var descendantTexts: [String] = []

        var writes: [String] {
            log.filter { $0.hasPrefix("write") }
        }

        var bindings: TypedTextWriteBindings {
            TypedTextWriteBindings(
                isSelectedTextSettable: { [self] in
                    log.append("isSelectedTextSettable")
                    return selectedTextSettable
                },
                isValueSettable: { [self] in
                    log.append("isValueSettable")
                    return valueSettable
                },
                isSelectionSettable: { [self] in
                    log.append("isSelectionSettable")
                    return selectionSettable
                },
                readValue: { [self] in
                    log.append("readValue")
                    return values.isEmpty ? nil : values.removeFirst()
                },
                readSelection: { [self] in
                    log.append("readSelection")
                    return selections.isEmpty ? nil : selections.removeFirst()
                },
                isKnownPlaceholder: { [self] in knownPlaceholders.contains($0) },
                readPlaceholders: { [self] in
                    log.append("readPlaceholders")
                    return placeholders
                },
                readDescendantTexts: { [self] in
                    log.append("readDescendantTexts")
                    return descendantTexts
                },
                isStillFocused: { [self] in
                    log.append("isStillFocused")
                    return focusAnswers.isEmpty ? true : focusAnswers.removeFirst()
                },
                writeSelectedText: { [self] text in
                    log.append("writeSelectedText(\(text))")
                    return selectedTextResult
                },
                writeValue: { [self] value in
                    log.append("writeValue(\(value))")
                    return valueResult
                },
                writeSelection: { [self] range in
                    log.append("writeSelection(\(range.location),\(range.length))")
                    return selectionResult
                },
                log: { [self] line in debugLines.append(line) }
            )
        }

        /// The value path for "hello world" with "world" selected, typing "X".
        static func valuePath() -> FakeElement {
            let element = FakeElement()
            element.values = ["hello world", "hello world", "hello X"]
            element.selections = [CFRange(location: 6, length: 5), CFRange(location: 6, length: 5), CFRange(location: 7, length: 0)]
            return element
        }
    }

    private func write(_ text: String, isSecure: Bool = false, on element: FakeElement) throws -> Bool {
        try writeTypedTextThroughAccessibility(text, isSecure: isSecure, bindings: element.bindings)
    }

    private func assertThrows(
        _ expression: @autoclosure () throws -> Bool,
        containing fragment: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertThrowsError(try expression(), file: file, line: line) { error in
            let message = (error as? LocalizedError)?.errorDescription ?? "\(error)"
            XCTAssertTrue(message.contains(fragment), message, file: file, line: line)
            XCTAssertTrue(
                message.hasSuffix("Read the current text before retrying.")
                    || message.hasSuffix("Read the app state and try again."),
                message,
                file: file,
                line: line
            )
        }
    }

    func testSecureFieldReadsAndWritesNothing() throws {
        let element = FakeElement.valuePath()
        element.selectedTextSettable = true
        XCTAssertFalse(try write("X", isSecure: true, on: element))
        XCTAssertEqual(element.log, [])
    }

    func testSettableSelectedTextIsWrittenOnce() throws {
        let element = FakeElement.valuePath()
        element.selectedTextSettable = true
        XCTAssertTrue(try write("X", on: element))
        XCTAssertEqual(element.writes, ["writeSelectedText(X)"])
    }

    func testRefusedSelectedTextWriteThrowsAndIsNeverResentAsKeys() throws {
        let element = FakeElement.valuePath()
        element.selectedTextSettable = true
        element.selectedTextResult = .cannotComplete
        assertThrows(try write("X", on: element), containing: "Read the current text before retrying")
        XCTAssertEqual(element.writes, ["writeSelectedText(X)"])

        let delivered = FakeElement.valuePath()
        delivered.selectedTextSettable = true
        delivered.selectedTextResult = .cannotComplete
        var postKeysCalls = 0
        XCTAssertThrowsError(
            try deliverTypedText(
                focus: TypeTextFocus(isValueSettable: true, acceptsKeyboardText: true),
                appName: "Notes",
                setValue: { try self.write("X", on: delivered) },
                postKeys: { postKeysCalls += 1 }
            )
        )
        XCTAssertEqual(postKeysCalls, 0)
        XCTAssertEqual(delivered.writes, ["writeSelectedText(X)"])
    }

    func testSelectedTextWriteRefusesWhenFocusMoved() throws {
        let element = FakeElement.valuePath()
        element.selectedTextSettable = true
        element.focusAnswers = [false]
        assertThrows(try write("X", on: element), containing: "focus changed")
        XCTAssertEqual(element.writes, [])
    }

    func testValuePathReplacesTheSelectionAndPlacesTheCaretAfterTheText() throws {
        let element = FakeElement.valuePath()
        XCTAssertTrue(try write("X", on: element))
        XCTAssertEqual(element.writes, ["writeValue(hello X)", "writeSelection(7,0)"])
        XCTAssertEqual(
            element.log,
            [
                "isSelectedTextSettable",
                "isValueSettable", "isSelectionSettable", "readValue", "readSelection",
                "readPlaceholders",
                "readValue", "readSelection",
                "isStillFocused", "writeValue(hello X)",
                "isStillFocused", "readValue",
                "writeSelection(7,0)", "readSelection",
            ]
        )
    }

    func testMissingCapabilityOrUnreadableStateWritesNothing() throws {
        let notValueSettable = FakeElement.valuePath()
        notValueSettable.valueSettable = false
        let notRangeSettable = FakeElement.valuePath()
        notRangeSettable.selectionSettable = false
        let unreadableValue = FakeElement.valuePath()
        unreadableValue.values = []
        let unreadableSelection = FakeElement.valuePath()
        unreadableSelection.selections = []

        for (name, element) in [
            ("value not settable", notValueSettable),
            ("range not settable", notRangeSettable),
            ("value unreadable", unreadableValue),
            ("selection unreadable", unreadableSelection),
        ] {
            XCTAssertFalse(try write("X", on: element), name)
            XCTAssertEqual(element.writes, [], name)
            XCTAssertEqual(element.debugLines.count, 1, name)
        }
    }

    func testOutOfBoundsSelectionWritesNothing() throws {
        let element = FakeElement.valuePath()
        element.selections = [CFRange(location: 9, length: 5)]
        XCTAssertFalse(try write("X", on: element))
        XCTAssertEqual(element.writes, [])
    }

    func testTextOrSelectionChangedBeforeWritingThrows() throws {
        let valueChanged = FakeElement.valuePath()
        valueChanged.values = ["hello world", "hello world!"]
        assertThrows(try write("X", on: valueChanged), containing: "text or selection changed")
        XCTAssertEqual(valueChanged.writes, [])

        let selectionChanged = FakeElement.valuePath()
        selectionChanged.selections = [CFRange(location: 6, length: 5), CFRange(location: 0, length: 0)]
        assertThrows(try write("X", on: selectionChanged), containing: "text or selection changed")
        XCTAssertEqual(selectionChanged.writes, [])
    }

    func testFailedValueWriteThrowsAndLeavesTheCaret() throws {
        let element = FakeElement.valuePath()
        element.valueResult = .failure
        assertThrows(try write("X", on: element), containing: "Read the current text before retrying")
        XCTAssertEqual(element.writes, ["writeValue(hello X)"])
    }

    func testValueChangedAfterWritingThrowsAndLeavesTheCaret() throws {
        let element = FakeElement.valuePath()
        element.values = ["hello world", "hello world", "hello Xy"]
        assertThrows(try write("X", on: element), containing: "value changed after writing")
        XCTAssertEqual(element.writes, ["writeValue(hello X)"])
    }

    func testCaretThatCannotBeRestoredThrows() throws {
        let refused = FakeElement.valuePath()
        refused.selectionResult = .failure
        assertThrows(try write("X", on: refused), containing: "could not restore the caret")
        XCTAssertEqual(refused.writes, ["writeValue(hello X)", "writeSelection(7,0)"])

        let moved = FakeElement.valuePath()
        moved.selections = [CFRange(location: 6, length: 5), CFRange(location: 6, length: 5), CFRange(location: 0, length: 0)]
        assertThrows(try write("X", on: moved), containing: "could not restore the caret")
        XCTAssertEqual(moved.writes, ["writeValue(hello X)", "writeSelection(7,0)"])
    }

    func testPlaceholderValueIsReplacedNotSpliced() throws {
        let element = FakeElement()
        element.values = ["Search", "Search", "X"]
        element.selections = [CFRange(location: 0, length: 0), CFRange(location: 0, length: 0), CFRange(location: 1, length: 0)]
        element.placeholders = ["Search"]
        XCTAssertTrue(try write("X", on: element))
        XCTAssertEqual(element.writes, ["writeValue(X)", "writeSelection(1,0)"])
    }

    func testValueThatMatchesThePlaceholderButHasRealTextBelowIsSpliced() throws {
        let element = FakeElement()
        element.values = ["Search", "Search", "XSearch"]
        element.selections = [CFRange(location: 0, length: 0), CFRange(location: 0, length: 0), CFRange(location: 1, length: 0)]
        element.placeholders = ["Search"]
        element.descendantTexts = ["Search"]
        XCTAssertTrue(try write("X", on: element))
        XCTAssertEqual(element.writes, ["writeValue(XSearch)", "writeSelection(1,0)"])
    }

    /// The value the selection was read against decides whether the field shows only a placeholder. A later value
    /// read that fails must stop the write; counting it as an empty field would replace the whole text.
    func testFailedValueReReadThrowsInsteadOfReplacingTheWholeField() throws {
        let element = FakeElement()
        element.values = ["hello world", nil, "hello world", "X"]
        element.selections = [CFRange(location: 0, length: 0), CFRange(location: 0, length: 0), CFRange(location: 1, length: 0)]
        assertThrows(try write("X", on: element), containing: "text or selection changed")
        XCTAssertEqual(element.writes, [])
    }

    func testFocusLostAfterWritingThrowsAndLeavesTheCaret() throws {
        let element = FakeElement.valuePath()
        element.focusAnswers = [true, false]
        assertThrows(try write("X", on: element), containing: "focus changed")
        XCTAssertEqual(element.writes, ["writeValue(hello X)"])
    }

    func testDebugLogCarriesOnlyBooleans() throws {
        let element = FakeElement.valuePath()
        XCTAssertTrue(try write("X", on: element))
        XCTAssertEqual(element.debugLines.count, 1)
        for line in element.debugLines {
            XCTAssertFalse(line.contains("hello"), line)
            XCTAssertFalse(line.contains("world"), line)
            XCTAssertTrue(line.contains("value_writable=true"), line)
            XCTAssertTrue(line.contains("range_writable=true"), line)
            XCTAssertTrue(line.contains("value_readable=true"), line)
            XCTAssertTrue(line.contains("selection_readable=true"), line)
        }
    }
}
