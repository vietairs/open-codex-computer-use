# Caret-to-end after click focus: independent verify (2026-12-07)

Scope: uncommitted `git diff` on `feat/port-batch-1-click-text-safety` (HEAD 31c24b2). Code files:
`ClickTextEntryFocus.swift`, `ComputerUseService.swift`, `ClickTextEntryFocusTests.swift`, `ActionSafetyWiringTests.swift`.
Docs: `docs/ARCHITECTURE.md`, `docs/RELIABILITY.md`, `docs/changes/feat-port-batch-1-click-text-safety.md`,
`docs/histories/2026-12/20261207-2105-type-text-write-path.md`. The implementer's report (`caret-fix-261207.md`) was not used as evidence.

Verdict: correct by the code and the unit tests. Suite green. One small defect fixed (password classification fell open when the live subrole read failed). AppKit timing is not proven by unit tests: M-U1, M-U3 and M-U6 must run again on a new signed build.

## Checklist against the code

| Requirement | Result | Evidence |
|---|---|---|
| Caret moves only when the element was not focused before the click | PASS | `clickTextEntryTargetBeforeClick` runs in `click()` before `switch clickMethod`. It reads live `AXFocused` (`liveIsFocused`) and sets `movesCaretToEnd = !focused`. The wiring test pins the order: pre-click read < dispatch < focus write < caret move. |
| Password fields never read | PASS (after fix) | `isSecureTextElement(role, subrole)` makes `movesCaretToEnd = false`. Then the caret closure never runs, so neither `AXNumberOfCharacters` nor `AXValue` is read. The focus read is skipped too. Gap fixed: see Finding 1. |
| Length in UTF-16 units | PASS | Primary source: `AXNumberOfCharacters` (the AX count, UTF-16). Fallback: `value.utf16.count`. A test uses "a" + emoji + "é" and expects 4. |
| Failure to set the range never fails the click | PASS | Each step returns a Bool and never throws: unknown length, unsettable `AXSelectedTextRange`, `AXValueCreate` nil, refused write. `focusTextEntryAfterClick` throws nothing, and its result is discarded. |
| Value never written | PASS | `writeClickedTextEntrySelection` writes only `kAXSelectedTextRangeAttribute`. The wiring test asserts that the helper has no `kAXValueAttribute`. |
| No change for non-text controls | PASS | `isClickFocusTextEntry` false gives target nil, so there is no focus write and no caret move. Cost is one live subrole read, now before the click instead of after (the base also read at most one). Right and middle buttons give target nil, as before. |
| No regression to double-press safety | PASS | `performAXClickSequence`, `performNonAXClickFallback` and `performExplicitMouseClick` are untouched. Suites green: ClickOutcomeGradingTests 8/8 (incl. `testClickSequenceNeverFallsBackAfterPartialDelivery`), BackgroundOperationInvariantTests 11/11 (incl. `testClickSequenceHasNoWindowFallback`), ActionSafetyWiringTests 17/17. |
| Every element-click path covered | PASS | One call site after the switch covers `auto`, `accessibility`, `app_post`, `sky_click` and `global`. x/y clicks never wrote focus and are unchanged. |
| Multi-click keeps its selection | PASS | `clickCount != 1` gives `movesCaretToEnd = false`. Tests cover 2 and 3. |
| Allowlist entry `ClickTextEntryFocus.swift:readClickedTextEntryValue` | Justified | It is added to `secretTextAttributeSites`, the guard on every reader of `AXValue` or `AXSelectedText`. It is safe because the only caller is the caret closure, which runs only when `movesCaretToEnd` is true (never for a secure field). The string feeds only `.utf16.count` and is never returned or logged. |
| Docs match the code | PASS | Each doc states the same rules: single primary click only, password fields excepted, field already focused keeps its selection, UTF-16, x/y unchanged, M-U1 re-run required. |

## Findings

1. **Low, fixed.** The password check used only a live `AXSubrole` read. When that read failed on a password field with role `AXTextField`, the field counted as plain. If `AXNumberOfCharacters` also failed, the caret move then read `AXValue`. The text never left the length count, but the requirement is "never read". Fix in `ComputerUseService.swift` `click()`: `readSubrole: { stringValue(of: element, attribute: kAXSubroleAttribute) ?? record.subrole }`. The snapshot record already holds the subrole. Logged in `implementation-notes.md` (Decisions).
2. **Medium, not fixable by unit tests; hand check needed.** The caret write runs after the `AXFocused` write. On `app_post`, `sky_click` and `global` the click is a posted event, so the app may handle the mouse-down after the caret write, and the caret then lands at the click point (the element center) instead of the end. On the AX paths, AppKit may select all again after the write. Only a signed-build run can show this.
3. **Medium, pre-existing, hand check suggested.** The `AXFocused = true` write still runs on a field that already had focus. This was true on the base too. If AppKit answers that write with `makeFirstResponder`, it can end and restart editing, which selects all. Then "a field that already had focus keeps its selection" would not hold, and `type_text` would replace the text. The released append path hid this. Suggested M-U1 variant: put the caret in the middle of a focused field, click that field by `element_index`, then run `type_text`. If it fails, the fix is to skip the focus write when the field was focused before the click. That needs a `wasFocused` flag beside `movesCaretToEnd`. I did not apply it, because there is no evidence yet.
4. **Low, accepted.** If a background app answers `AXFocused` false for its window's first-responder field, a field that had focus is treated as unfocused, and its caret goes to the end. The result is the released append behavior, so this is not a regression.
5. **Info.** "Failing test first" cannot be proven from the tree. By construction the new tests fail on the base: the wiring test needs `clickTextEntryTargetBeforeClick` and `moveTextEntryCaretToEnd`, which are absent at HEAD.

## Commands and results

All `swift` commands ran from `packages/OpenComputerUseKit` without the Bash sandbox. SwiftPM's own `--disable-sandbox` flag was not used.

| Command | Exit | Result |
|---|---|---|
| `swift build` (before fix) | 0 | Build complete |
| `swift test` (before fix) | 0 | 1100 tests, 5 skipped, 0 failures |
| `scripts/check-docs.sh` (before fix) | 0 | pass |
| `swift build` (after fix) | 0 | Build complete |
| `swift test` (after fix) | 0 | 1100 tests, 5 skipped, 0 failures. ClickTextEntryFocusTests 24/24, ActionSafetyWiringTests 17/17, SecureTextFieldTests 6/6, ClickOutcomeGradingTests 8/8, BackgroundOperationInvariantTests 11/11 |
| `scripts/check-docs.sh` (after fix) | 0 | pass |

## Open items

- Re-run M-U1 on a new signed build: `auto`, `accessibility` and one posted-event method (`app_post`). Add the variant from Finding 3 (field already focused, caret in the middle).
- Re-run M-U3 and M-U6 (Lark/Feishu), as the smoke report already requires.

Status: DONE_WITH_CONCERNS
