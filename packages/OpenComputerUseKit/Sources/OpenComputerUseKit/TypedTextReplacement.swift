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
    /// Debug output. Receives booleans only, never the value or the typed text.
    var log: (String) -> Void = { _ in }
}

private let readTextFirstSuffix = "Read the current text before retrying."
private let readStateFirstSuffix = "Read the app state and try again."

/// Writes typed text into the focused element through accessibility: into AXSelectedText when it is settable (the
/// control keeps its caret and rich text), otherwise into AXValue at the selection, followed by moving the caret to
/// the end of the inserted text.
///
/// False only when nothing was written. Throws once a write was attempted and failed or could not be verified.
/// Every check that can fail without a write runs before the first write, and nothing here posts keys: the caller
/// sends keys only on false, so a write that may have half-landed is never typed a second time.
func writeTypedTextThroughAccessibility(_ text: String, isSecure: Bool, bindings: TypedTextWriteBindings) throws -> Bool {
    // A password field answers "" for its value, so any write here would replace the secret.
    if isSecure {
        return false
    }

    if bindings.isSelectedTextSettable() {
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
        return true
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
