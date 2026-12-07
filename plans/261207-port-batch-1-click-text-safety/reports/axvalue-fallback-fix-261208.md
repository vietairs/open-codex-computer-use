# AXValue fallback after an ignored AXSelectedText write

Date: 2026-12-08. Branch `feat/port-batch-1-click-text-safety` (PR #48), on top of c9f3181. Not committed.

## What changed

- `TypedTextReplacement.swift`: the AXValue path moved unchanged into a private helper, `writeTypedTextThroughValue`. Both branches call it: the branch where AXSelectedText is not settable, and the verified no-op branch of `writeTypedTextThroughSelectedText`. In the no-op branch, the existing focus check still runs first and still throws when focus moved. The helper then does every check of the value path: value and range settable, readable, splice base with placeholder handling, value and selection re-checked unchanged, focus, write, read-back equal, caret write and read-back. It returns false (so keys are posted) only when no AXValue write could be attempted. All throw rules stay. Nothing in this file posts keys. The unverifiable exit (value or selection unreadable before the AXSelectedText write) still returns false directly.
- Doc comments updated in `TypedTextReplacement.swift`, `TypeTextDelivery.swift` (`deliverTypedText`) and `ComputerUseService.swift` (`typeTextUsingAccessibility`). The production bindings did not change.
- Docs: `docs/ARCHITECTURE.md` and `docs/RELIABILITY.md` (type_text text), `docs/changes/feat-port-batch-1-click-text-safety.md`, `docs/histories/2026-12/20261207-2105-type-text-write-path.md` (fourth M-U6 result, new fallback, focus probe count, design intent wording, residual risk). A 4-line entry was appended to `implementation-notes.md`.

## Tests (`TypedTextWriteSequenceTests.swift`)

New fixtures: `selectedTextNoOp(valueSettable:...)` and `selectedTextNoOpThenValuePath(valueAfter:)`.

1. `testSelectedTextNoOpFallsBackToTheValueSpliceWithoutKeys`: writes are `writeSelectedText(X)`, `writeValue(hello X)`, `writeSelection(7,0)`. The full read and write order after the no-op is pinned. Returns true. Through `deliverTypedText` the result is `.setFocusedValue` with 0 key posts.
2. `testSelectedTextNoOpWithoutASettableValueReturnsFalseSoKeysAreSent` replaces `testSelectedTextWriteThatChangesNothingReturnsFalseSoKeysAreSent`. AXValue is not settable. Returns false, and the log shows the AXValue probe after the focus check. 1 key post.
3. `testSelectedTextNoOpThenUnconfirmedValueSpliceThrowsAndSendsNoKeys`: the read-back is `hello Xy`. Throws "value changed after writing". 0 key posts.
4. `testSelectedTextWriteThatLandsNeverTouchesTheValue`: AXValue is settable, and the selected-text write lands. Returns true, AXValue is never probed, and 0 key posts.

The focus-moved no-op test and the `unchanged` row of the debug-log test now use the explicit fixtures. Before this change, the old no-op tests returned false only because the fake's value queue ran empty.

## Runs

| Run | Command | Result | Exit |
|---|---|---|---|
| Red, before the fix | `swift test --filter TypedTextWriteSequenceTests` | 28 tests, 12 assertion failures in tests 1, 2 and 3; test 4 passes (it is a guard). Log: `reports/axvalue-fallback-red-261208.log` | 1 |
| Build | `swift build` | Build complete | 0 |
| Sequence tests | `swift test --filter TypedTextWriteSequenceTests` | 28 tests, 0 failures | 0 |
| Full suite | `swift test` | 1112 tests, 5 skipped, 0 failures (1109 before, plus 3 net new) | 0 |
| Docs | `bash scripts/check-docs.sh` | passed | 0 |

The full suite ran after the last code edit. Doc edits finished while it ran, but no test reads `docs/`, so the result stands.

The Swift commands ran with the Bash sandbox disabled. Those calls also ran small extra commands: the red run appended `exit=1` to its own log with `echo | tee -a`, and the build and test calls ran read-only `rg` and `echo` on their logs. No key events were sent and no GUI app was driven.

## Open questions

- Next smoke risk: the AXValue read-back and the caret read-back run at once, with no pause. If Chromium applies an AXValue write asynchronously, M-U6 will throw "value changed after writing" instead of losing text. The error text names the failed check. The owner specified the same checks, so no re-check was added. M-U6 must run again on a new signed build.
- When the fallback runs, the debug log has the `selected_text_outcome=unchanged` line followed by the value-path line (`value_writable=...`). This is enough to tell which path ran. No new log line was added.

## Status

Status: DONE
Summary: After a verified AXSelectedText no-op with focus still on the field, type_text now falls through to the checked AXValue splice through a shared helper. Keys are posted only when no accessibility write can be attempted. Four sequence tests cover the change: red before the fix (3 failing, 1 guard passing), and the full `swift test` passes (1112 tests, 5 skipped, exit 0).
Concerns: The AXValue read-back has no async re-check, so M-U6 could throw instead of inserting. M-U6 must run again on a new signed build.
Open questions: none that block. Recommended: re-run M-U6 on a signed build from this change before merge.
