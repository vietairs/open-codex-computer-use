import Foundation
import XCTest
@testable import OpenComputerUseKit

/// Source-level checks that the action safety helpers are wired where they must run: the click chain grades every
/// AX answer through one stop rule, an element press reads `AXEnabled` live before any input, a drag prepares
/// its release before pressing the button, type_text writes through the checked accessibility sequence on the live
/// focus, and every snapshot read of a text value goes through the accessor that drops secure values. The helpers
/// themselves are covered by pure tests; these scans prove the production paths call them.
final class ActionSafetyWiringTests: XCTestCase {
    private static let kitSourcesDirectory: URL = {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<3 {
            url.deleteLastPathComponent()
        }
        return url.appendingPathComponent("Sources/OpenComputerUseKit", isDirectory: true)
    }()

    /// A type member or file-scope function declaration, indented 0 to 4 spaces.
    private static let functionStart = try! NSRegularExpression(
        pattern: #"^ {0,4}(public |private |fileprivate )?(static )?func "#
    )

    private func sourceLines(_ fileName: String) throws -> [String] {
        let url = Self.kitSourcesDirectory.appendingPathComponent(fileName)
        return try String(contentsOf: url, encoding: .utf8).components(separatedBy: "\n")
    }

    /// The lines of the first function whose declaration line starts with `declarationPrefix` (leading spaces
    /// included), up to the next declaration that `functionStart` matches. Nil when no line has the prefix.
    private func functionBody(declarationPrefix: String, in lines: [String]) -> [String]? {
        guard let start = lines.firstIndex(where: { $0.hasPrefix(declarationPrefix) }) else {
            return nil
        }
        var end = lines.count
        for index in (start + 1)..<lines.count {
            let line = lines[index]
            let range = NSRange(line.startIndex..<line.endIndex, in: line)
            if Self.functionStart.firstMatch(in: line, range: range) != nil {
                end = index
                break
            }
        }
        return Array(lines[start..<end])
    }

    private func body(_ declarationPrefix: String, in fileName: String) throws -> [String] {
        let lines = try sourceLines(fileName)
        return try XCTUnwrap(
            functionBody(declarationPrefix: declarationPrefix, in: lines),
            "no declaration starting with '\(declarationPrefix)' in \(fileName)"
        )
    }

    private func firstLine(containing token: String, in lines: [String]) -> Int? {
        lines.firstIndex(where: { $0.contains(token) })
    }

    private func joined(_ lines: [String]) -> String {
        lines.joined(separator: "\n")
    }

    func testClickActionDispatchGradesEveryAnswerThroughTheSequence() throws {
        let lines = try body("    private func performAction(", in: "ComputerUseService.swift")
        XCTAssertTrue(joined(lines).contains("performClickActionSequence("))
        XCTAssertFalse(joined(lines).contains("case .failure"))
    }

    func testContainingListSelectionGradesTheWriteThroughTheStopRule() throws {
        let lines = try body("    private func selectContainingListItem(", in: "ComputerUseService.swift")
        XCTAssertTrue(joined(lines).contains("clickAttributeWasSet("))
        XCTAssertFalse(joined(lines).contains("case .failure"))
    }

    func testElementClickReadsEnabledStateBeforeComputingTheClickPoint() throws {
        let lines = try body("    func click(", in: "ComputerUseService.swift")
        let lookup = try XCTUnwrap(
            firstLine(containing: "lookupActionableElement(snapshot: snapshot, index: elementIndex)", in: lines),
            "the element click branch must look the element up through lookupActionableElement"
        )
        let clickPoint = try XCTUnwrap(firstLine(containing: "clickPoint(for: record", in: lines))
        XCTAssertLessThan(lookup, clickPoint)
    }

    /// AppKit selects a field's whole text when the field takes focus, and type_text writes into the selection. So the
    /// element click reads, before any input is sent, whether the clicked text-entry element already had focus, and
    /// after the focus write moves the caret to the end through the checked helper. Every element click method runs
    /// through the one dispatch switch, so this ordering covers all of them.
    func testElementClickReadsPriorFocusBeforeClickingAndMovesTheCaretAfterTheFocusWrite() throws {
        let lines = try body("    func click(", in: "ComputerUseService.swift")
        let elementBranch = try XCTUnwrap(firstLine(containing: "lookupActionableElement(snapshot: snapshot", in: lines))
        let branch = Array(lines[elementBranch...])
        let priorFocus = try XCTUnwrap(
            firstLine(containing: "clickTextEntryTargetBeforeClick(", in: branch),
            "the element click must read the target's focus before the click"
        )
        let dispatch = try XCTUnwrap(firstLine(containing: "switch clickMethod", in: branch))
        let focusWrite = try XCTUnwrap(firstLine(containing: "focusTextEntryAfterClick(", in: branch))
        let caret = try XCTUnwrap(
            firstLine(containing: "moveTextEntryCaretToEnd(", in: branch),
            "the element click must move the caret to the end after its focus write"
        )
        XCTAssertLessThan(priorFocus, dispatch)
        XCTAssertLessThan(dispatch, focusWrite)
        XCTAssertLessThan(focusWrite, caret)
        XCTAssertTrue(joined(branch).contains("readFocused: { liveIsFocused(element) }"))
        XCTAssertTrue(joined(branch).contains("writeSelection: { writeClickedTextEntrySelection(element, $0) }"))

        let helper = joined(try body("func writeClickedTextEntrySelection(", in: "ClickTextEntryFocus.swift"))
        XCTAssertTrue(helper.contains("AXUIElementSetAttributeValue(element, kAXSelectedTextRangeAttribute as CFString"))
        XCTAssertFalse(helper.contains("kAXValueAttribute"), "the caret move must never write the value")
    }

    func testSecondaryActionReadsEnabledStateBeforePerformingTheAction() throws {
        let lines = try body("    func performSecondaryAction(", in: "ComputerUseService.swift")
        let lookup = try XCTUnwrap(firstLine(containing: "lookupActionableElement(", in: lines))
        XCTAssertNil(firstLine(containing: "lookupElement(", in: lines))
        let perform = try XCTUnwrap(firstLine(containing: "AXUIElementPerformAction(", in: lines))
        XCTAssertLessThan(lookup, perform)
    }

    /// A secondary action is sent once. Its answer goes through the grading that reports an action that may have run,
    /// so a failed or timed-out custom action (close, delete) is never presented as a plain failure to retry.
    func testSecondaryActionGradesTheAnswerAfterPerformingTheAction() throws {
        let lines = try body("    func performSecondaryAction(", in: "ComputerUseService.swift")
        let perform = try XCTUnwrap(firstLine(containing: "AXUIElementPerformAction(", in: lines))
        let graded = try XCTUnwrap(firstLine(containing: "try checkSecondaryActionResult(result, action: rawAction)", in: lines))
        XCTAssertLessThan(perform, graded)
        XCTAssertEqual(lines.filter { $0.contains("AXUIElementPerformAction(") }.count, 1)
        XCTAssertFalse(joined(lines).contains("\"AXUIElementPerformAction failed with"))
    }

    /// The call-site scans above only prove the name is used; this proves the helper still reads `AXEnabled` live and
    /// throws the refusal, so it cannot shrink to a plain lookup with every other test still green.
    func testActionableLookupReadsEnabledLiveAndThrowsTheRefusal() throws {
        let text = joined(try body("    private func lookupActionableElement(", in: "ComputerUseService.swift"))
        for token in ["kAXEnabledAttribute", "AXUIElementCopyAttributeValue(", "disabledControlRefusal(", "throw "] {
            XCTAssertTrue(text.contains(token), token)
        }
    }

    func testSkyKeyMenuWalkHasNoDisabledCheck() throws {
        let text = joined(try sourceLines("SkyKeyboardSimulation.swift"))
        XCTAssertFalse(text.contains("disabledControlRefusal("))
        XCTAssertFalse(text.contains("lookupActionableElement("))
    }

    func testDragsPrepareTheReleaseBeforePressingAndReleaseOnFailure() throws {
        for declaration in ["    static func dragTargeted(", "    static func dragGlobally("] {
            let lines = try body(declaration, in: "InputSimulation.swift")
            let prepared = try XCTUnwrap(firstLine(containing: "preparedMouseRelease(", in: lines), declaration)
            let down = try XCTUnwrap(firstLine(containing: ".leftMouseDown", in: lines), declaration)
            let guarded = try XCTUnwrap(firstLine(containing: "withMouseReleaseOnFailure(", in: lines), declaration)
            let up = try XCTUnwrap(firstLine(containing: ".leftMouseUp", in: lines), declaration)
            XCTAssertLessThan(prepared, down, declaration)
            XCTAssertLessThan(down, guarded, declaration)
            XCTAssertLessThan(guarded, up, declaration)
        }
    }

    /// The drag steps and the final release must run inside the release guard. A first-line order check alone would
    /// still pass if either moved after the guard's closing brace, where a failure would leave the button held.
    func testDragStepsAndFinalReleaseRunInsideTheReleaseGuard() throws {
        let closingLine = "        }"
        for declaration in ["    static func dragTargeted(", "    static func dragGlobally("] {
            let lines = try body(declaration, in: "InputSimulation.swift")
            let opening = try XCTUnwrap(firstLine(containing: "withMouseReleaseOnFailure(", in: lines), declaration)
            let closing = try XCTUnwrap(
                lines.indices.first(where: { $0 > opening && lines[$0] == closingLine }),
                "\(declaration): no line closes the release guard"
            )
            let steps = try XCTUnwrap(firstLine(containing: "postDragSteps(", in: lines), declaration)
            let up = try XCTUnwrap(firstLine(containing: ".leftMouseUp", in: lines), declaration)
            XCTAssertTrue((opening + 1..<closing).contains(steps), declaration)
            XCTAssertTrue((opening + 1..<closing).contains(up), declaration)
            XCTAssertEqual(lines.filter { $0.contains("postDragSteps(") }.count, 1, declaration)
            XCTAssertEqual(lines.filter { $0.contains(".leftMouseUp") }.count, 1, declaration)
        }
    }

    // MARK: - type_text write path

    func testTypeTextHasNoAppendWriteAndNoSnapshotFocusChooser() throws {
        let text = joined(try sourceLines("ComputerUseService.swift"))
        XCTAssertFalse(text.contains("typeTextBySettingFocusedValueIfAvailable"))
        XCTAssertFalse(text.contains("typingTargetElement("))
    }

    /// The service must not keep its own value re-read for the splice base: a failed second read used to count as an
    /// empty field, and the write then replaced the whole text.
    func testTypeTextHasNoSeparateSpliceBaseValueRead() throws {
        let text = joined(try sourceLines("ComputerUseService.swift"))
        XCTAssertFalse(text.contains("editableBaseValue("))
        XCTAssertFalse(text.contains("spliceBase:"))
    }

    /// A single call and a batch step both read the focus live and write through the checked sequence.
    func testTypeTextReadsFocusLiveAndWritesThroughTheCheckedSequence() throws {
        let lines = try body(
            "    func typeText(app query: String, text: String, keyMethod: KeyMethod = .auto, context: ActionContext)",
            in: "ComputerUseService.swift"
        )
        let text = joined(lines)
        XCTAssertTrue(text.contains("liveFocusedElement(pinned: snapshot)"))
        XCTAssertTrue(text.contains("typeTextUsingAccessibility("))
        XCTAssertFalse(text.contains("snapshot.focusedElement"))
    }

    /// The accessibility write helper must hand the work to the checked sequence and pass the secure flag, or a
    /// password field could be overwritten through AXValue. The focus probe must report whether AXSelectedText is
    /// settable, or a control that accepts only AXSelectedText is routed to keys.
    func testTypeTextHelpersKeepTheSecureFlagAndTheSelectedTextProbe() throws {
        let write = joined(try body("    private func typeTextUsingAccessibility(", in: "ComputerUseService.swift"))
        XCTAssertTrue(write.contains("return try writeTypedTextThroughAccessibility("))
        XCTAssertTrue(write.contains("isSecure: focus.isSecure"))
        XCTAssertTrue(write.contains("isSelectedTextSettable:"))

        XCTAssertTrue(write.contains("readPlaceholders:"))
        XCTAssertTrue(write.contains("readDescendantTexts:"))

        let focus = joined(try body("    private func typeTextFocus(", in: "ComputerUseService.swift"))
        XCTAssertTrue(focus.contains("isSelectedTextSettable:"))
        XCTAssertTrue(focus.contains("kAXSelectedTextAttribute"))
    }

    /// A switch that lists `.failure` with `.cannotComplete` treats a write that may have landed as "not written",
    /// which is how a half-applied write used to be sent again as keys.
    func testNoSwitchTreatsFailureAndCannotCompleteAsNothingHappened() throws {
        let offending = try sourceLines("ComputerUseService.swift").filter { line in
            line.contains("case .") && line.contains(".failure") && line.contains(".cannotComplete")
        }
        XCTAssertEqual(offending, [])
    }

    private static let declarationName = try! NSRegularExpression(
        pattern: #"\b(?:func|static let|static var)\s+([A-Za-z_][A-Za-z0-9_]*)"#
    )

    /// The nearest function or static property declared at or above `lineIndex`, the way the background invariant
    /// scan names a site.
    private func enclosingDeclaration(in lines: [String], before lineIndex: Int) -> (name: String, line: String) {
        for index in stride(from: lineIndex, through: 0, by: -1) {
            let line = lines[index]
            let range = NSRange(line.startIndex..., in: line)
            if let match = Self.declarationName.firstMatch(in: line, range: range),
               let nameRange = Range(match.range(at: 1), in: line) {
                return (String(line[nameRange]), line)
            }
        }
        return ("<file scope>", "")
    }

    private func isComment(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        return trimmed.hasPrefix("//") || trimmed.hasPrefix("*") || trimmed.hasPrefix("/*")
    }

    /// The snapshot accessor that every AXValue and AXSelectedText read goes through drops secret attributes on a
    /// secure element. The unguarded single read is called only from that accessor and from the URL reader, and the
    /// URL reader only ever reads the URL attribute.
    func testSnapshotValueAccessorDropsSecretAttributesOnSecureElements() throws {
        let accessorPrefix =
            "private func attributeValue(of element: AXUIElement, attribute: String, prefetch: AXAttributePrefetch?)"
        let urlReaderPrefix = "private func urlValue("
        let accessor = joined(try body(accessorPrefix, in: "AccessibilitySnapshot.swift"))
        XCTAssertTrue(accessor.contains("isSecretTextAttribute("))
        XCTAssertTrue(accessor.contains("isSecureTextElement("))

        let lines = try sourceLines("AccessibilitySnapshot.swift")
        var unguardedCallers: Set<String> = []
        for (index, line) in lines.enumerated()
        where line.contains("attributeValue(of:") && !line.contains("prefetch:") && !line.contains("func ")
            && !isComment(line)
        {
            let declaration = enclosingDeclaration(in: lines, before: index).line
            unguardedCallers.insert(declaration.hasPrefix(accessorPrefix) ? "accessor" : declaration.trimmingCharacters(in: .whitespaces))
        }
        XCTAssertEqual(unguardedCallers, ["accessor", "private func urlValue("])

        let urlReads = lines.filter { $0.contains("urlValue(of:") && !isComment($0) }
        XCTAssertFalse(urlReads.isEmpty)
        for line in urlReads {
            XCTAssertTrue(line.contains("attribute: kAXURLAttribute"), line)
        }
        XCTAssertTrue(lines.contains { $0.hasPrefix(urlReaderPrefix) })
    }

    /// Every place in the kit that names the value or selected-text attribute. A new reader must be added here on
    /// purpose, after checking that it cannot put a secure field's text into output.
    private static let secretTextAttributeSites: Set<String> = [
        "AccessibilityAttributePrefetch.swift:renderAttributes",
        "AccessibilityAttributePrefetch.swift:textWalkAttributes",
        "AccessibilityAttributePrefetch.swift:selectedTextAttributes",
        "AccessibilitySnapshot.swift:summarizeTraits",
        "AccessibilitySnapshot.swift:valueTypeTrait",
        "AccessibilitySnapshot.swift:copySelectedText",
        "AccessibilitySnapshot.swift:sanitizedValue",
        "ComputerUseService.swift:setValue",
        "ComputerUseService.swift:accessibilityLabels",
        "ComputerUseService.swift:typeTextFocus",
        "ComputerUseService.swift:typeTextUsingAccessibility",
        "ComputerUseService.swift:editableDescendantTextValues",
        "ClickTextEntryFocus.swift:readClickedTextEntryValue",
        "SecureTextField.swift:isSecretTextAttribute",
    ]

    func testSecretTextAttributeReadersStayOnTheAllowlist() throws {
        let tokens = ["kAXValueAttribute", "kAXSelectedTextAttribute", "\"AXValue\"", "\"AXSelectedText\""]
        let names = try FileManager.default.contentsOfDirectory(atPath: Self.kitSourcesDirectory.path)
            .filter { $0.hasSuffix(".swift") }
            .sorted()
        XCTAssertFalse(names.isEmpty)
        var sites: [String] = []
        for name in names {
            let lines = try sourceLines(name)
            for (index, line) in lines.enumerated() where !isComment(line) && tokens.contains(where: line.contains) {
                sites.append("\(name):\(enclosingDeclaration(in: lines, before: index).name)")
            }
        }
        XCTAssertEqual(Set(sites), Self.secretTextAttributeSites)
    }
}
