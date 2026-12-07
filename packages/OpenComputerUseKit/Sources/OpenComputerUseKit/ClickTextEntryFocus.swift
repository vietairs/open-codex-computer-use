import ApplicationServices
import Foundation

/// Keyboard focus for a text field clicked in a background app.
///
/// A click delivered to an inactive app, whether as an accessibility press or as pid-posted mouse events, usually does
/// not move that app's keyboard focus: the window is not key, so its first responder stays where it was (for example
/// on a message list). type_text then correctly refuses, because it only types into a confirmed text focus. Writing
/// AXFocused = true on the clicked field makes it the app's focused element without activating or raising the app,
/// after which type_text and press_key reach the field while the user's frontmost app is left alone.
///
/// AppKit selects all of a field's text when the field takes focus, and type_text writes into the current selection.
/// So a single click that gives focus to a field that did not have it also moves the caret to the end of the value
/// (AXSelectedTextRange = {length, 0}); click then type_text adds to the text instead of replacing it. A field that
/// already had focus keeps the selection the user or agent made, a double or triple click keeps the selection it
/// makes, and a password field is left alone: its value is never read, and type_text posts keys to it.

/// Subroles that mark a text-entry control even when the role alone would not.
private let clickFocusTextEntrySubroles: Set<String> = [
    "AXSearchField",
    "AXSecureTextField",
]

/// Roles treated as text entry, including a password field that reports `AXSecureTextField` as its role rather than
/// its subrole.
private let clickFocusTextEntryRoles: Set<String> = [
    kAXTextFieldRole as String,
    kAXTextAreaRole as String,
    "AXTextView",
    kAXComboBoxRole as String,
    "AXSecureTextField",
]

/// Pure. Whether the role or subrole describes a text-entry control. The click focus write uses this alone;
/// type_text and the batch focus probe use `canUseKeyboardTextFallback`, which accepts everything this accepts plus a
/// text-entry role description (a web text area exposed as a group, for example).
func isClickFocusTextEntry(role: String?, subrole: String?) -> Bool {
    if let role, clickFocusTextEntryRoles.contains(role) {
        return true
    }
    if let subrole, clickFocusTextEntrySubroles.contains(subrole) {
        return true
    }
    return false
}

/// What the step after a click needs to know about a text-entry target, read before the click is delivered.
struct ClickTextEntryTarget: Equatable {
    /// Whether the caret goes to the end of the value once the click has focused the field: a single click on a
    /// field that did not have keyboard focus before, and not a password field.
    let movesCaretToEnd: Bool
}

/// Reads, before the click, whether the element is a text-entry target and whether it already had focus.
///
/// Nil for any other element. A click on a button costs one subrole read; the subrole is read even when the role
/// settles text entry, because a password field reports `AXTextField` with the secure subrole. The focus read runs
/// only when the caret could move, so a password field or a multi-click costs no extra read.
func clickTextEntryTargetBeforeClick(
    role: String?,
    clickCount: Int,
    readSubrole: () -> String?,
    readFocused: () -> Bool
) -> ClickTextEntryTarget? {
    let subrole = readSubrole()
    guard isClickFocusTextEntry(role: role, subrole: subrole) else {
        return nil
    }
    guard clickCount == 1, !isSecureTextElement(role: role, subrole: subrole) else {
        return ClickTextEntryTarget(movesCaretToEnd: false)
    }
    return ClickTextEntryTarget(movesCaretToEnd: !readFocused())
}

/// Runs the focus write after a delivered click, then the caret move the target asks for. Effects are injected so the
/// decision is testable without a live app.
///
/// The settable check runs only for a text-entry target, which the caller found before the click. Returns true when
/// the focus write succeeded. A refused write is not an error: the click already happened, and type_text still fails
/// closed if the field never took focus. The caret moves only after a successful focus write, and a refused caret
/// move leaves the field as the click left it.
@discardableResult
func focusTextEntryAfterClick(
    _ target: ClickTextEntryTarget,
    isFocusSettable: () -> Bool,
    setFocused: () -> Bool,
    moveCaretToEnd: () -> Bool
) -> Bool {
    guard isFocusSettable(), setFocused() else {
        return false
    }
    if target.movesCaretToEnd {
        moveCaretToEnd()
    }
    return true
}

/// Moves the caret to the end of a text-entry element's value: AXSelectedTextRange = {length, 0}, in UTF-16 units as
/// accessibility ranges are. The length comes from AXNumberOfCharacters, which never exposes the text, and falls back
/// to the value's UTF-16 count. Returns false, having written nothing, when the length is unknown or the selection is
/// not settable; also false when the write is refused. The value itself is never written.
@discardableResult
func moveTextEntryCaretToEnd(
    readCharacterCount: () -> Int?,
    readValue: () -> String?,
    isSelectionSettable: () -> Bool,
    writeSelection: (CFRange) -> Bool
) -> Bool {
    guard let length = readCharacterCount() ?? readValue()?.utf16.count, length >= 0 else {
        return false
    }
    guard isSelectionSettable() else {
        return false
    }
    return writeSelection(CFRange(location: length, length: 0))
}

/// The clicked element's AXNumberOfCharacters, or nil when the element does not answer it as a number.
func readClickedTextEntryCharacterCount(_ element: AXUIElement) -> Int? {
    var raw: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, kAXNumberOfCharactersAttribute as CFString, &raw) == .success else {
        return nil
    }
    return (raw as? NSNumber)?.intValue
}

/// The clicked element's value as text, used only to count its length for the caret move. Never called for a password
/// field (see `clickTextEntryTargetBeforeClick`), and the text never leaves the caret move.
func readClickedTextEntryValue(_ element: AXUIElement) -> String? {
    var raw: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &raw) == .success else {
        return nil
    }
    return raw as? String
}

/// The click path's only selection write: the caret position on the clicked text-entry element.
func writeClickedTextEntrySelection(_ element: AXUIElement, _ range: CFRange) -> Bool {
    var range = range
    guard let value = AXValueCreate(.cfRange, &range) else {
        return false
    }
    return AXUIElementSetAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, value) == .success
}

/// The default path's only AXFocused write: on the clicked text-entry element, never on a window or the app.
/// Kept as its own function so the background-operation invariant test can allow exactly this one write.
func writeClickedTextEntryFocus(_ element: AXUIElement) -> Bool {
    AXUIElementSetAttributeValue(element, kAXFocusedAttribute as CFString, kCFBooleanTrue) == .success
}
