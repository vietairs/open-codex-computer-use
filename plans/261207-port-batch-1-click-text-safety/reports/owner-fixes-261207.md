# Owner-approved review fixes — report (2026-12-07)

Source of the decisions: `reports/auto-decisions-261207-port-batch-1.md` entry 7. All four items are done. After the last code edit, `swift build` exit 0, full `swift test` exit 0 (1089 tests, 5 skipped, 0 failures; 1079 before plus 10 new), and `bash scripts/check-docs.sh` exit 0. No commit, no push, no network. No file deleted.

## 1. Splice base from the first value read (code review L3)

- Change: the placeholder decision is now the pure `typedTextSpliceBase(reportedValue:isKnownPlaceholder:readPlaceholders:readDescendantTexts:)` in `TypedTextReplacement.swift`, called by `writeTypedTextThroughAccessibility` with the first value read. It never reads AXValue again. A value read that fails before the write now hits the existing pre-write check and throws "type_text text or selection changed before input. Read the app state and try again." with nothing written. `editableBaseValue` is removed; `TypedTextWriteBindings.spliceBase` is replaced by `isKnownPlaceholder`, `readPlaceholders`, `readDescendantTexts`.
- The Lark placeholder literal stays byte-identical in `ComputerUseService.swift` (plan criterion 5); it is injected as `isKnownPlaceholder`. `normalizeEditablePlaceholderText` moved to file scope in `TypedTextReplacement.swift`.
- Files: `Sources/OpenComputerUseKit/TypedTextReplacement.swift`, `Sources/OpenComputerUseKit/ComputerUseService.swift`, `Tests/.../TypedTextWriteSequenceTests.swift`, `Tests/.../TypedTextReplacementTests.swift`, `Tests/.../ActionSafetyWiringTests.swift` (paths under `packages/OpenComputerUseKit/`).
- Tests:
  - `TypedTextWriteSequenceTests.testFailedValueReReadThrowsInsteadOfReplacingTheWholeField` — true red. With the old semantics moved unchanged into the helper, it wrote `writeValue(X)` over `hello world` and did not throw (`swift test --filter TypedTextWriteSequenceTests`, exit 1). Green after the fix, test unchanged.
  - `TypedTextWriteSequenceTests.testValueThatMatchesThePlaceholderButHasRealTextBelowIsSpliced`; `testPlaceholderValueIsReplacedNotSpliced` now uses the placeholder attribute; the value-path order test logs `readPlaceholders` in place of `spliceBase`.
  - `TypedTextReplacementTests`: 5 pure splice-base tests (real text, blank value, placeholder attribute match, known placeholder, real text below a match), each also pinning which lookups ran.
  - `ActionSafetyWiringTests.testTypeTextHasNoSeparateSpliceBaseValueRead`; the type_text helper scan requires `readPlaceholders:` and `readDescendantTexts:`; `editableBaseValue` removed from the secret-reader allowlist on purpose.
- Green: `swift test --filter 'TypedTextWriteSequenceTests|TypedTextReplacementTests|ActionSafetyWiringTests'` exit 0.

## 2. perform_secondary_action outcome grading (security medium)

- Change: new pure `checkSecondaryActionResult(_:action:)` in `ClickOutcomeGrading.swift`. `failure` and `cannotComplete` throw `clickMayHaveActedMessage(what: rawAction, result:)`; every other non-success code keeps "AXUIElementPerformAction failed with <code>". No retry. `performSecondaryAction` calls it right after its single `AXUIElementPerformAction`.
- Files: `Sources/OpenComputerUseKit/ClickOutcomeGrading.swift`, `Sources/OpenComputerUseKit/ComputerUseService.swift`, `Tests/.../ClickOutcomeGradingTests.swift`, `Tests/.../ActionSafetyWiringTests.swift`.
- Tests:
  - `ClickOutcomeGradingTests.testSecondaryActionAnswersThatMayComeAfterTheActionSayItMayHaveRun` — every `AXError` case; compile red before the helper existed (exit 1).
  - `ActionSafetyWiringTests.testSecondaryActionGradesTheAnswerAfterPerformingTheAction` — the call follows the one `AXUIElementPerformAction(` and the raw message literal is gone from the body; true red on the unfixed call site (exit 1).
- Green: `swift test --filter 'ClickOutcomeGradingTests|ActionSafetyWiringTests'` exit 0.

## 3. Docs

- M-U1 is a named merge gate next to M-U3 and M-U6, with the conditional follow-up (caret to the end after click focus, only when the field was not focused before), in: `plan.md` criterion 8 and its risk row, `phase-02-text-write-path.md` (M-U1 leg and risk row), `docs/histories/2026-12/20261207-2105-type-text-write-path.md`, `docs/changes/feat-port-batch-1-click-text-safety.md`.
- Fix 1 recorded in the type_text history entry (new key action plus a known residual) and the change fragment. Fix 2 recorded in `docs/histories/2026-12/20261207-2033-click-chain-safety.md` and the change fragment.
- `docs/ARCHITECTURE.md`: the `perform_secondary_action` and type_text splice sentences updated to match (doc-sync rule in AGENTS.md).
- `bash scripts/check-docs.sh` exit 0.

## 4. Follow-ups

- `plans/261207-port-batch-1-click-text-safety/follow-ups.md`: the six items requested (conditional M-U1 caret-to-end, single AXValue read in `sanitizedValue` with the fallback cost pin lowered on purpose, harder password detection, `invalidUIElement` self-closing-sheet smoke first, x/y click disabled check, secure-focus re-check before posting keys).

## Commands and exit codes

| Command (from the worktree root; SwiftPM with the Bash sandbox off) | Exit |
|---|---|
| `swift test --filter TypedTextWriteSequenceTests` (old semantics in the helper, red run) | 1 |
| `swift test --filter 'TypedTextWriteSequenceTests\|TypedTextReplacementTests\|ActionSafetyWiringTests'` (after fix 1) | 0 |
| `swift test --filter ActionSafetyWiringTests` (secondary-action wiring, red run) | 1 |
| `swift test --filter ClickOutcomeGradingTests` (compile red) | 1 |
| `swift test --filter 'ClickOutcomeGradingTests\|ActionSafetyWiringTests'` (after fix 2) | 0 |
| `swift build` (final) | 0 |
| `swift test` (final, full: 1089 tests, 5 skipped, 0 failures) | 0 |
| `bash scripts/check-docs.sh` (sandboxed) | 0 |
| plan criterion 5 diff CJK check (`git diff 8b38b9f -- packages docs \| rg "^\+.*[CJK]"`) | 1 (no match) |
| plan criterion 5 new-file CJK check (`git ls-files --others --exclude-standard -- packages docs plans/261207-port-batch-1-click-text-safety/follow-ups.md \| xargs rg -n "[CJK]"`, sandboxed) | 1 (no match) |
| plan criterion 4 forbidden-symbol `rg` over `packages apps scripts` | 1 (no match) |

## Test labels (plan criterion 3)

- True red, run red: `testFailedValueReReadThrowsInsteadOfReplacingTheWholeField`, `testSecondaryActionGradesTheAnswerAfterPerformingTheAction`.
- Compile red, run red: `testSecondaryActionAnswersThatMayComeAfterTheActionSayItMayHaveRun`.
- Compile red by construction, not run red: the 5 pure splice-base tests in `TypedTextReplacementTests`.
- Red at 8b38b9f by construction, not run red: `testTypeTextHasNoSeparateSpliceBaseValueRead`.
- Regression pin: `testValueThatMatchesThePlaceholderButHasRealTextBelowIsSpliced`.
- The labels are also in `phase-01-click-chain-safety.md` and `phase-02-text-write-path.md` under "Review follow-up tests".

## Notes

- Sandbox slip: three unsandboxed calls ran more than SwiftPM. One ran `edit5.py`, which wrote `ActionSafetyWiringTests.swift`, before the red run. One ran `sed -i`, which wrote `ClickOutcomeGradingTests.swift`, before the compile-red run. One ran `edit7.py`, which wrote `ClickOutcomeGrading.swift` and `ComputerUseService.swift`, before the green run. All six unsandboxed calls also ran read-only `rg`, `tail` and `echo` over the SwiftPM logs. Every write stayed inside the worktree and is part of the change above.

- The secondary-action message starts with "click:" and says "no other click method was tried", because the owner asked for the existing click wording unchanged.
- Known residual (recorded, not a follow-up): a field whose real text equals its placeholder attribute, with no static text below it, still counts as empty.
- Required deletions: none.
