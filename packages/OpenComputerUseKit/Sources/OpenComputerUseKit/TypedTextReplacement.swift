import ApplicationServices
import Foundation

/// Pure. Replaces `selection` in `value` with `text` and returns the new value and the caret after the inserted text.
/// Accessibility ranges count UTF-16 units, so the splice does too. Returns nil for a range that is out of bounds or
/// that starts or ends between the two halves of a surrogate pair.
func typedTextReplacement(value: String, selection: CFRange, text: String) -> (value: String, caret: Int)? {
    let units = Array(value.utf16)
    guard selection.location >= 0, selection.location <= units.count,
          selection.length >= 0, selection.length <= units.count - selection.location
    else {
        return nil
    }

    let end = selection.location + selection.length
    func splitsSurrogatePair(_ offset: Int) -> Bool {
        offset > 0 && offset < units.count
            && UTF16.isLeadSurrogate(units[offset - 1]) && UTF16.isTrailSurrogate(units[offset])
    }
    guard !splitsSurrogatePair(selection.location), !splitsSurrogatePair(end) else {
        return nil
    }

    let range = NSRange(location: selection.location, length: selection.length)
    return ((value as NSString).replacingCharacters(in: range, with: text), selection.location + text.utf16.count)
}

/// The reads and writes the accessibility text write needs, injected so the sequence can be tested without
/// Accessibility permission. Production binds them to one focused element.
struct TypedTextWriteBindings {
    var isSelectedTextSettable: () -> Bool
    var isValueSettable: () -> Bool
    var isSelectionSettable: () -> Bool
    var readValue: () -> String?
    var readSelection: () -> CFRange?
    /// Pure. Whether a value is a placeholder text that the app reports as the value of an empty field without exposing
    /// it through a placeholder attribute.
    var isKnownPlaceholder: (String) -> Bool
    /// The live AXPlaceholderValue and AXPlaceholder strings, read only to tell a placeholder-only field from text.
    var readPlaceholders: () -> [String]
    /// The non-empty static text under the element, normalized, read only when the value matches a placeholder.
    var readDescendantTexts: () -> [String]
    var isStillFocused: () -> Bool
    var writeSelectedText: (String) -> AXError
    var writeValue: (String) -> AXError
    var writeSelection: (CFRange) -> AXError
    /// Waits briefly before the value is read again after an AXSelectedText write, for an editor that applies the
    /// write asynchronously. Production sleeps a few tens of milliseconds; tests record the call instead.
    var pauseBeforeReRead: () -> Void
    /// Debug output. Receives booleans, counts and outcome names only, never the value or the typed text.
    var log: (String) -> Void = { _ in }
}

private let readTextFirstSuffix = "Read the current text before retrying."
private let readStateFirstSuffix = "Read the app state and try again."

/// How many times the value is read again, after one pause each, when the first read after an AXSelectedText write
/// does not show the typed text yet. With the production pause this bounds the wait at roughly 160 ms.
let selectedTextReCheckLimit = 4

/// Writes typed text into the focused element through accessibility: into AXSelectedText when it is settable (the
/// control keeps its caret and rich text), otherwise into AXValue at the selection, followed by moving the caret to
/// the end of the inserted text.
///
/// False only when nothing was written: no write was attempted, or an AXSelectedText write was read back and verified
/// to have changed nothing. Throws once a write was attempted and failed, may have landed, or could not be verified.
/// Every check that can fail without a write runs before the first write, and nothing here posts keys: the caller
/// sends keys only on false, so a write that may have half-landed is never typed a second time.
///
/// An AXSelectedText write is trusted only when it is read back. Chromium's contenteditable answers .success to it and
/// may insert nothing, so the value and selection are read first (unreadable: no write, false), and after the write
/// the value is read again, re-checked a few times for an editor that applies it asynchronously. The typed text in
/// place of the selection is success. A value and selection exactly as before is a verified no-op: nothing was written,
/// so this returns false and the caller sends keys. Any other result throws.
func writeTypedTextThroughAccessibility(_ text: String, isSecure: Bool, bindings: TypedTextWriteBindings) throws -> Bool {
    // A password field answers "" for its value, so any write here would replace the secret.
    if isSecure {
        return false
    }

    if bindings.isSelectedTextSettable() {
        return try writeTypedTextThroughSelectedText(text, bindings: bindings)
    }

    let valueWritable = bindings.isValueSettable()
    let rangeWritable = bindings.isSelectionSettable()
    let originalValue = bindings.readValue()
    let originalSelection = bindings.readSelection()
    bindings.log(
        "type_text value_writable=\(valueWritable) range_writable=\(rangeWritable) "
            + "value_readable=\(originalValue != nil) selection_readable=\(originalSelection != nil)"
    )
    guard valueWritable, rangeWritable, let original = originalValue, let selection = originalSelection else {
        return false
    }

    let base = typedTextSpliceBase(
        reportedValue: original,
        isKnownPlaceholder: bindings.isKnownPlaceholder,
        readPlaceholders: bindings.readPlaceholders,
        readDescendantTexts: bindings.readDescendantTexts
    )
    guard let replacement = typedTextReplacement(value: base, selection: selection, text: text) else {
        return false
    }

    guard bindings.readValue() == original,
          let current = bindings.readSelection(),
          current.location == selection.location, current.length == selection.length
    else {
        throw ComputerUseError.stateUnavailable("type_text text or selection changed before input. \(readStateFirstSuffix)")
    }

    guard bindings.isStillFocused() else {
        throw ComputerUseError.stateUnavailable("type_text focus changed before input. \(readStateFirstSuffix)")
    }
    let result = bindings.writeValue(replacement.value)
    guard result == .success else {
        throw ComputerUseError.message(
            "type_text AXUIElementSetAttributeValue(AXValue) failed with \(result.rawValue). \(readTextFirstSuffix)"
        )
    }

    guard bindings.isStillFocused() else {
        throw ComputerUseError.stateUnavailable(
            "type_text focus changed after writing; caret was not moved. \(readTextFirstSuffix)"
        )
    }
    guard bindings.readValue() == replacement.value else {
        throw ComputerUseError.stateUnavailable(
            "type_text value changed after writing; caret was not moved. \(readTextFirstSuffix)"
        )
    }

    let caret = CFRange(location: replacement.caret, length: 0)
    guard bindings.writeSelection(caret) == .success,
          let applied = bindings.readSelection(),
          applied.location == caret.location, applied.length == 0
    else {
        throw ComputerUseError.stateUnavailable(
            "type_text wrote the text but could not restore the caret. \(readTextFirstSuffix)"
        )
    }
    return true
}

/// The AXSelectedText write with its read-back (see `writeTypedTextThroughAccessibility`). False only when nothing was
/// written: the write was not attempted because it could not be verified, or it was verified to have changed nothing.
private func writeTypedTextThroughSelectedText(_ text: String, bindings: TypedTextWriteBindings) throws -> Bool {
    guard let original = bindings.readValue(), let selection = bindings.readSelection() else {
        bindings.log("type_text selected_text_outcome=unverifiable")
        return false
    }
    // The value an inserted text would produce. A field that shows only its placeholder may report the placeholder as
    // its value, so the value spliced into the placeholder-free base is accepted as well.
    let base = typedTextSpliceBase(
        reportedValue: original,
        isKnownPlaceholder: bindings.isKnownPlaceholder,
        readPlaceholders: bindings.readPlaceholders,
        readDescendantTexts: bindings.readDescendantTexts
    )
    let expected = Set([base, original].compactMap { typedTextReplacement(value: $0, selection: selection, text: text)?.value })
    guard !expected.isEmpty else {
        bindings.log("type_text selected_text_outcome=unverifiable")
        return false
    }

    guard bindings.isStillFocused() else {
        throw ComputerUseError.stateUnavailable("type_text focus changed before input. \(readStateFirstSuffix)")
    }
    let result = bindings.writeSelectedText(text)
    guard result == .success else {
        throw ComputerUseError.message(
            "type_text AXUIElementSetAttributeValue(AXSelectedText) failed with \(result.rawValue). "
                + readTextFirstSuffix
        )
    }

    var current = bindings.readValue()
    var reChecks = 0
    while current.map({ !expected.contains($0) }) ?? true, reChecks < selectedTextReCheckLimit {
        bindings.pauseBeforeReRead()
        reChecks += 1
        current = bindings.readValue()
    }

    if let current, expected.contains(current) {
        bindings.log("type_text selected_text_outcome=inserted re_checks=\(reChecks)")
        return true
    }
    if current == original,
       let after = bindings.readSelection(),
       after.location == selection.location, after.length == selection.length
    {
        bindings.log("type_text selected_text_outcome=unchanged re_checks=\(reChecks)")
        // The caller posts keys next, and they go to whatever holds focus. The re-check took time, and a write
        // ignored because focus left the field looks the same as one Chromium ignored, so focus is checked again.
        guard bindings.isStillFocused() else {
            throw ComputerUseError.stateUnavailable(
                "type_text focus changed and the AXSelectedText write inserted nothing; no keys were sent. "
                    + readStateFirstSuffix
            )
        }
        return false
    }
    bindings.log("type_text selected_text_outcome=unexpected value_readable=\(current != nil) re_checks=\(reChecks)")
    throw ComputerUseError.stateUnavailable(
        "type_text could not confirm the text written through AXSelectedText. \(readTextFirstSuffix)"
    )
}

/// Drops zero-width spaces and surrounding whitespace, the way editors pad an empty or placeholder-only field.
func normalizeEditablePlaceholderText(_ value: String) -> String {
    value
        .replacingOccurrences(of: "\u{200B}", with: "")
        .trimmingCharacters(in: .whitespacesAndNewlines)
}

/// Pure. The text the selection range indexes into, decided from `reportedValue`, the value the range was read
/// against. A field that shows only its placeholder reports the placeholder as its value; for it this returns "", so
/// typed text replaces the placeholder instead of being spliced into it. The value is never read again here: a second
/// read can fail on its own, and a failed read counted as an empty field would turn the splice into a whole-field
/// replace. The placeholder attributes are read only for a non-blank value, and the static text under the element
/// only when the value matches a placeholder; real text there keeps the reported value.
func typedTextSpliceBase(
    reportedValue: String,
    isKnownPlaceholder: (String) -> Bool,
    readPlaceholders: () -> [String],
    readDescendantTexts: () -> [String]
) -> String {
    let normalizedValue = normalizeEditablePlaceholderText(reportedValue)
    guard !normalizedValue.isEmpty else {
        return reportedValue
    }
    let matchesPlaceholder = isKnownPlaceholder(normalizedValue)
        || readPlaceholders().contains(where: { normalizeEditablePlaceholderText($0) == normalizedValue })
    guard matchesPlaceholder else {
        return reportedValue
    }
    let hasRealText = readDescendantTexts().contains(where: {
        !normalizeEditablePlaceholderText($0).isEmpty && !isKnownPlaceholder($0)
    })
    return hasRealText ? reportedValue : ""
}
