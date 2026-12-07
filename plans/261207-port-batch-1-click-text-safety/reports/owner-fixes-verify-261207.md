# Owner fixes: independent verification (2026-12-07)

Status: DONE. No defect found, no code or doc edit made by this check.

## Checks against source (not the owner-fixes report)

1. Splice path. `writeTypedTextThroughAccessibility` (TypedTextReplacement.swift) reads AXValue once, before the splice base decision. `typedTextSpliceBase` takes that first value and never reads AXValue itself; the placeholder verdict comes from the first read plus the placeholder attributes and descendant text. The pre-write check `bindings.readValue() == original` fails for a nil re-read, so it throws "type_text text or selection changed before input" before any write. `testFailedValueReReadThrowsInsteadOfReplacingTheWholeField` (values `["hello world", nil, ...]`) asserts the throw and `writes == []`. `editableBaseValue` has no remaining reference. PASS.
2. `checkSecondaryActionResult` (ClickOutcomeGrading.swift): `.success` returns; `.failure` and `.cannotComplete` throw `clickMayHaveActedMessage` ("It may have run ... Call get_app_state"); default keeps "AXUIElementPerformAction failed with <code>". `performSecondaryAction` calls it once right after the single `AXUIElementPerformAction`; no loop or retry. PASS.
3. M-U1 named merge gate: present in plan.md (criterion 8 and risk row), phase-02-text-write-path.md (smoke leg and risk row), docs/histories/2026-12/20261207-2105-type-text-write-path.md, docs/changes/feat-port-batch-1-click-text-safety.md. PASS.
4. follow-ups.md exists with 6 items: conditional caret-to-end, single AXValue read in sanitizedValue, harder password detection, invalidUIElement smoke, x/y click disabled check, secure-focus re-check before key chunks. PASS.
5. Added lines in `packages/` (diff vs 8b38b9f plus untracked files, 2036 lines): rg for finding codes (H/L/M-n, M-B/M-U), plan/phase ids, predict, Q-n, upstream PR numbers, owner-answer or entry references found nothing. No non-ASCII character at all, so no CJK. PASS.

## Commands and exit codes (worktree root, SwiftPM with the Bash sandbox off)

| Command | Exit | Result |
|---|---|---|
| `swift build` | 0 | Build complete |
| `swift test` (full) | 0 | 1089 tests, 5 skipped, 0 failures |
| `swift test --filter 'TypedTextWriteSequenceTests\|TypedTextReplacementTests\|ClickOutcomeGradingTests\|ActionSafetyWiringTests'` | 0 | 49 tests, 0 failures |

Matches the owner-fixes report (1089 tests, 5 skipped, 0 failures).

Required deletions: none.
Unresolved questions: none.
