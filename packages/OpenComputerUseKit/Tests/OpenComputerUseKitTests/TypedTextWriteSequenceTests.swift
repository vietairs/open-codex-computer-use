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
                pauseBeforeReRead: { [self] in log.append("pause") },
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

        /// The AXSelectedText path for "hello world" with "world" selected, typing "X". `after` lists the values read
        /// back after the write, in order.
        static func selectedTextPath(after: [String?], selectionAfter: CFRange? = nil) -> FakeElement {
            let element = FakeElement()
            element.selectedTextSettable = true
            element.values = ["hello world"] + after
            element.selections = [CFRange(location: 6, length: 5)] + (selectionAfter.map { [$0] } ?? [])
            return element
        }

        /// The AXSelectedText path whose write the app answers with .success and ignores: the value and selection read
        /// back exactly as before. `valuePathValues` and `valuePathSelections` are what the AXValue path reads next.
        static func selectedTextNoOp(
            valueSettable: Bool,
            valuePathValues: [String?] = [],
            valuePathSelections: [CFRange?] = []
        ) -> FakeElement {
            let element = selectedTextPath(
                after: TypedTextWriteSequenceTests.unchangedReReads,
                selectionAfter: CFRange(location: 6, length: 5)
            )
            element.valueSettable = valueSettable
            element.values += valuePathValues
            element.selections += valuePathSelections
            return element
        }

        /// The no-op above, then an AXValue splice of "X" over "world" that reads back as `valueAfter`.
        static func selectedTextNoOpThenValuePath(valueAfter: String = "hello X") -> FakeElement {
            selectedTextNoOp(
                valueSettable: true,
                valuePathValues: ["hello world", "hello world", valueAfter],
                valuePathSelections: [CFRange(location: 6, length: 5), CFRange(location: 6, length: 5), CFRange(location: 7, length: 0)]
            )
        }

        var pauses: Int {
            log.filter { $0 == "pause" }.count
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

    /// Runs the whole type_text delivery against the fake and counts the key posts.
    private func deliver(_ text: String, on element: FakeElement) -> (result: Result<TypeTextRoute, Error>, keyPosts: Int) {
        var keyPosts = 0
        let result = Result {
            try deliverTypedText(
                focus: TypeTextFocus(isValueSettable: false, acceptsKeyboardText: true, isSelectedTextSettable: true),
                appName: "Claude",
                setValue: { try self.write(text, on: element) },
                postKeys: { keyPosts += 1 }
            )
        }
        return (result, keyPosts)
    }

    fileprivate static let unchangedReReads: [String?] = Array(repeating: "hello world", count: 5)

    func testSelectedTextWriteIsVerifiedByReadingTheValueBack() throws {
        let element = FakeElement.selectedTextPath(after: ["hello X"])
        XCTAssertTrue(try write("X", on: element))
        XCTAssertEqual(element.writes, ["writeSelectedText(X)"])
        XCTAssertEqual(
            element.log,
            [
                "isSelectedTextSettable",
                "readValue", "readSelection", "readPlaceholders",
                "isStillFocused", "writeSelectedText(X)",
                "readValue",
            ]
        )
    }

    /// Chromium's contenteditable answers .success to the AXSelectedText write and inserts nothing, but applies an AXValue
    /// write. After that verified no-op, the text is spliced into AXValue through the same checks as the value path.
    func testSelectedTextNoOpFallsBackToTheValueSpliceWithoutKeys() throws {
        let element = FakeElement.selectedTextNoOpThenValuePath()
        XCTAssertTrue(try write("X", on: element))
        XCTAssertEqual(element.writes, ["writeSelectedText(X)", "writeValue(hello X)", "writeSelection(7,0)"])
        XCTAssertEqual(element.pauses, 4)
        XCTAssertEqual(
            Array(element.log.suffix(15)),
            [
                "readSelection", "isStillFocused",
                "isValueSettable", "isSelectionSettable", "readValue", "readSelection",
                "readPlaceholders",
                "readValue", "readSelection",
                "isStillFocused", "writeValue(hello X)",
                "isStillFocused", "readValue",
                "writeSelection(7,0)", "readSelection",
            ]
        )

        let delivered = FakeElement.selectedTextNoOpThenValuePath()
        let outcome = deliver("X", on: delivered)
        XCTAssertEqual(try outcome.result.get(), .setFocusedValue)
        XCTAssertEqual(outcome.keyPosts, 0)
        XCTAssertEqual(delivered.writes, ["writeSelectedText(X)", "writeValue(hello X)", "writeSelection(7,0)"])
    }

    /// After a verified no-op, a field whose AXValue cannot be written has had nothing written, so the caller sends keys.
    func testSelectedTextNoOpWithoutASettableValueReturnsFalseSoKeysAreSent() throws {
        let element = FakeElement.selectedTextNoOp(valueSettable: false)
        XCTAssertFalse(try write("X", on: element))
        XCTAssertEqual(element.writes, ["writeSelectedText(X)"])
        XCTAssertEqual(element.pauses, 4)
        XCTAssertEqual(
            Array(element.log.suffix(6)),
            ["readSelection", "isStillFocused", "isValueSettable", "isSelectionSettable", "readValue", "readSelection"]
        )

        let delivered = FakeElement.selectedTextNoOp(valueSettable: false)
        let outcome = deliver("X", on: delivered)
        XCTAssertEqual(try outcome.result.get(), .postKeysToProcess)
        XCTAssertEqual(outcome.keyPosts, 1)
        XCTAssertEqual(delivered.writes, ["writeSelectedText(X)"])
    }

    /// The AXValue write after a no-op is checked like any other: a read-back that does not match throws, and the text
    /// is never sent again as keys.
    func testSelectedTextNoOpThenUnconfirmedValueSpliceThrowsAndSendsNoKeys() throws {
        let element = FakeElement.selectedTextNoOpThenValuePath(valueAfter: "hello Xy")
        assertThrows(try write("X", on: element), containing: "value changed after writing")
        XCTAssertEqual(element.writes, ["writeSelectedText(X)", "writeValue(hello X)"])

        let delivered = FakeElement.selectedTextNoOpThenValuePath(valueAfter: "hello Xy")
        let outcome = deliver("X", on: delivered)
        XCTAssertThrowsError(try outcome.result.get())
        XCTAssertEqual(outcome.keyPosts, 0)
        XCTAssertEqual(delivered.writes, ["writeSelectedText(X)", "writeValue(hello X)"])
    }

    /// A selected-text write that lands after the no-op was verified shows up in the AXValue path's first read. Splicing
    /// into that value, or posting keys, would insert the text twice, so the call throws before any other write.
    func testSelectedTextThatLandsLateIsNeverWrittenAgainThroughTheValue() throws {
        let landedLate = { () -> FakeElement in
            FakeElement.selectedTextNoOp(
                valueSettable: true,
                valuePathValues: ["hello X", "hello X", "hello XX"],
                valuePathSelections: [CFRange(location: 7, length: 0), CFRange(location: 7, length: 0), CFRange(location: 8, length: 0)]
            )
        }
        let element = landedLate()
        assertThrows(try write("X", on: element), containing: "changed after the AXSelectedText write")
        XCTAssertEqual(element.writes, ["writeSelectedText(X)"])

        let delivered = landedLate()
        let outcome = deliver("X", on: delivered)
        XCTAssertThrowsError(try outcome.result.get())
        XCTAssertEqual(outcome.keyPosts, 0)
        XCTAssertEqual(delivered.writes, ["writeSelectedText(X)"])
    }

    /// The same late landing in a field whose AXValue cannot be written: returning false would post the text as keys
    /// on top of it, so the call throws instead.
    func testSelectedTextThatLandsLateWithoutASettableValueSendsNoKeys() throws {
        let landedLate = { () -> FakeElement in
            FakeElement.selectedTextNoOp(
                valueSettable: false,
                valuePathValues: ["hello X"],
                valuePathSelections: [CFRange(location: 7, length: 0)]
            )
        }
        let element = landedLate()
        assertThrows(try write("X", on: element), containing: "changed after the AXSelectedText write")
        XCTAssertEqual(element.writes, ["writeSelectedText(X)"])

        let delivered = landedLate()
        let outcome = deliver("X", on: delivered)
        XCTAssertThrowsError(try outcome.result.get())
        XCTAssertEqual(outcome.keyPosts, 0)
    }

    /// A selected-text write that lands is the whole delivery: AXValue is not read or written, even when settable.
    func testSelectedTextWriteThatLandsNeverTouchesTheValue() throws {
        let element = FakeElement.selectedTextPath(after: ["hello X"])
        element.valueSettable = true
        XCTAssertTrue(try write("X", on: element))
        XCTAssertEqual(element.writes, ["writeSelectedText(X)"])
        XCTAssertFalse(element.log.contains("isValueSettable"))

        let delivered = FakeElement.selectedTextPath(after: ["hello X"])
        delivered.valueSettable = true
        let outcome = deliver("X", on: delivered)
        XCTAssertEqual(try outcome.result.get(), .setFocusedValue)
        XCTAssertEqual(outcome.keyPosts, 0)
        XCTAssertEqual(delivered.writes, ["writeSelectedText(X)"])
    }

    /// The keys that follow a verified no-op go to whatever holds focus, so focus that left the field during the
    /// re-check stops the call instead.
    func testSelectedTextNoOpAfterFocusMovedThrowsAndSendsNoKeys() throws {
        let element = FakeElement.selectedTextNoOpThenValuePath()
        element.focusAnswers = [true, false]
        assertThrows(try write("X", on: element), containing: "focus changed")
        XCTAssertEqual(element.writes, ["writeSelectedText(X)"])

        let delivered = FakeElement.selectedTextNoOpThenValuePath()
        delivered.focusAnswers = [true, false]
        let outcome = deliver("X", on: delivered)
        XCTAssertThrowsError(try outcome.result.get())
        XCTAssertEqual(outcome.keyPosts, 0)
        XCTAssertEqual(delivered.writes, ["writeSelectedText(X)"])
    }

    func testSelectedTextAppliedAsynchronouslyWithinTheReCheckIsAcceptedWithoutKeys() throws {
        let element = FakeElement.selectedTextPath(after: ["hello world", "hello world", "hello X"])
        XCTAssertTrue(try write("X", on: element))
        XCTAssertEqual(element.pauses, 2)
        XCTAssertEqual(element.writes, ["writeSelectedText(X)"])

        let delivered = FakeElement.selectedTextPath(after: ["hello world", "hello world", "hello X"])
        let outcome = deliver("X", on: delivered)
        XCTAssertEqual(try outcome.result.get(), .setFocusedValue)
        XCTAssertEqual(outcome.keyPosts, 0)
    }

    func testSelectedTextWriteThatChangedTheValueUnexpectedlyThrowsAndSendsNoKeys() throws {
        let unexpected: [String?] = Array(repeating: "hello worldX", count: 5)
        let element = FakeElement.selectedTextPath(after: unexpected)
        assertThrows(try write("X", on: element), containing: "AXSelectedText")
        XCTAssertEqual(element.writes, ["writeSelectedText(X)"])
        XCTAssertLessThanOrEqual(element.pauses, 4)

        let delivered = FakeElement.selectedTextPath(after: unexpected)
        let outcome = deliver("X", on: delivered)
        XCTAssertThrowsError(try outcome.result.get())
        XCTAssertEqual(outcome.keyPosts, 0)
        XCTAssertEqual(delivered.writes, ["writeSelectedText(X)"])
    }

    func testSelectedTextWriteWhoseValueCannotBeReadBackThrows() throws {
        let element = FakeElement.selectedTextPath(after: [])
        assertThrows(try write("X", on: element), containing: "AXSelectedText")
        XCTAssertEqual(element.writes, ["writeSelectedText(X)"])
        XCTAssertEqual(element.pauses, 4)
    }

    /// The value is unchanged but the selection moved, so something happened in the field: not a verified no-op.
    func testUnchangedValueWithAMovedSelectionThrows() throws {
        let element = FakeElement.selectedTextPath(after: Self.unchangedReReads, selectionAfter: CFRange(location: 11, length: 0))
        assertThrows(try write("X", on: element), containing: "AXSelectedText")
        XCTAssertEqual(element.writes, ["writeSelectedText(X)"])
    }

    /// A write that cannot be verified is never trusted: without a readable value, selection, or a selection that fits
    /// the value, AXSelectedText is not written and the caller sends keys.
    func testUnverifiableSelectedTextWriteIsNotAttempted() throws {
        let unreadableValue = FakeElement.selectedTextPath(after: [])
        unreadableValue.values = []
        let unreadableSelection = FakeElement.selectedTextPath(after: ["hello X"])
        unreadableSelection.selections = []
        let selectionOutOfBounds = FakeElement.selectedTextPath(after: ["hello X"])
        selectionOutOfBounds.selections = [CFRange(location: 9, length: 5)]

        for (name, element) in [
            ("value unreadable", unreadableValue),
            ("selection unreadable", unreadableSelection),
            ("selection out of bounds", selectionOutOfBounds),
        ] {
            XCTAssertFalse(try write("X", on: element), name)
            XCTAssertEqual(element.writes, [], name)
            XCTAssertFalse(element.log.contains("isValueSettable"), name)
        }

        let delivered = FakeElement.selectedTextPath(after: [])
        delivered.values = []
        let outcome = deliver("X", on: delivered)
        XCTAssertEqual(try outcome.result.get(), .postKeysToProcess)
        XCTAssertEqual(outcome.keyPosts, 1)
        XCTAssertEqual(delivered.writes, [])
    }

    /// An empty rich-text box that reports its placeholder as its value: the typed text replaces the placeholder.
    func testSelectedTextIntoAPlaceholderOnlyFieldIsVerified() throws {
        let element = FakeElement()
        element.selectedTextSettable = true
        element.values = ["Ask anything", "X"]
        element.selections = [CFRange(location: 0, length: 0)]
        element.placeholders = ["Ask anything"]
        XCTAssertTrue(try write("X", on: element))
        XCTAssertEqual(element.writes, ["writeSelectedText(X)"])
    }

    func testSelectedTextDebugLogNamesTheOutcomeWithoutText() throws {
        let cases: [(FakeElement, String)] = [
            (FakeElement.selectedTextPath(after: ["hello X"]), "selected_text_outcome=inserted"),
            (FakeElement.selectedTextNoOp(valueSettable: false), "selected_text_outcome=unchanged"),
            (FakeElement.selectedTextPath(after: Array(repeating: "hello worldX", count: 5)), "selected_text_outcome=unexpected"),
        ]
        for (element, expected) in cases {
            _ = try? write("X", on: element)
            XCTAssertTrue(element.debugLines.contains(where: { $0.contains(expected) }), "\(element.debugLines)")
            for line in element.debugLines {
                XCTAssertFalse(line.contains("hello"), line)
                XCTAssertFalse(line.contains("world"), line)
            }
        }

        let unreadable = FakeElement.selectedTextPath(after: [])
        unreadable.values = []
        _ = try write("X", on: unreadable)
        XCTAssertTrue(unreadable.debugLines.contains(where: { $0.contains("selected_text_outcome=unverifiable") }))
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
        // The wrong value persists through every re-read, so the error is decided on it, not on a failed read.
        element.values = ["hello world", "hello world"] + Array(repeating: "hello Xy", count: selectedTextReCheckLimit + 1)
        assertThrows(try write("X", on: element), containing: "value changed after writing")
        XCTAssertEqual(element.writes, ["writeValue(hello X)"])
    }

    func testCaretThatCannotBeRestoredThrows() throws {
        let refused = FakeElement.valuePath()
        refused.selectionResult = .failure
        assertThrows(try write("X", on: refused), containing: "could not restore the caret")
        XCTAssertEqual(refused.writes, ["writeValue(hello X)", "writeSelection(7,0)"])

        let moved = FakeElement.valuePath()
        moved.selections = [CFRange(location: 6, length: 5), CFRange(location: 6, length: 5)]
            + Array(repeating: CFRange(location: 0, length: 0), count: selectedTextReCheckLimit + 1)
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

    /// The first line names what could be read and written; a confirmed write adds one line with the re-check counts.
    func testDebugLogCarriesOnlyBooleansAndCounts() throws {
        let element = FakeElement.valuePath()
        XCTAssertTrue(try write("X", on: element))
        XCTAssertEqual(element.debugLines.count, 2, "\(element.debugLines)")
        for line in element.debugLines {
            XCTAssertFalse(line.contains("hello"), line)
            XCTAssertFalse(line.contains("world"), line)
        }
        let probes = element.debugLines.first ?? ""
        XCTAssertTrue(probes.contains("value_writable=true"), probes)
        XCTAssertTrue(probes.contains("range_writable=true"), probes)
        XCTAssertTrue(probes.contains("value_readable=true"), probes)
        XCTAssertTrue(probes.contains("selection_readable=true"), probes)
        XCTAssertEqual(element.debugLines.last, "type_text value_outcome=written value_re_checks=0 caret_re_checks=0")
    }

    // MARK: - Re-checks after the AXValue write

    /// The AXValue splice after a verified AXSelectedText no-op, with the AXValue write showing up only after `lag`
    /// re-reads of the value and the caret only after `caretLag` re-reads of the selection. `valueAfter` is what the
    /// value reads once it no longer lags; `caretAfter` likewise for the selection.
    private func noOpThenLaggingValuePath(
        lag: Int,
        valueAfter: [String?] = ["hello X"],
        caretLag: Int = 0,
        caretAfter: [CFRange?] = [CFRange(location: 7, length: 0)]
    ) -> FakeElement {
        FakeElement.selectedTextNoOp(
            valueSettable: true,
            valuePathValues: ["hello world", "hello world"] + Array(repeating: "hello world", count: lag) + valueAfter,
            valuePathSelections: [CFRange(location: 6, length: 5), CFRange(location: 6, length: 5)]
                + Array(repeating: CFRange(location: 6, length: 5), count: caretLag) + caretAfter
        )
    }

    /// Chromium applies the AXValue write asynchronously: the first read-back still shows the old value. A value that
    /// shows up within the re-checks is the confirmed write, so the caret is placed and no keys are sent.
    func testValueWriteAppliedAsynchronouslyWithinTheReCheckIsAcceptedWithoutKeys() throws {
        for lag in 1 ... selectedTextReCheckLimit {
            let element = noOpThenLaggingValuePath(lag: lag)
            XCTAssertTrue(try write("X", on: element), "lag \(lag)")
            XCTAssertEqual(element.writes, ["writeSelectedText(X)", "writeValue(hello X)", "writeSelection(7,0)"], "lag \(lag)")
            XCTAssertEqual(element.pauses, selectedTextReCheckLimit + lag, "lag \(lag)")
            XCTAssertTrue(
                element.debugLines.contains("type_text value_outcome=written value_re_checks=\(lag) caret_re_checks=0"),
                "\(element.debugLines)"
            )

            let delivered = noOpThenLaggingValuePath(lag: lag)
            let outcome = deliver("X", on: delivered)
            XCTAssertEqual(try outcome.result.get(), .setFocusedValue, "lag \(lag)")
            XCTAssertEqual(outcome.keyPosts, 0, "lag \(lag)")
        }
    }

    /// A value still at its pre-write reading after every re-check may yet change: the write can still land. Posting
    /// keys would type the text twice, so the call throws a message that says so and sends nothing.
    func testValueWriteThatHasNotShownUpThrowsAndSendsNoKeys() throws {
        let stale = { [self] in noOpThenLaggingValuePath(lag: selectedTextReCheckLimit + 1, valueAfter: []) }
        let element = stale()
        assertThrows(try write("X", on: element), containing: "the AXValue write has not shown up yet; it may still appear")
        XCTAssertEqual(element.writes, ["writeSelectedText(X)", "writeValue(hello X)"])
        XCTAssertEqual(element.pauses, 2 * selectedTextReCheckLimit)

        let delivered = stale()
        let outcome = deliver("X", on: delivered)
        XCTAssertThrowsError(try outcome.result.get())
        XCTAssertEqual(outcome.keyPosts, 0)
        XCTAssertEqual(delivered.writes, ["writeSelectedText(X)", "writeValue(hello X)"])
    }

    /// A value that is neither the old one nor the written one after every re-check: something else changed the field.
    func testValueWriteThatBecomesUnexpectedThrowsAndSendsNoKeys() throws {
        let unexpected = { [self] in
            noOpThenLaggingValuePath(lag: 0, valueAfter: Array(repeating: "hello Xy", count: selectedTextReCheckLimit + 1))
        }
        let element = unexpected()
        assertThrows(try write("X", on: element), containing: "value changed after writing")
        XCTAssertEqual(element.writes, ["writeSelectedText(X)", "writeValue(hello X)"])
        XCTAssertEqual(element.pauses, 2 * selectedTextReCheckLimit)

        let delivered = unexpected()
        let outcome = deliver("X", on: delivered)
        XCTAssertThrowsError(try outcome.result.get())
        XCTAssertEqual(outcome.keyPosts, 0)
    }

    /// The caret write is applied asynchronously as well: a selection that shows the caret within the re-checks is
    /// success.
    func testCaretAppliedAsynchronouslyWithinTheReCheckIsAccepted() throws {
        for caretLag in 1 ... selectedTextReCheckLimit {
            let element = noOpThenLaggingValuePath(lag: 0, caretLag: caretLag)
            XCTAssertTrue(try write("X", on: element), "caret lag \(caretLag)")
            XCTAssertEqual(element.writes, ["writeSelectedText(X)", "writeValue(hello X)", "writeSelection(7,0)"])
            XCTAssertEqual(element.pauses, selectedTextReCheckLimit + caretLag, "caret lag \(caretLag)")
            XCTAssertTrue(
                element.debugLines.contains("type_text value_outcome=written value_re_checks=0 caret_re_checks=\(caretLag)"),
                "\(element.debugLines)"
            )

            let delivered = noOpThenLaggingValuePath(lag: 0, caretLag: caretLag)
            let outcome = deliver("X", on: delivered)
            XCTAssertEqual(try outcome.result.get(), .setFocusedValue)
            XCTAssertEqual(outcome.keyPosts, 0)
        }
    }

    /// A caret that never shows up after every re-check throws; the text was written, so no keys are sent.
    func testCaretThatNeverShowsUpThrowsAfterTheReChecks() throws {
        let stale = { [self] in
            noOpThenLaggingValuePath(lag: 0, caretLag: selectedTextReCheckLimit + 1, caretAfter: [])
        }
        let element = stale()
        assertThrows(try write("X", on: element), containing: "could not restore the caret")
        XCTAssertEqual(element.writes, ["writeSelectedText(X)", "writeValue(hello X)", "writeSelection(7,0)"])
        XCTAssertEqual(element.pauses, 2 * selectedTextReCheckLimit)

        let delivered = stale()
        let outcome = deliver("X", on: delivered)
        XCTAssertThrowsError(try outcome.result.get())
        XCTAssertEqual(outcome.keyPosts, 0)
    }

    // MARK: - The line break an empty Chromium editor reports

    /// A field whose AXSelectedText write is a verified no-op, so the text goes through the AXValue splice. `value` and
    /// `selection` are what the field reports before any write. After the AXValue write the value still reads `value`
    /// `lag` times, then reads `valueAfter`; `caretAfter` is the selection read after the caret write.
    private func noOpThenValueSplice(
        value: String,
        selection: CFRange,
        lag: Int = 0,
        valueAfter: [String?],
        caretAfter: CFRange?
    ) -> FakeElement {
        let element = FakeElement()
        element.selectedTextSettable = true
        element.values = [value] + Array(repeating: value, count: selectedTextReCheckLimit + 1) + [value, value]
            + Array(repeating: value, count: lag) + valueAfter
        element.selections = [selection, selection, selection, selection] + (caretAfter.map { [$0] } ?? [])
        return element
    }

    /// An empty Chromium contenteditable reports "\n" as its value: a filler line break that it drops once the editor
    /// holds text. The spliced value ends in that line break, and the value that reads back lacks it. The text landed,
    /// so the call succeeds, places the caret after the text and sends no keys.
    func testEmptyChromiumEditorThatDropsItsFillerLineBreakIsAccepted() throws {
        for lag in 0 ... selectedTextReCheckLimit {
            let empty = { [self] in
                noOpThenValueSplice(
                    value: "\n",
                    selection: CFRange(location: 0, length: 0),
                    lag: lag,
                    valueAfter: ["smoke text 1"],
                    caretAfter: CFRange(location: 12, length: 0)
                )
            }
            let element = empty()
            XCTAssertTrue(try write("smoke text 1", on: element), "lag \(lag)")
            XCTAssertEqual(
                element.writes,
                ["writeSelectedText(smoke text 1)", "writeValue(smoke text 1\n)", "writeSelection(12,0)"],
                "lag \(lag)"
            )
            XCTAssertEqual(element.pauses, selectedTextReCheckLimit + lag, "lag \(lag)")

            let outcome = deliver("smoke text 1", on: empty())
            XCTAssertEqual(try outcome.result.get(), .setFocusedValue, "lag \(lag)")
            XCTAssertEqual(outcome.keyPosts, 0, "lag \(lag)")
        }
    }

    /// The same empty editor may keep the line break; the exact spliced value is accepted as before.
    func testEmptyChromiumEditorThatKeepsItsFillerLineBreakIsAccepted() throws {
        let element = noOpThenValueSplice(
            value: "\n",
            selection: CFRange(location: 0, length: 0),
            valueAfter: ["smoke text 1\n"],
            caretAfter: CFRange(location: 12, length: 0)
        )
        XCTAssertTrue(try write("smoke text 1", on: element))
        XCTAssertEqual(element.writes, ["writeSelectedText(smoke text 1)", "writeValue(smoke text 1\n)", "writeSelection(12,0)"])
    }

    /// A field value ending in a line break, with the caret before it: the line break comes from the field, so a read-back
    /// without it is accepted, and the caret goes after the typed text.
    func testFieldLineBreakAfterTheSelectionMayBeDroppedFromTheReadBack() throws {
        for valueAfter in ["aX", "aX\n"] {
            let element = noOpThenValueSplice(
                value: "a\n",
                selection: CFRange(location: 1, length: 0),
                valueAfter: [valueAfter],
                caretAfter: CFRange(location: 2, length: 0)
            )
            XCTAssertTrue(try write("X", on: element), valueAfter)
            XCTAssertEqual(element.writes, ["writeSelectedText(X)", "writeValue(aX\n)", "writeSelection(2,0)"], valueAfter)
        }
    }

    /// When the typed text itself ends in a line break, a read-back that lacks one may have lost the typed one, so it is
    /// not accepted and no keys are sent.
    func testTypedLineBreakMissingFromTheReadBackThrowsAndSendsNoKeys() throws {
        let typedLineBreak = { [self] in
            noOpThenValueSplice(
                value: "\n",
                selection: CFRange(location: 0, length: 0),
                valueAfter: Array(repeating: "line\n", count: selectedTextReCheckLimit + 1),
                caretAfter: nil
            )
        }
        let element = typedLineBreak()
        assertThrows(try write("line\n", on: element), containing: "value changed after writing")
        XCTAssertEqual(element.writes, ["writeSelectedText(line\n)", "writeValue(line\n\n)"])

        let outcome = deliver("line\n", on: typedLineBreak())
        XCTAssertThrowsError(try outcome.result.get())
        XCTAssertEqual(outcome.keyPosts, 0)
    }

    /// A field value without a trailing line break is matched exactly: a read-back that is the spliced value short of
    /// its last character is not the write.
    func testValueWithoutATrailingLineBreakIsMatchedExactly() throws {
        let element = noOpThenValueSplice(
            value: "hello",
            selection: CFRange(location: 0, length: 0),
            valueAfter: Array(repeating: "Xhell", count: selectedTextReCheckLimit + 1),
            caretAfter: nil
        )
        assertThrows(try write("X", on: element), containing: "value changed after writing")
        XCTAssertEqual(element.writes, ["writeSelectedText(X)", "writeValue(Xhello)"])
    }

    /// A write into the empty editor that never shows up: the value still reads "\n" after every re-check. That is the
    /// unchanged field, never the text without its filler line break, so the call says the write may still appear and
    /// sends no keys.
    func testEmptyChromiumEditorWriteThatHasNotShownUpThrowsAndSendsNoKeys() throws {
        let stale = { [self] in
            noOpThenValueSplice(
                value: "\n",
                selection: CFRange(location: 0, length: 0),
                lag: selectedTextReCheckLimit + 1,
                valueAfter: [],
                caretAfter: nil
            )
        }
        let element = stale()
        assertThrows(try write("smoke text 1", on: element), containing: "the AXValue write has not shown up yet")
        XCTAssertEqual(element.writes, ["writeSelectedText(smoke text 1)", "writeValue(smoke text 1\n)"])

        let outcome = deliver("smoke text 1", on: stale())
        XCTAssertThrowsError(try outcome.result.get())
        XCTAssertEqual(outcome.keyPosts, 0)
    }

    /// With the caret after the field's line break, the spliced value does not end in that line break, so nothing may be
    /// dropped. A field that still reads "\n" is the unchanged field: the call says the write has not shown up, writes
    /// no caret and sends no keys.
    func testCaretAfterTheFieldLineBreakNeverAcceptsTheUnchangedField() throws {
        let stale = { [self] in
            noOpThenValueSplice(
                value: "\n",
                selection: CFRange(location: 1, length: 0),
                lag: selectedTextReCheckLimit + 1,
                valueAfter: [],
                caretAfter: nil
            )
        }
        let element = stale()
        assertThrows(try write("X", on: element), containing: "the AXValue write has not shown up yet")
        XCTAssertEqual(element.writes, ["writeSelectedText(X)", "writeValue(\nX)"])

        let outcome = deliver("X", on: stale())
        XCTAssertThrowsError(try outcome.result.get())
        XCTAssertEqual(outcome.keyPosts, 0)
    }

    /// Only the field's own last line feed may be missing from the read-back, and only that one UTF-16 unit.
    func testExpectedReadBacksDropOnlyTheFieldsOwnLastLineFeed() throws {
        func accepted(_ value: String, _ location: Int, _ length: Int, _ text: String) -> Set<String>? {
            typedTextExpectedReadBacks(value: value, selection: CFRange(location: location, length: length), text: text)?.accepted
        }
        XCTAssertEqual(accepted("\n", 0, 0, "smoke text 1"), ["smoke text 1\n", "smoke text 1"])
        XCTAssertEqual(accepted("a\n\n", 1, 0, "X"), ["aX\n\n", "aX\n"])
        // The selection covers the line feed, or the caret is after it: the spliced value has no field line feed last.
        XCTAssertEqual(accepted("a\n", 0, 2, "X"), ["X"])
        XCTAssertEqual(accepted("\n", 1, 0, "X"), ["\nX"])
        // The typed text ends in a line feed.
        XCTAssertEqual(accepted("\n", 0, 0, "line\n"), ["line\n\n"])
        // No trailing line feed, or a trailing carriage return or space: matched exactly.
        XCTAssertEqual(accepted("hello", 5, 0, "X"), ["helloX"])
        XCTAssertEqual(accepted("a\r", 1, 0, "X"), ["aX\r"])
        XCTAssertEqual(accepted("a\u{00A0}", 1, 0, "X"), ["aX\u{00A0}"])
        XCTAssertNil(accepted("\n", 2, 0, "X"))
        XCTAssertEqual(
            typedTextExpectedReadBacks(value: "\n", selection: CFRange(location: 0, length: 0), text: "smoke text 1")?.replacement.caret,
            12
        )
    }

    /// An AXSelectedText write that lands in the empty editor reads back without the filler line break as well. It is
    /// the inserted text, so it is accepted and AXValue is never written.
    func testSelectedTextIntoTheEmptyChromiumEditorWithoutItsFillerLineBreakIsAccepted() throws {
        let element = FakeElement()
        element.selectedTextSettable = true
        element.values = ["\n", "smoke text 1"]
        element.selections = [CFRange(location: 0, length: 0)]
        XCTAssertTrue(try write("smoke text 1", on: element))
        XCTAssertEqual(element.writes, ["writeSelectedText(smoke text 1)"])
        XCTAssertEqual(element.pauses, 0)
    }
}
