# Fix: re-check the AXValue read-back and the caret read-back

Date: 2026-12-08. Branch `feat/port-batch-1-click-text-safety` (PR #48), uncommitted change on top of 818beeb. Git state was not touched. No GUI app was driven and no keys were sent.

## Outcome

The AXValue splice no longer reports an error for a write that Chromium applies a little later. The value read-back and the caret read-back now use the same bounded re-check as the AXSelectedText read-back. When the value never shows up, the call still throws and never posts keys, with a message that says the write may still appear. All tests pass: 1119 tests, 5 skipped, 0 failures.

## Code change (`packages/OpenComputerUseKit/Sources/OpenComputerUseKit/TypedTextReplacement.swift`)

- New private helper `readBack(_:until:bindings:)`. It reads once, then pauses and reads again until the read is accepted or `selectedTextReCheckLimit` (4) re-reads were made. It returns the last read and the re-read count. The AXSelectedText loop now uses it too. Its read and pause order is unchanged, and the pinned log-order tests still pass.
- Value read-back after the AXValue write: `readBack(readValue, until: == replacement.value)`. The focus check right after the write is kept where it was, before the loop.
  - Match: go on to the caret.
  - Still equal to `original` (the value read before the write): throw "type_text the AXValue write has not shown up yet; it may still appear. Read the current text before retrying."
  - Anything else, including an unreadable value: throw the existing "type_text value changed after writing; caret was not moved. Read the current text before retrying."
  - The function never returns false after the write, so the caller never posts keys here.
- Caret: a `writeSelection` that does not return `.success` throws at once, as before. After `.success`, the selection is read back through `readBack` until it equals the caret with length 0. If it never does, the call throws "could not restore the caret", as before.
- On success, one debug line: `type_text value_outcome=written value_re_checks=N caret_re_checks=M`. It holds counts only, never text.
- All earlier guards are unchanged. This includes the baseline check against a late AXSelectedText landing, the settable checks, the pre-write re-read, and both focus checks. Nothing in this file posts keys.
- Doc comments: the limit constant now names all three read-backs and the worst-case wait (about 480 ms per call). The value-path comment explains why only the written value counts and why a value that never shows up throws instead of returning false.

### Expected value: only the written value

The AXSelectedText path accepts the splice into the placeholder-free base and the splice into the reported value. There the app performs the splice against its own model, which may still hold the placeholder. An AXValue write sets the whole string, so the only value it can produce is `replacement.value`. Accepting the splice into the reported value would accept text that was never written. In a placeholder-only field, that value is "X" + the placeholder. It would also contradict `testPlaceholderValueIsReplacedNotSpliced`. For the "has not shown up yet" check, the baseline is `original`, the reported value. A placeholder-only field keeps reporting its placeholder until the write applies.

## Tests (`packages/OpenComputerUseKit/Tests/OpenComputerUseKitTests/TypedTextWriteSequenceTests.swift`)

New tests. Each test drives the live shape: an AXSelectedText no-op, then the AXValue splice. Each also checks the key count through `deliverTypedText`.
- `testValueWriteAppliedAsynchronouslyWithinTheReCheckIsAcceptedWithoutKeys`: the value lags 1 to 4 reads. Result: success, `writeSelection(7,0)` written, 0 keys, the expected pause count, and the `value_re_checks` log line.
- `testValueWriteThatHasNotShownUpThrowsAndSendsNoKeys`: the value stays at the baseline. Result: the new "has not shown up yet" message, no caret write, 0 keys.
- `testValueWriteThatBecomesUnexpectedThrowsAndSendsNoKeys`: the value reads "hello Xy" every time. Result: "value changed after writing", 0 keys, 4 value re-checks.
- `testCaretAppliedAsynchronouslyWithinTheReCheckIsAccepted`: the selection lags 1 to 4 reads after `writeSelection`. Result: success, 0 keys, and the `caret_re_checks` log line.
- `testCaretThatNeverShowsUpThrowsAfterTheReChecks`: the selection never matches. Result: "could not restore the caret", 0 keys, 4 caret re-checks.

Existing tests that changed:
- `testDebugLogCarriesOnlyBooleans` is renamed `testDebugLogCarriesOnlyBooleansAndCounts`. A confirmed write now adds a second debug line, so the old checks (exactly 1 line, and every line holding the probe booleans) no longer fit. It now expects 2 lines. Both lines must hold no text. The probe booleans are checked on the first line. The last line must equal the zero-re-check success line. It changed because of the new log line, not because of re-reads.
- `testValueChangedAfterWritingThrowsAndLeavesTheCaret` and the `moved` case of `testCaretThatCannotBeRestoredThrows` now repeat the wrong value or selection 5 times. Without that change both still passed, but only because the fake runs out of reads and returns nil after the first read. The error was then decided on a failed read, not on the wrong value. The assertions are unchanged.
- `testSelectedTextNoOpThenUnconfirmedValueSpliceThrowsAndSendsNoKeys` is unchanged. It still passes through the fake running out of reads. The new unexpected-value test covers the real-value case.

### Red run (before the fix)

`reports/axvalue-recheck-red-261208.log`: `swift test --filter TypedTextWriteSequenceTests` gave 35 tests and 42 failures in 6 tests, exit 1. The 6 failing tests are the 5 new tests and the changed debug-log test. Three new tests failed on behavior: the lagging value, the "has not shown up" message, and the lagging caret. Two new tests failed only on their pause-count assertion: the unexpected value and the caret that never matches. Their error message was already right, so in that part they guard against regressions. The pause count pins the new re-check.

## Runs

All Swift commands ran from `packages/OpenComputerUseKit` with the Bash sandbox disabled, as plain commands (no `--disable-sandbox`).

| Run | Result | Exit |
|---|---|---|
| `swift test --filter TypedTextWriteSequenceTests` (before the fix) | 35 tests, 42 failures in 6 tests | 1 |
| `swift test --filter TypedTextWriteSequenceTests` (after the fix, and again after the two fake adjustments) | 35 tests, 0 failures | 0 |
| `swift test` (full suite) | "Executed 1119 tests, with 5 tests skipped and 0 failures (0 unexpected) in 140.359 (140.457) seconds" (1114 before, plus 5) | 0 |
| `bash scripts/check-docs.sh` (after the last doc edit) | passed | 0 |

Lint: `scripts/ci.sh`, the Makefile and `.github` have no Swift lint step (no swiftlint, swiftformat or swift-format), so there was no lint step to run.

## Docs

- `docs/ARCHITECTURE.md`: the type_text splice now says that both read-backs are re-checked for up to about 160 ms, and that a value that never shows up is an error, never keys.
- `docs/RELIABILITY.md`: the same, naming the new error text.
- `docs/changes/feat-port-batch-1-click-text-safety.md`: the Changed line names the re-check. The Known limits line was corrected. It said a late AXSelectedText write is "typed again as keys", which has been stale since the AXValue fallback. It also now names the new limit: an AXValue write slower than the re-check is reported as an error although it may still land.
- `docs/histories/2026-12/20261207-2105-type-text-write-path.md`: the "Insert, not append" bullet names the re-check and the new error. The known-limits bullet replaces "no re-check" with the fifth M-U6 finding and this fix.
- `plans/261207-port-batch-1-click-text-safety/implementation-notes.md`: one entry appended.

## Residual risks

- An editor that applies AXValue more slowly than about 160 ms still makes the call throw, although the text may land. The message tells the caller that the write may still appear and to read the text before retrying. So a careful caller does not insert the text twice.
- Focus is checked once, right after the AXValue write, and not again after the value re-check, before the caret write. The caret write is an accessibility write on the same element, not a key post. If focus moves, the caret write cannot send text anywhere else. This matches the instruction to keep the focus check after the write.
- One call can now wait about 480 ms in the worst case: three loops of 4 pauses of 40 ms each.
- M-U6 must run again on a new signed build. This fix is proven only against fakes.

## Status

Status: DONE_WITH_CONCERNS
Summary: The AXValue value read-back and the caret read-back now re-check up to 4 times. A value that never shows up throws a distinct "has not shown up yet; it may still appear" error and sends no keys. The work was done test-first: the red run had 6 failing tests, and the full suite then passed with 1119 tests, 5 skipped and 0 failures.
Concerns: M-U6 must run again on a new signed build. The worst-case wait per call grows to about 480 ms.
Open questions: none.
