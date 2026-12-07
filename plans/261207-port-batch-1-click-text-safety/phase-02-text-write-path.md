---
phase: 2
title: "Text write path (#164 + #130)"
status: pending
effort: 6h
depends_on: [1]
blocks: []
---

# Phase 2: text write path (#164 + #130)

## Context

- Spec sections 5 and 6 (`reports/xia-port-spec.md`). Predict S1-S6, P1-P4, U4-U9, Q2, Q4-Q7 and conflicts C2-C5 (`reports/predict-261207-port-batch-1.md`). Counsel finding 2 and owner decision 4 (option a, drop after check).
- Upstream reference hunks. Read them, do not copy them: `reports/upstream/pr-130.diff:135-347`, `pr-164.diff:156-302`.
- `S/` = `packages/OpenComputerUseKit/Sources/OpenComputerUseKit/`, `T/` = `packages/OpenComputerUseKit/Tests/OpenComputerUseKitTests/`. Line numbers are at 8b38b9f. Phase 1 shifts some ComputerUseService lines, so find functions by name.
- Starts only after phase 1 is complete and green.

## Current behavior (verified at 8b38b9f)

- **Password wipe.** `type_text` → `deliverTypedText` (`S/TypeTextDelivery.swift:57-69`) → `.setFocusedValue` route when AXValue is settable (`typeTextRoute`, 34-39). Then `typeTextBySettingFocusedValueIfAvailable` (`S/ComputerUseService.swift:2278-2297`) writes `editableBaseValue + text` (line 2288). AppKit answers `""` for a secure field's value, so the password becomes the typed text. On any refused write (line 2293) it returns false, and `deliverTypedText` resends the text as keys, so a half-applied write can be typed twice.
- **Append, not insert.** The write ignores the selection and the caret.
- **Focus.** A single call uses the cached `snapshot.focusedElement`. A batch step reads live (`typingTargetElement`, `S/ComputerUseService.swift:49-58`, wired at 1292-1296). `BatchActionRunnerTests.swift:429-470` pins both rules.
- **Snapshot values.** The render prefetch reads `AXValue` (`S/AccessibilityAttributePrefetch.swift:10`) and so does the text-walk prefetch (line 25). Every AXValue/AXSelectedText read in `S/AccessibilitySnapshot.swift` goes through the prefetch-aware `attributeValue(of:attribute:prefetch:)` (1741-1743). The readers are `valueTypeTrait` (1673-1680), `sanitizedValue` (1797-1810), `copySelectedText` (1765-1771, called once per snapshot for the focused element at 692; today it reads through the 2-argument `stringValue`, which passes `prefetch: nil` and so makes a live single read), and the row and summary walks `descendantTexts` (2663-2688) and `descendantTextsForSummary` (2690-2718). The live 2-argument `attributeValue(of:attribute:)` (1732-1739) has no other text caller. The text-walk prefetch does not include `AXSubrole`.
- Fork facts the porter must use, not upstream's:
  - empty `text` is already rejected at the dispatcher (spec N3);
  - `setValue` has no read-back (N4);
  - `find_elements` never reads AXValue (N5);
  - `liveFocusedElement(pinned:)` (1639-1652) falls back to probing `AXFocused`, because a background app has no app-level focus (N2).

## TDD order

Record the red run in `reports/phase-02-red-run.md`, with each test labelled "true red", "compile red" or "regression pin" (green before and after, kept to stop drift).

### Step 1: failing tests

1. **`T/TypeTextDeliveryTests.swift`** (add tests).
   - *True red:* `makeTypeTextFocus(role: "AXTextField", subrole: "AXSecureTextField", roleDescription: "secure text field", isValueSettable: true)` routes to `.postKeysToProcess`, and `deliver(...)` records `setValueCalls == 0` and `postKeysCalls == 1`. It compiles today and fails today (route is `.setFocusedValue`).
   - *True red:* the same with role `"AXSecureTextField"` and subrole `nil`.
   - *Compile red:* `makeTypeTextFocus(role: "AXTextArea", subrole: nil, roleDescription: "text area", isValueSettable: false, isSelectedTextSettable: true)` routes to `.setFocusedValue`.
   - *Regression pin:* `setValue` throws, so `deliverTypedText` rethrows and `postKeysCalls == 0`. An attempted write is never resent as keys.
   - Rename `testSettableTextFieldWritesValueThenFallsBackToKeys` (100-115) to `testSettableTextFieldFallsBackToKeysOnlyWhenNoWriteWasAttempted`. Add a comment on it and on `testRefusedValueWriteOnTextControlFallsBackToProcessKeys` (57-63) saying that `setValueSucceeds: false` now means "no write was attempted".
   - The three memberwise inits at lines 8-10 must still compile unchanged.
2. **`T/SecureTextFieldTests.swift`** (new, compile red). Truth table for `isSecureTextElement(role:subrole:)`:
   - subrole only → true;
   - role only → true;
   - both → true;
   - `AXTextField` with subrole `AXSearchField` → false;
   - `nil`/`nil` → false. This is the known fail-open limit; the test says so in its name.
   - `isSecretTextAttribute` is true only for `kAXValueAttribute` and `kAXSelectedTextAttribute`. Check that `kAXTitleAttribute` and `kAXRoleAttribute` are false.
3. **`T/SecureSnapshotRedactionTests.swift`** (new). Use `FakeAccessibilityTree` and a local copy of the `TreeRenderer` setup from `T/TreeRenderReadCostTests.swift:171-195`. Build the table rows the way `makeFixture` does (`T/TreeRenderReadCostTests.swift:37-160`). Do not edit `makeFixture`: that would change the golden text and the 468 pin. The tree is one window with:
   - `secureBySubrole`: role `AXTextField`, subrole `kAXSecureTextFieldSubrole`, value `"hunter2-planted"`, selected text `"hunter2-selected"`, description `"Password"`, a frame, settable `[kAXValueAttribute]`;
   - `secureByRole`: role `"AXSecureTextField"`, no subrole, value `"hunter2-role"`, frame, settable value;
   - `plainField`: role `AXTextField`, value `"visible-text"`, description `"Name"`, frame, settable value. This node is the sanity check that values do render;
   - a table with one visible row whose cell holds a secure `AXTextField` (subrole secure, value `"hunter2-row"`), so the `descendantTexts` walk is covered.

   Tests:
   - *True red:* the rendered lines contain `visible-text` and never `hunter2`, with `supportsMultipleAttributeReads` both true and false.
   - *True red after a compile:* in the batched run, `tree.calls(on: secureBySubrole) == tree.calls(on: plainField)`, and `secureBySubrole` has no `.single(kAXValueAttribute)` and no `.single(kAXSelectedTextAttribute)` entry. Do not hard-code counts. If the two differ for a reason other than the guard, find the cause (verification behaviour 5); do not loosen the assertion.
   - *Compile red* (`copySelectedText` is private today): `tree.serving { copySelectedText(secureBySubrole) }` is nil, `copySelectedText(secureByRole)` is nil, and `tree.callCount(.single(kAXSelectedTextAttribute), on:)` is 0 for both secure nodes, in both batched and fallback mode, so no single AXSelectedText read is ever issued for a secure node. In batched mode the full call log of one `copySelectedText` call on a secure or a plain node is exactly `calls == [.multiple: 1]`: role, subrole and AXSelectedText come back in one `AXAttributePrefetch.fetch`, so the guard adds no round trip (owner decision 4, option a: the batch still carries the value and the accessor drops it). In fallback mode (the multi-attribute call fails) the guard reads role and subrole live, so this is +2 single reads per AXSelectedText read on a plain node. That cost is an explicit deviation. Pin it in the test as a named expectation, do not hide it. For a plain field with selected text `"plain-selected"` it returns `"plain-selected"`. `TreeRenderer` never calls `copySelectedText` (only `SnapshotBuilder` does, at 692), so a render test alone cannot prove the AXSelectedText rule.
4. **`T/TypedTextReplacementTests.swift`** (new, compile red). Port the two upstream tests (pr-130.diff:323-343) with English-only data:
   - `typedTextReplacement(value: "a\u{1F642}be\u{301}", selection: CFRange(location: 1, length: 2), text: "X\u{1F680}")` gives value `"aX\u{1F680}be\u{301}"` and caret `4`;
   - the other upstream rows as written. They are ASCII or escaped already;
   - the invalid-selection loop on `"\u{1F642}x"` as upstream (location -1, 4; split surrogate (1,1); negative length; `Int.max` length).
   - **Differential check (verification behaviour 2).** A brute-force reference in the test: take `Array(value.utf16)`. Reject a range that is out of bounds, or whose start or end falls between a high and a low surrogate. Otherwise splice `Array(text.utf16)` into the array and decode with `String(decoding:as: UTF16.self)`; the caret is `location + text.utf16.count`.
     - Small inputs: a seeded generator (a fixed-seed linear congruential generator, so failures reproduce) builds 500 strings of 0-8 units from ASCII, `\u{1F642}`, `\u{1D538}`, `e\u{301}` and one lone high surrogate written as `String(decoding: [0xD83D], as: UTF16.self)`. For every range `(location, length)` with `location` in -1...n+1 and `length` in -1...n+1, `typedTextReplacement` and the reference agree on nil versus non-nil, on the value and on the caret.
     - Timed large input: one 100,000-unit string with a range in the middle. It agrees with the reference and finishes under 1 second (`XCTAssertLessThan` on elapsed time; generous, to stay stable on CI).
     - If the two disagree (for example on a lone surrogate, which `NSString` and `String(decoding:)` may treat differently), investigate before choosing one (verification behaviour 5). Record the cause in `reports/phase-02-red-run.md`.
     - Compile red.
5. **`T/TypedTextWriteSequenceTests.swift`** (new, compile red). A recording fake of `TypedTextWriteBindings`. Every closure appends its name to a log. `readValue` and `readSelection` pop from scripted queues. Cases:
   - a. `isSecure: true` returns false and the log is empty (no read, no write).
   - b. SelectedText settable, focused, write `.success`: returns true. Exactly one `writeSelectedText("X")`. No `writeValue`.
   - c. SelectedText settable, write `.cannotComplete`: throws a message containing `Read the current text before retrying`. No `writeValue`, no `writeSelection`. Also run through `deliverTypedText(setValue:)`: `postKeys` is never called.
   - d. SelectedText settable, `isStillFocused` false: throws `focus changed`. Zero writes.
   - e. Value path, `"hello world"`, selection `(6,5)`, text `"X"`, read-back `"hello X"`, then selection `(7,0)`: returns true. Writes are exactly `writeValue("hello X")` and `writeSelection((7,0))`.
   - f. Value not settable, or range not settable, or value unreadable, or selection unreadable: returns false with zero writes (4 sub-cases).
   - g. Invalid selection (out of bounds): returns false with zero writes.
   - h. The second value read differs from the first, or the second selection differs: throws `text or selection changed`. Zero writes.
   - i. `writeValue` returns `.failure`: throws. No `writeSelection`.
   - j. Read-back after `writeValue` differs: throws `value changed after writing`. No `writeSelection`.
   - k. `writeSelection` fails, or the selection read back is not `(caret,0)`: throws `could not restore the caret`.
   - l. Placeholder: `spliceBase` returns `""` for the original `"Search"`, selection `(0,0)`: writes `"X"`, caret 1.
   - m. Focus lost after `writeValue` (second `isStillFocused` false): throws `focus changed`. No `writeSelection`.
   - n. The `log` closure receives only booleans. Assert that no logged line contains the scripted value text.
6. **`T/ActionSafetyWiringTests.swift`** (extend the phase 1 file).
   - *True red:* ComputerUseService.swift contains neither `typeTextBySettingFocusedValueIfAvailable` nor `typingTargetElement(`.
   - *True red:* the body of `"    func typeText(app query: String, text: String, keyMethod: KeyMethod = .auto, context: ActionContext)"` contains `liveFocusedElement(pinned: snapshot)` and `typeTextUsingAccessibility(`, and does not contain `snapshot.focusedElement`.
   - *True red:* no line in ComputerUseService.swift is a `case` that lists both `.failure` and `.cannotComplete` (order-independent: a line containing `case .`, `.failure` and `.cannotComplete`). Phase 1 removed two such lists; this phase removes the last (old line 2292).
   - *True red:* in AccessibilitySnapshot.swift, the body of `"private func attributeValue(of element: AXUIElement, attribute: String, prefetch: AXAttributePrefetch?)"` contains `isSecretTextAttribute(` and `isSecureTextElement(`. Calls to the unguarded 2-argument `attributeValue(of: element, attribute: attribute)` (lines without `prefetch:`) sit only in that body and in `urlValue` (2063-2081). Every `urlValue` caller passes `kAXURLAttribute` (1586, 1917, 2053, 2725). Pin that set of two sites.
   - *Regression pin:* every non-comment line in the kit naming `kAXValueAttribute`, `kAXSelectedTextAttribute`, `"AXValue"` or `"AXSelectedText"` sits in an allowlisted `file:function` site. Compute the set after the change and pin it with `XCTAssertEqual(Set(sites), allowlist)`, so a new reader fails the test (predict M-S4).
7. **`T/BatchActionRunnerTests.swift`.** Remove `testBatchStepReadsFocusLiveAndIgnoresPinnedFocus` and `testSingleActionKeepsSnapshotFocusAndNeverReadsLiveFocus` (429-470) with their `// MARK: - Live focus` header. They test `typingTargetElement`, which this phase removes. The `typeText` scan in item 6 replaces both: it is true red and covers single calls and batch steps. Keep `makePinnedSnapshot` if other tests use it.

### Step 2: code changes

1. **New `S/SecureTextField.swift`.** Holds `isSecureTextElement` and `isSecretTextAttribute` (Signature). Use the literal `"AXSecureTextField"` for the role (the SDK has no role constant) and `kAXSecureTextFieldSubrole` for the subrole. Doc comment, in English: AppKit answers `""` for a password value, and type_text once took that as the field's text. An app that answers in clear would put the secret into snapshots. Classification fails open when both role and subrole are unreadable.
2. **`S/AccessibilitySnapshot.swift`.**
   - In `attributeValue(of:attribute:prefetch:)` (1741-1743), before `prefetchedOrLive`, return nil when `isSecretTextAttribute(attribute)` and `isSecureTextElement(role: stringValue(of: element, attribute: kAXRoleAttribute, prefetch: prefetch), subrole: stringValue(of: element, attribute: kAXSubroleAttribute, prefetch: prefetch))`. Role and subrole are not secret, so the guard cannot recurse.
   - Make `copySelectedText` (1765) internal (drop `private`) for the test. It reads role, subrole and `AXSelectedText` in one `AXAttributePrefetch.fetch(element, attributes: AXAttributePrefetch.selectedTextAttributes)` and reads the value through `stringValue(of:attribute:prefetch:)` with that prefetch, so the secure guard in `attributeValue(of:attribute:prefetch:)` finds role and subrole prefetched and adds no round trip. Nothing else changes in that function.
   - Do not touch `renderAttributes`, `TreeRenderer`, the golden text or any other reader. They all go through this one accessor.
3. **`S/AccessibilityAttributePrefetch.swift:24-26`.** Add `static let selectedTextAttributes: [String] = [kAXRoleAttribute, kAXSubroleAttribute, kAXSelectedTextAttribute]` for `copySelectedText`. Also append `kAXSubroleAttribute` to `textWalkAttributes`. Without it, every row-text AXValue read makes a live subrole read, and `testRowTextFlatteningReadsEachNodeOnce` and the 468 pin fail. Leave `renderAttributes` and its order unchanged (`T/AXAttributePrefetchTests.swift:89-100`).
4. **`S/TypeTextDelivery.swift`.**
   - Add `var isSelectedTextSettable: Bool = false` and `var isSecure: Bool = false` to `TypeTextFocus`, with doc comments.
   - `makeTypeTextFocus` gets `isSelectedTextSettable: Bool = false` and sets `isSecure: isSecureTextElement(role:subrole:)`.
   - `typeTextRoute`: after the `acceptsKeyboardText` guard, `if focus.isSecure { return .postKeysToProcess }`. Then return `.setFocusedValue` when `isValueSettable || isSelectedTextSettable`.
   - Rewrite the `deliverTypedText` doc comment (55-56): `setValue` returns false only when no accessibility write was attempted, and then the text goes as keys. After an attempted write, it throws and nothing is resent.
   - Update the `TypeTextFocus.isValueSettable` comment ("appended" becomes "inserted at the selection").
5. **New `S/TypedTextReplacement.swift`.** Holds `typedTextReplacement` (the upstream body, pr-130.diff:142-155), `TypedTextWriteBindings` and `writeTypedTextThroughAccessibility` (Signature). Sequence, in order:
   1. `isSecure` → return false.
   2. If SelectedText is settable: check focus (throw if it moved), write the selected text, throw if the result is not `.success`, otherwise return true.
   3. Otherwise read value-settable, range-settable, value and selection. Log the four booleans. If any is missing, return false.
   4. Compute the replacement from `spliceBase(original)`. If it is nil, return false.
   5. Re-read value and selection. Throw on any change.
   6. Check focus, write the value, throw if not `.success`.
   7. Check focus, read the value back, throw on a mismatch.
   8. Write the selection `(caret, 0)`, read it back, throw on a mismatch.
   9. Return true.

   Error texts are upstream's English (pr-130.diff:220-286), each ending in "Read the current text before retrying." or "Read the app state and try again.". No message includes the value or the text. The file makes no AX calls (the writes are the injected closures). One message holds the text `AXUIElementSetAttributeValue(AXSelectedText)` in a string literal, which `BackgroundOperationInvariantTests` accepts because it names no focus or window token. Never add such a token.
6. **`S/ComputerUseService.swift`.**
   - Delete the free function `typingTargetElement` and its doc comment (49-58).
   - In `typeText(app:text:keyMethod:context:)` (1282-1324), replace lines 1291-1296 with `let focusedElement = liveFocusedElement(pinned: snapshot)` and a comment: a single call and a batch step both read focus now, because a key since the last state (for example one that opened a sheet) may have moved it. This also changes the input of the sky_key text gate (1305), which is intended.
   - Change the `setValue:` closure to `{ guard let focusedElement, let focus else { return false }; return try typeTextUsingAccessibility(text, on: focusedElement, focus: focus, snapshot: snapshot) }`.
   - `typeTextFocus(of:)` (2299-2316): pass `isSelectedTextSettable: isSettable(element: element, attribute: kAXSelectedTextAttribute)`.
   - Delete `typeTextBySettingFocusedValueIfAvailable` (2278-2297).
   - Add `private func selectedRange(of:) -> CFRange?` (the upstream body, pr-130.diff:209-217) and `private func typeTextUsingAccessibility(_:on:focus:snapshot:) throws -> Bool`. The second one builds `TypedTextWriteBindings` from the private helpers:
     - `isSettable(element:attribute:)` for the three settable checks;
     - `stringValue(of:attribute:)`;
     - `selectedRange(of:)`;
     - `spliceBase`, which is `{ original in let editable = editableBaseValue(for: element); return editable.isEmpty && !normalizeEditablePlaceholderText(original).isEmpty ? editable : original }`;
     - `isStillFocused`, which is `{ liveFocusedElement(pinned: snapshot).map { CFEqual($0, element) } ?? false }`;
     - three `AXUIElementSetAttributeValue` writes (AXSelectedText, AXValue, and AXSelectedTextRange through `AXValueCreate(.cfRange, ...)`, where a nil `AXValue` gives `.illegalArgument`);
     - `log`, gated on `inputFallbackDebugEnabled` (311).
   - Do NOT add a secure guard to `stringValue(of:attribute:)` (2464). Its AXValue readers never reach output (decision table in plan.md).
   - No `requireUsableComputerUseSession`, no `Self.focusedElement(pid:)`, no `requireCurrentTextFocus`, no `canTypeTextUsingKeyboardFallback`. The fork already covers that last one through `typeTextFocus` and `typeTextRoute`.
7. **Docs.**
   - New history `docs/histories/2026-12/<yyyyMMdd-HHmm>-type-text-write-path.md` (`scripts/new-history.sh type-text-write-path`), in English. Record:
     - the password wipe fix;
     - snapshot redaction by role or subrole, with option (a) and no extra batched reads;
     - insert at the caret and replace the selection;
     - the no-resend rule;
     - the live focus for single calls (it reverses the #23 rule; cost about 12-20 AX calls in the worst case on a background app, predict P4);
     - the dropped AXValue append when the selection range is unavailable (spec R1);
     - known limits: role and subrole both unreadable (fail open), plaintext in a descendant static text under a custom secure field (S3), an AXSelectedText write that is accepted but ignored (R2), pid keys that may not reach a background secure field (U8).
   - `docs/ARCHITECTURE.md:90`: rewrite the "prefers appending to the editable content and writing back AXValue" sentence with the new rules. Also rewrite the clause "a batch step re-reads `AXFocused` live on the pinned focus and the pinned text-entry elements": single calls read focus live too (`liveFocusedElement(pinned:)`), so it no longer applies to batch steps only. Add one sentence saying that secure fields never show AXValue or AXSelectedText in snapshots.

## Task Contract

## Signature

```swift
// S/SecureTextField.swift (new, pure, internal)
func isSecureTextElement(role: String?, subrole: String?) -> Bool
func isSecretTextAttribute(_ attribute: String) -> Bool

// S/TypeTextDelivery.swift (changed)
struct TypeTextFocus: Equatable {
    let isValueSettable: Bool
    let acceptsKeyboardText: Bool
    var isSelectedTextSettable: Bool = false
    var isSecure: Bool = false
}
func makeTypeTextFocus(role: String?, subrole: String?, roleDescription: String?, isValueSettable: Bool,
                       isSelectedTextSettable: Bool = false) -> TypeTextFocus

// S/TypedTextReplacement.swift (new, pure, internal)
func typedTextReplacement(value: String, selection: CFRange, text: String) -> (value: String, caret: Int)?
struct TypedTextWriteBindings {
    var isSelectedTextSettable: () -> Bool
    var isValueSettable: () -> Bool
    var isSelectionSettable: () -> Bool
    var readValue: () -> String?
    var readSelection: () -> CFRange?
    var spliceBase: (_ reportedValue: String) -> String
    var isStillFocused: () -> Bool
    var writeSelectedText: (String) -> AXError
    var writeValue: (String) -> AXError
    var writeSelection: (CFRange) -> AXError
    var log: (String) -> Void = { _ in }
}
/// False only when nothing was written. Throws once a write was attempted and failed or could not be verified.
func writeTypedTextThroughAccessibility(_ text: String, isSecure: Bool, bindings: TypedTextWriteBindings) throws -> Bool

// S/AccessibilitySnapshot.swift (visibility only)
func copySelectedText(_ element: AXUIElement, textLimit: SnapshotTextLimit = .defaults) -> String?

// S/ComputerUseService.swift (private, inside ComputerUseService)
private func selectedRange(of element: AXUIElement) -> CFRange?
private func typeTextUsingAccessibility(_ text: String, on element: AXUIElement, focus: TypeTextFocus,
                                        snapshot: AppSnapshot) throws -> Bool
// removed: func typingTargetElement(context:snapshotFocus:liveFocus:)
// removed: private func typeTextBySettingFocusedValueIfAvailable(_:focusedElement:)
```

## Boundaries

May create:
- `packages/OpenComputerUseKit/Sources/OpenComputerUseKit/SecureTextField.swift`
- `packages/OpenComputerUseKit/Sources/OpenComputerUseKit/TypedTextReplacement.swift`
- `packages/OpenComputerUseKit/Tests/OpenComputerUseKitTests/SecureTextFieldTests.swift`
- `packages/OpenComputerUseKit/Tests/OpenComputerUseKitTests/SecureSnapshotRedactionTests.swift`
- `packages/OpenComputerUseKit/Tests/OpenComputerUseKitTests/TypedTextReplacementTests.swift`
- `packages/OpenComputerUseKit/Tests/OpenComputerUseKitTests/TypedTextWriteSequenceTests.swift`
- `docs/histories/2026-12/<timestamp>-type-text-write-path.md`
- `plans/261207-port-batch-1-click-text-safety/smoke/TextInputFixture.swift` plus its call files, and `plans/261207-port-batch-1-click-text-safety/reports/phase-02-*.md`

May edit:
- `S/ComputerUseService.swift`: only `typingTargetElement` (delete), `typeText(app:text:keyMethod:context:)`, `typeTextFocus(of:)`, `typeTextBySettingFocusedValueIfAvailable` (delete), and the two new private functions
- `S/AccessibilitySnapshot.swift`: only `attributeValue(of:attribute:prefetch:)` and `copySelectedText` (visibility and its prefetch read)
- `S/AccessibilityAttributePrefetch.swift`: only `textWalkAttributes` and the new `selectedTextAttributes`
- `S/TypeTextDelivery.swift`
- `T/TypeTextDeliveryTests.swift`, `T/ActionSafetyWiringTests.swift`, `T/BatchActionRunnerTests.swift` (the Live focus section only)
- `docs/ARCHITECTURE.md`: only line 90

Must not edit: `TreeRenderReadCostTests.swift` (including `makeFixture`), `AXAttributePrefetchTests.swift`, `BackgroundOperationInvariantTests.swift`, `renderAttributes`, `setValue`, the `stringValue` helper in ComputerUseService, `ToolDefinitions.swift`, server instructions, `ElementSearch*`, `Decision*`, any phase 1 code other than the shared wiring test.

## Acceptance

Run from `/Users/hvnguyen/Projects/open-codex-computer-use/.claude/worktrees/port-batch-1-click-text-safety`:

```bash
swift build
swift test --filter "TypeTextDeliveryTests|SecureTextFieldTests|SecureSnapshotRedactionTests|TypedTextReplacementTests|TypedTextWriteSequenceTests|ActionSafetyWiringTests"
swift test --filter "TreeRenderReadCostTests|AXAttributePrefetchTests|BackgroundOperationInvariantTests|BatchActionRunnerTests|BackgroundFocusResolutionTests|ClickTextEntryFocusTests|LocalChannelGuidanceTests"
swift test
bash scripts/check-docs.sh
# Forbidden symbols. rg, not git grep: new files are untracked until the controller commits. Must print nothing.
rg -n "requireUsableComputerUseSession|LockedUse|AgentDisplay|TargetedQuery|AXSnapshotReadCache|ElementIdentity" packages apps scripts
# Removed and upstream-only names stay out of production code. Scoped to Sources, because the wiring test names them as literals. Must print nothing.
rg -n "typeTextBySettingFocusedValueIfAvailable|typingTargetElement|focusedElement\(pid:|requireCurrentTextFocus|pauseBeforeReadBack\([0-9.]+\)|canTypeTextUsingKeyboardFallback" packages/OpenComputerUseKit/Sources
# No CJK added, in tracked edits and in the new files. Both must print nothing.
git diff 8b38b9f -- packages docs | rg "^\+.*[\p{Han}\p{Hiragana}\p{Katakana}\p{Hangul}]"
rg -n "[\p{Han}\p{Hiragana}\p{Katakana}\p{Hangul}]" packages/OpenComputerUseKit/Sources/OpenComputerUseKit/SecureTextField.swift packages/OpenComputerUseKit/Sources/OpenComputerUseKit/TypedTextReplacement.swift packages/OpenComputerUseKit/Tests/OpenComputerUseKitTests/SecureTextFieldTests.swift packages/OpenComputerUseKit/Tests/OpenComputerUseKitTests/SecureSnapshotRedactionTests.swift packages/OpenComputerUseKit/Tests/OpenComputerUseKitTests/TypedTextReplacementTests.swift packages/OpenComputerUseKit/Tests/OpenComputerUseKitTests/TypedTextWriteSequenceTests.swift docs/histories/2026-12/*type-text-write-path.md
```
Done means all of the above pass, `reports/phase-02-red-run.md` shows each new test's red evidence and label, `TreeRenderReadCostTests` is unchanged and green (golden text and 468), and the history entry exists.

## Review follow-up tests (owner answer, auto-decisions entry 7)

The splice base is decided from the first value read (`typedTextSpliceBase`); a failed later read throws. Labels:

- `TypedTextWriteSequenceTests.testFailedValueReReadThrowsInsteadOfReplacingTheWholeField`: true red, run red (old semantics wrote `X` over `hello world`).
- `TypedTextReplacementTests`, the 5 splice-base tests: compile red by construction (they name `typedTextSpliceBase`), not run red.
- `ActionSafetyWiringTests.testTypeTextHasNoSeparateSpliceBaseValueRead`: red at 8b38b9f by construction (`editableBaseValue` exists there), not run red.
- `TypedTextWriteSequenceTests.testValueThatMatchesThePlaceholderButHasRealTextBelowIsSpliced`: regression pin.

Record: `reports/owner-fixes-261207.md`.

## Smoke legs (hand-run on a signed build; owner gate before merge)

Kit: `plans/261207-port-batch-1-click-text-safety/smoke/TextInputFixture.swift`. It re-implements pr-130.diff:348-495 plus the secure-field additions in pr-164.diff:303-374, in English, with no Locked Use code. It has a state file and call files for `open-computer-use call --calls-file`.

- **M-U1:** `click` by element_index on an NSTextField that holds `hello`, then `type_text X`. Record the result for the default click and for `click_method: accessibility`. If the field holds only `X`, AppKit selected all on focus, and the replacement follows that selection (predict U4). Write the result into the history entry and the PR body. This is a merge gate next to M-U3 and M-U6 (owner answer, `reports/auto-decisions-261207-port-batch-1.md` entry 7). If the field holds only `X` (select-all), the planned follow-up moves the caret to the end of the value after the click sets focus, only when the field was not focused before the click; it is listed in `follow-ups.md` and is not part of this branch.
- **M-U2:** replace a selection in `hello world`. The caret is kept. The value-only path works when AXSelectedText is not writable. A rejected write returns an error and sends no keystrokes.
- **M-U5:** an NSSecureTextField holding `hunter2`, then `type_text X`, gives `hunter2X`, with the app frontmost and with it in the background. The fixture focuses the secure field with the caret at the end of `hunter2` (set `AXFocused` and the selection range in the fixture), not through `click`: a click may select all (U4), and then `type_text` would correctly replace the selection. No `hunter2` appears in `get_app_state` or `find_elements` output. A secure field that answers in clear still shows no `hunter2`. Do NOT port upstream's `secretReads == 0` assertion, because option (a) still reads AXValue in the batch.
- **M-U6:** in Lark/Feishu (or another Electron rich-text input), `type_text` either lands or throws. It never reports success with an empty field and never types twice. This is a merge gate for owner answer Q2 (follow upstream #130: no AXValue append, pid keys instead).

## Risks

| Risk | L x I | Mitigation |
|---|---|---|
| After a click, `type_text` replaces text that AppKit auto-selected (U4) | Unknown x High | M-U1 merge gate (owner answer, entry 7). Record the result. On select-all, the follow-up moves the caret to the end after click focus, only for a field that was not focused before (`follow-ups.md`). |
| Electron loses the append path. Pid keys there are unreliable (R1) | M x H | M-U6 merge gate. Owner answer Q2 is binding (follow upstream #130). |
| An AXSelectedText write is accepted and ignored (R2) | M x M | Known limit (no read-back, upstream parity). PR body. |
| Read-back after an AXValue write lags on async editors, so the call throws after a write that succeeded | M x M | The error says to read before retrying, so nothing is typed twice. M-U6. |
| Extra live reads when the batch read fails (fallback mode): up to 2 per AXValue read, and 2 per `copySelectedText` read (P2) | M x L | Accepted, explicit deviation. The batched path costs zero, pinned by the equal-calls test and the 468 pin. |
| Live focus adds AX calls to single `type_text` (P4) | H x L | Accepted. Recorded in the history entry. |
| Plaintext in descendant static text under a custom secure field (S3) | L x H | Known limit in the PR body. |
| A porter brings in upstream's `focusedElement(pid:)`, which is nil for background apps, so every background type_text fails | M x H | The rg check in Acceptance, and the porter-traps table in the red-team report. |

## Rollback

Revert the phase 2 commit. That restores the append write, snapshot-focus single calls and unredacted values. No data or contract migration.
