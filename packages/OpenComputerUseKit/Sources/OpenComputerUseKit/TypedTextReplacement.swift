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

private let lineFeed = UTF16.CodeUnit(UInt8(ascii: "\n"))

/// Pure. The splice of `text` into `value` at `selection` (see `typedTextReplacement`), and the values that a read-back
/// after the write may show to prove it landed. Nil when the splice is nil.
///
/// The spliced value is always accepted. An empty Chromium contenteditable reports "\n" as its value, a filler line
/// break that it drops once the editor holds text, so the spliced value without its last line feed is accepted as
/// well, but only when that line feed is the field's own: `value` ends in a line feed after the selection end, and
/// `text` does not end in one. Only that one UTF-16 unit is dropped; nothing else is normalized. Under these conditions
/// the shorter value never equals `value`, so an unchanged field is never taken for a landed write, and the caret
/// after the text always fits in it; the caret check below only keeps that bound explicit.
func typedTextExpectedReadBacks(
    value: String,
    selection: CFRange,
    text: String
) -> (replacement: (value: String, caret: Int), accepted: Set<String>)? {
    guard let replacement = typedTextReplacement(value: value, selection: selection, text: text) else {
        return nil
    }
    let valueUnits = value.utf16
    let spliced = Array(replacement.value.utf16)
    guard valueUnits.last == lineFeed,
          selection.location + selection.length < valueUnits.count,
          text.utf16.last != lineFeed,
          spliced.last == lineFeed,
          replacement.caret <= spliced.count - 1
    else {
        return (replacement, [replacement.value])
    }
    let withoutFieldLineFeed = String(decoding: spliced.dropLast(), as: UTF16.self)
    return (replacement, [replacement.value, withoutFieldLineFeed])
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

/// How many times a read-back is repeated, after one pause each, when the first read after a write does not show it
/// yet: the value after an AXSelectedText write, the value after an AXValue write, and the selection after the caret
/// write. With the production pause this bounds each wait at roughly 160 ms, so one call waits at most about 480 ms.
let selectedTextReCheckLimit = 4

/// Reads once, then again after a pause each time, until `accepts` holds or `selectedTextReCheckLimit` re-reads were
/// made. Returns the last read and how many re-reads it took. For an editor that applies a write asynchronously.
private func readBack<Value>(
    _ read: () -> Value?,
    until accepts: (Value) -> Bool,
    bindings: TypedTextWriteBindings
) -> (value: Value?, reChecks: Int) {
    var current = read()
    var reChecks = 0
    while current.map({ !accepts($0) }) ?? true, reChecks < selectedTextReCheckLimit {
        bindings.pauseBeforeReRead()
        reChecks += 1
        current = read()
    }
    return (current, reChecks)
}

/// Writes typed text into the focused element through accessibility: into AXSelectedText when it is settable (the
/// control keeps its caret and rich text), otherwise into AXValue at the selection, followed by moving the caret to
/// the end of the inserted text.
///
/// False only when nothing was written: no write was attempted, or an AXSelectedText write was verified to have
/// changed nothing and AXValue cannot be written. Throws once a write was attempted and failed, may have landed, or
/// could not be verified. Each write's own checks run before that write, and nothing here posts keys: the caller sends
/// keys only on false, so a write that may have half-landed is never typed a second time.
///
/// An AXSelectedText write is trusted only when it is read back. Chromium's contenteditable answers .success to it and
/// may insert nothing, so the value and selection are read first (unreadable: no write, false), and after the write
/// the value is read again, re-checked a few times for an editor that applies it asynchronously. The typed text in
/// place of the selection is success. A value and selection exactly as before is a verified no-op: nothing was written,
/// so with focus still on the field the text goes through the checked AXValue path, which Chromium does apply,
/// also asynchronously. Any other result throws.
func writeTypedTextThroughAccessibility(_ text: String, isSecure: Bool, bindings: TypedTextWriteBindings) throws -> Bool {
    // A password field answers "" for its value, so any write here would replace the secret.
    if isSecure {
        return false
    }

    if bindings.isSelectedTextSettable() {
        return try writeTypedTextThroughSelectedText(text, bindings: bindings)
    }
    return try writeTypedTextThroughValue(text, bindings: bindings)
}

/// The AXValue splice at the selection, read back, followed by the caret write and its read-back. False only when no
/// write was attempted: AXValue or the selection is not settable, unreadable, or the selection does not fit the value.
///
/// Chromium applies an AXValue write asynchronously, so both read-backs are repeated a few times before they fail. The
/// written value is the only one accepted, apart from the same value without the field's own trailing line feed, which
/// an empty Chromium editor drops (see `typedTextExpectedReadBacks`): the write sets the whole value, so no other value
/// can prove it landed. A value still at its pre-write reading after the re-checks throws as well, never false: the
/// write may still land, and keys sent by the caller would type the text twice.
///
/// `afterIgnoredWrite` is the value and selection that an AXSelectedText write was verified to have left unchanged.
/// A value or selection read here that differs from it means that write landed late, so this throws: splicing the text
/// into that value, or returning false so the caller posts keys, would insert it twice.
private func writeTypedTextThroughValue(
    _ text: String,
    bindings: TypedTextWriteBindings,
    afterIgnoredWrite: (value: String, selection: CFRange)? = nil
) throws -> Bool {
    let valueWritable = bindings.isValueSettable()
    let rangeWritable = bindings.isSelectionSettable()
    let originalValue = bindings.readValue()
    let originalSelection = bindings.readSelection()
    bindings.log(
        "type_text value_writable=\(valueWritable) range_writable=\(rangeWritable) "
            + "value_readable=\(originalValue != nil) selection_readable=\(originalSelection != nil)"
    )
    if let unchanged = afterIgnoredWrite {
        let valueMoved = originalValue.map { $0 != unchanged.value } ?? false
        let selectionMoved = originalSelection.map {
            $0.location != unchanged.selection.location || $0.length != unchanged.selection.length
        } ?? false
        if valueMoved || selectionMoved {
            bindings.log("type_text selected_text_outcome=late")
            throw ComputerUseError.stateUnavailable(
                "type_text text or selection changed after the AXSelectedText write; no keys were sent. "
                    + readTextFirstSuffix
            )
        }
    }
    guard valueWritable, rangeWritable, let original = originalValue, let selection = originalSelection else {
        return false
    }

    let base = typedTextSpliceBase(
        reportedValue: original,
        isKnownPlaceholder: bindings.isKnownPlaceholder,
        readPlaceholders: bindings.readPlaceholders,
        readDescendantTexts: bindings.readDescendantTexts
    )
    guard let expected = typedTextExpectedReadBacks(value: base, selection: selection, text: text) else {
        return false
    }
    let replacement = expected.replacement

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
    let written = readBack(bindings.readValue, until: { expected.accepted.contains($0) }, bindings: bindings)
    guard let landed = written.value, expected.accepted.contains(landed) else {
        if written.value == original {
            throw ComputerUseError.stateUnavailable(
                "type_text the AXValue write has not shown up yet; it may still appear. \(readTextFirstSuffix)"
            )
        }
        throw ComputerUseError.stateUnavailable(
            "type_text value changed after writing; caret was not moved. \(readTextFirstSuffix)"
        )
    }

    let caret = CFRange(location: replacement.caret, length: 0)
    guard bindings.writeSelection(caret) == .success else {
        throw ComputerUseError.stateUnavailable(
            "type_text wrote the text but could not restore the caret. \(readTextFirstSuffix)"
        )
    }
    let placed = readBack(
        bindings.readSelection,
        until: { $0.location == caret.location && $0.length == 0 },
        bindings: bindings
    )
    guard let applied = placed.value, applied.location == caret.location, applied.length == 0 else {
        throw ComputerUseError.stateUnavailable(
            "type_text wrote the text but could not restore the caret. \(readTextFirstSuffix)"
        )
    }
    bindings.log("type_text value_outcome=written value_re_checks=\(written.reChecks) caret_re_checks=\(placed.reChecks)")
    return true
}

/// The AXSelectedText write with its read-back (see `writeTypedTextThroughAccessibility`). False only when nothing was
/// written: the write was not attempted because it could not be verified, or it was verified to have changed nothing
/// and the AXValue path that follows wrote nothing either.
private func writeTypedTextThroughSelectedText(_ text: String, bindings: TypedTextWriteBindings) throws -> Bool {
    guard let original = bindings.readValue(), let selection = bindings.readSelection() else {
        bindings.log("type_text selected_text_outcome=unverifiable")
        return false
    }
    // The value an inserted text would produce. A field that shows only its placeholder may report the placeholder as
    // its value, so the value spliced into the placeholder-free base is accepted as well. Each splice may also read
    // back without the field's own trailing line feed, the way the AXValue write does (see `typedTextExpectedReadBacks`).
    let base = typedTextSpliceBase(
        reportedValue: original,
        isKnownPlaceholder: bindings.isKnownPlaceholder,
        readPlaceholders: bindings.readPlaceholders,
        readDescendantTexts: bindings.readDescendantTexts
    )
    let expected = Set([base, original].flatMap {
        typedTextExpectedReadBacks(value: $0, selection: selection, text: text)?.accepted ?? []
    })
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

    let (current, reChecks) = readBack(bindings.readValue, until: { expected.contains($0) }, bindings: bindings)

    if let current, expected.contains(current) {
        bindings.log("type_text selected_text_outcome=inserted re_checks=\(reChecks)")
        return true
    }
    if current == original,
       let after = bindings.readSelection(),
       after.location == selection.location, after.length == selection.length
    {
        bindings.log("type_text selected_text_outcome=unchanged re_checks=\(reChecks)")
        // The AXValue write or the caller's keys come next, and keys go to whatever holds focus. The re-check took
        // time, and a write ignored because focus left the field looks the same as one Chromium ignored, so focus is
        // checked again before either.
        guard bindings.isStillFocused() else {
            throw ComputerUseError.stateUnavailable(
                "type_text focus changed and the AXSelectedText write inserted nothing; no keys were sent. "
                    + readStateFirstSuffix
            )
        }
        return try writeTypedTextThroughValue(text, bindings: bindings, afterIgnoredWrite: (original, selection))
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
