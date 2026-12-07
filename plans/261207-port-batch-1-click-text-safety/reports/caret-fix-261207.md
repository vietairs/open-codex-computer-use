# Caret to the end after click focus (fix for the M-U1 failure)

Date: 2026-12-07. Branch `feat/port-batch-1-click-text-safety`, base HEAD 31c24b2. Nothing committed or pushed.

## Outcome

After the click's `AXFocused` write, an element-index click now moves the caret to the end of the field's value (`AXSelectedTextRange` = `{UTF-16 length, 0}`). This happens only for a single primary click on a text-entry control that did not have focus before the click, and never for a password field. Build and the full test suite pass. The unit tests cannot prove AppKit timing, so M-U1 is **not** marked fixed: M-U1, M-U3 and M-U6 must run again on a new signed build.

## Root cause

- `packages/OpenComputerUseKit/Sources/OpenComputerUseKit/ComputerUseService.swift:1076` (at 31c24b2). After every element-index click, `focusTextEntryAfterClick(...)` writes `AXFocused = true` on the clicked text-entry element. This call site comes after the `switch clickMethod` (line 1028 at 31c24b2), so it runs for `auto`, `accessibility`, `app_post`, `sky_click` and `global`. AppKit selects all of a field's text when the field takes focus, through either the AX press or this write.
- `packages/OpenComputerUseKit/Sources/OpenComputerUseKit/ClickTextEntryFocus.swift:70` (at 31c24b2), `writeClickedTextEntryFocus`. This is the write itself. Before this fix, nothing after it restored the caret.
- Since the type_text port, `type_text` writes into `AXSelectedText`, which replaces that select-all. The old `AXValue` append hid the problem.
- x/y clicks never write focus, so they are out of scope and unchanged.

## Changes per file

- `Sources/OpenComputerUseKit/ClickTextEntryFocus.swift`
  - Doc header: describes the caret rule.
  - New `ClickTextEntryTarget` (field `movesCaretToEnd`).
  - New `clickTextEntryTargetBeforeClick(role:clickCount:readSubrole:readFocused:)`. It runs before the click and returns nil for an element that is not text entry. It reads the subrole once, so a button click still costs one read, and the read also catches a password field that reports `AXTextField`. It reads `AXFocused` only for a single click on a field that is not a password field.
  - `focusTextEntryAfterClick` now takes the target and a `moveCaretToEnd` effect. The caret moves only after a successful focus write.
  - New `moveTextEntryCaretToEnd`. The length comes from `AXNumberOfCharacters`, with the value's `utf16.count` as the fallback. A negative or unknown length, an `AXSelectedTextRange` that is not settable, or a refused write changes nothing and does not throw.
  - Live helpers: `readClickedTextEntryCharacterCount`, `readClickedTextEntryValue` (length only), and `writeClickedTextEntrySelection`, the one `AXSelectedTextRange` write.
  - Removed `shouldFocusTextEntryAfterClick`, which no longer had a caller.
  - Added `import Foundation` for `NSNumber`.
- `Sources/OpenComputerUseKit/ComputerUseService.swift`
  - Line 1029: `click()` reads the target before the `do { switch clickMethod`, using live `liveIsFocused(element)`, and only for a primary click.
  - Lines 1087-1100: after the click, `focusTextEntryAfterClick(textEntryTarget, ...)` with the `moveCaretToEnd` closure. The value is never written.
- `Tests/OpenComputerUseKitTests/ActionSafetyWiringTests.swift`
  - New wiring test (see below).
  - `ClickTextEntryFocus.swift:readClickedTextEntryValue` was added on purpose to `secretTextAttributeSites`. It counts length only, it never produces output, and it never runs for a secure field.
- `Tests/OpenComputerUseKitTests/ClickTextEntryFocusTests.swift`
  - The decision tests now pin `isClickFocusTextEntry`.
  - The runner tests were rewritten for the before/after API.
  - New caret tests.
- Docs, brief edits:
  - `docs/ARCHITECTURE.md`: the click focus paragraph.
  - `docs/RELIABILITY.md`: the click bullet.
  - `docs/changes/feat-port-batch-1-click-text-safety.md`: Changed, plus the Deferred M-U1 status.
  - `docs/histories/2026-12/20261207-2105-type-text-write-path.md`: the known limit, the smoke results and the file list.
- `plans/.../implementation-notes.md`: a Decisions entry.

## Tests added

`ActionSafetyWiringTests` has one new test:

- `testElementClickReadsPriorFocusBeforeClickingAndMovesTheCaretAfterTheFocusWrite`. It is a source scan of the element branch of `click()`. It checks this order: the pre-click read, then `switch clickMethod`, then `focusTextEntryAfterClick(`, then `moveTextEntryCaretToEnd(`. It also checks that the live focus read is used, and that the write helper sets `kAXSelectedTextRangeAttribute` and never `kAXValueAttribute`.

`ClickTextEntryFocusTests` (24 tests in the suite now) has 16 new tests.

Before the click:
- A button costs 1 read and is not a target.
- An unfocused field moves the caret.
- A field that already had focus keeps its selection.
- A subrole alone still makes a target.
- A password field, by role or by subrole: no caret move and no focus read.
- A double or triple click: no caret move and no focus read.

After the click:
- The order is focus, then caret.
- No caret move when the field had focus.
- No writes when focus is not settable.
- A refused focus write leaves the caret and does not throw.

Caret move:
- The caret goes to the character count, and the value is not read.
- The fallback counts in UTF-16: `"a\u{1F44B}\u{E9}"` gives 4.
- Unknown length: no write.
- Negative count: no write.
- Selection not settable: no write.
- A refused write returns false and does not throw.

### Failing-first output

1. The wiring test runs and fails on the unfixed code. Command: `swift test --filter ActionSafetyWiringTests/testElementClickReadsPriorFocus`, exit 1.

   ```
   ActionSafetyWiringTests.swift:93: error: -[OpenComputerUseKitTests.ActionSafetyWiringTests testElementClickReadsPriorFocusBeforeClickingAndMovesTheCaretAfterTheFocusWrite] : XCTUnwrap failed: expected non-nil value of type "Int" - the element click must read the target's focus before the click
   ```

   The full `ActionSafetyWiringTests` run at that point: 17 tests, 1 failure.

2. The runner and caret tests do not compile without the new API. Command: `swift build --build-tests`, exit 1.

   ```
   ClickTextEntryFocusTests.swift:54:22: error: cannot find 'clickTextEntryTargetBeforeClick' in scope
   ClickTextEntryFocusTests.swift:134:13: error: cannot find 'ClickTextEntryTarget' in scope
   ClickTextEntryFocusTests.swift:124:29: error: extra argument 'moveCaretToEnd' in call
   ClickTextEntryFocusTests.swift:121:56: error: missing argument for parameter 'readSubrole' in call
   ```

## Commands and results

Every command ran from `packages/OpenComputerUseKit`. SwiftPM ran with the Bash sandbox off and without the `--disable-sandbox` flag.

| Command | Exit | Result |
|---|---|---|
| `swift test --filter ActionSafetyWiringTests/testElementClickReadsPriorFocus` (before the fix) | 1 | 1 failure (above) |
| `swift build --build-tests` (tests added, API missing) | 1 | compile errors (above) |
| `swift build` | 0 | Build complete |
| `swift test` | 0 | 1100 tests, 5 skipped, 0 failures (`ClickTextEntryFocusTests` 24, `ActionSafetyWiringTests` 17; `BackgroundOperationInvariantTests` green) |
| `bash scripts/check-docs.sh` (repo root) | 0 | "文档骨架检查通过" (docs skeleton check passed) |
| `bash scripts/check-repo-hygiene.sh` (repo root) | 0 | "仓库基础卫生检查通过" (repo hygiene check passed) |
| `bash scripts/check-action-pinning.sh` (repo root) | 0 | "GitHub Action 固定 SHA 检查通过" (action SHA pinning check passed) |

## Decisions

- **Single click only.** A double or triple click by element index means "select the word or line". A caret move would undo that selection.
- **Caret moves only after a successful `AXFocused` write.** If the focus write is not settable or is refused, the field stays as the click left it.
- **Password fields are skipped.** The kit never reads their value or length. An AppKit select-all in a password field still lets posted keys replace the password. This is not a regression, because the released build's `AXValue` append wiped the password too.
- **Length comes from `AXNumberOfCharacters` first.** That attribute never exposes the text and is already counted in UTF-16 units.

## Limits

- **No Swift lint step.** CI (`scripts/ci.sh`) runs the docs, hygiene and action-pinning checks and defines no swift-format or swiftlint step.
- **No stale claims found elsewhere.** `docs/SECURITY.md`, the click-chain history entry, `ToolDefinitions.swift`, `LocalChannelGuidance.swift`, `MCPServer.swift` and `README.md` make no claim about the click focus write that the fix makes wrong.

- **AppKit timing.** The fix assumes the select-all has finished by the time the synchronous `AXFocused` write returns, and only a live run can show that. With the mouse-event methods (`app_post`, `sky_click`, `global`), the app handles posted events asynchronously, so the caret write could run before the app has processed the click.
- **Extra reads.** A primary click on a text field now makes 1 extra `AXFocused` read before the click. The subrole read moved to before the click. A button click still costs 1 read.

## Next hand-check run

The M-U1 re-run should also cover `click_method: app_post`, and `sky_click` if it is available, not only `auto` and `accessibility`. The concrete risk is on these mouse-event paths: if the caret write lands before the app processes the posted mouse-down, the field editor then puts the caret at the click point. That point is the middle of the text, and `type_text` would insert there. This risk existed before the fix and is not a new regression, but these paths remain unverified until the re-run covers them.

## Open questions

None. The next step is the rebuild and re-run of M-U1, M-U3 and M-U6 on a signed build.

Status: DONE_WITH_CONCERNS
