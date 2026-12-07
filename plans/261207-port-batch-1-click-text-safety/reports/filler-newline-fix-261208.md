# Filler line break in the empty Chromium editor: read-back fix (2026-12-08)

Status: done. Not committed. M-U6 must run again on a new signed build.

## Problem

The sixth M-U6 run used build 7e8abe9. The empty Claude desktop prompt reports its AXValue as `"\n"`, with selection (0,0). The AXValue splice wrote `"smoke text 1\n"`. Chromium applied the write and then reported `"smoke text 1"`. The lone line break is the empty editor's filler, and Chromium drops it once the editor holds text. The read-back accepted only an exact match, so the call threw "value changed after writing; caret was not moved", although the text had landed.

## Fix

`Sources/OpenComputerUseKit/TypedTextReplacement.swift` has a new pure helper, `typedTextExpectedReadBacks(value:selection:text:)`. It returns the splice (value and caret) and the set of read-back values that are accepted. The set always holds the spliced value. It also holds the spliced value without its last UTF-16 unit, but only when all of these are true:

- the pre-write value's last UTF-16 unit is a line feed (0x0A);
- the selection end (location + length) is before that line feed, so the line feed comes from the field, not from the typed text;
- the typed text's last UTF-16 unit is not a line feed;
- the caret after the text is <= the length of the shorter value. This always holds when the second condition holds; the check keeps the bound explicit.

Both read-backs use the helper:

- `writeTypedTextThroughValue` reads back until the value is in the accepted set. The caret is still `replacement.caret`. The "has not shown up yet" branch (value equals the pre-write value), the "value changed after writing" branch, all messages and the debug log format are unchanged.
- `writeTypedTextThroughSelectedText` builds its expected set from the helper for both `base` and `original`. This is an inference, not an observation: live, Chromium ignores the AXSelectedText write in this prompt, so nobody has seen this path drop the filler. The tolerance is applied there for consistency. An editor that does apply that write would read back the same value without the filler, and without the tolerance that landed write would throw "could not confirm". A placeholder base of `""` has no trailing line feed, so it adds nothing.

## Why this condition is correct and narrow

- **UTF-16 units, not Characters.** In Swift, `"\r\n"` is one Character, so `hasSuffix("\n")` and `dropLast()` would act on the pair. The helper checks and drops exactly one 0x0A unit. Dropping 0x0A can never split a surrogate pair.
- **The caret fits.** Let `end = location + length`, and let `n` be the value's length. The shorter value has length `n - length + text.count - 1`. The caret is `location + text.count`. So caret <= shorter length exactly when `end <= n - 1`, which is the "line feed after the selection end" condition.
- **An unchanged field is never taken for a landed write.** The text does not end in a line feed. Under that condition, the shorter value can never equal the pre-write value. If it did, the text would have to equal the selected text followed by a line feed, which would end in a line feed. Therefore the "has not shown up yet" branch, the AXSelectedText no-op detection (`expected.contains` runs before `current == original`) and the late-landing `afterIgnoredWrite` check behave as before.
- **Typed text ending in a line feed is excluded.** A read-back that lacks one line feed could then mean that the typed line feed was lost, so it is not accepted.
- **Nothing else is normalized.** NBSP, a carriage return, whitespace and placeholder text all keep exact matching.

## Tests (Tests/OpenComputerUseKitTests/TypedTextWriteSequenceTests.swift)

There are seven new tests. Each goes through a verified AXSelectedText no-op and then the AXValue splice, except where noted.

- `testEmptyChromiumEditorThatDropsItsFillerLineBreakIsAccepted`: the field is `"\n"` with selection (0,0), and the read-back is `"smoke text 1"` with a lag of 0 to 4 re-reads. The call succeeds. The writes are `writeSelectedText`, `writeValue(smoke text 1\n)` and `writeSelection(12,0)`. Delivery returns `.setFocusedValue` with 0 key posts.
- `testEmptyChromiumEditorThatKeepsItsFillerLineBreakIsAccepted`: the read-back is `"smoke text 1\n"`, and the call succeeds.
- `testFieldLineBreakAfterTheSelectionMayBeDroppedFromTheReadBack`: the field is `"a\n"` at location 1, and typing `X` succeeds for read-back `"aX"` or `"aX\n"`. The caret goes to (2,0).
- `testTypedLineBreakMissingFromTheReadBackThrowsAndSendsNoKeys`: `"line\n"` is typed into `"\n"`, and the read-back is `"line\n"`. The call throws "value changed after writing", makes no caret write, and posts 0 keys.
- `testValueWithoutATrailingLineBreakIsMatchedExactly`: the field is `"hello"`, and the read-back `"Xhell"` throws. This is exact matching, as before.
- `testExpectedReadBacksDropOnlyTheFieldsOwnLastLineFeed`: a pure test of the helper. It covers the selection over the line feed, the caret after the line feed, typed text ending in a line feed, a trailing CR, a trailing NBSP, out-of-bounds input (nil) and the caret value.
- `testSelectedTextIntoTheEmptyChromiumEditorWithoutItsFillerLineBreakIsAccepted`: an AXSelectedText write that reads back as `"smoke text 1"` from `"\n"`. The call succeeds and makes no AXValue write.

## Verification

- Red run before the fix: `reports/filler-newline-red-261208.log`. The filtered run executed 41 tests with 23 assertion failures in 3 tests. The 3 failing tests are the drop-filler test, the `"a\n"` test and the AXSelectedText test. The keep-filler test, the typed-line-feed test and the exact-match test passed before the fix, as expected: they guard behavior that already existed. The pure helper test was added after the red run, because the helper did not exist yet and the file would not compile without it.
- After the fix, `swift test --filter TypedText` ran 52 tests with 0 failures.
- The full `swift test` exited 0: "Executed 1126 tests, with 5 tests skipped and 0 failures (0 unexpected)". That is the previous 1119 plus the 7 new tests.
- `bash scripts/check-docs.sh` passed.

## Docs

The read-back tolerance is added in one clause or sentence each to `docs/ARCHITECTURE.md`, `docs/RELIABILITY.md`, `docs/changes/feat-port-batch-1-click-text-safety.md` and `docs/histories/2026-12/20261207-2105-type-text-write-path.md`. An entry is appended to `plans/261207-port-batch-1-click-text-safety/implementation-notes.md`.

## Files not touched by this phase

`git status` also shows `plans/261207-port-batch-1-click-text-safety/pipeline-progress.md` and the code-reviewer agent-memory file as modified. This phase edited neither of them.

## Open questions

None.

Status: DONE
Summary: The AXValue and AXSelectedText read-backs now also accept the spliced value without the field's own trailing line feed, which the empty Chromium editor drops. This holds only when that line feed lies after the selection end and the typed text does not end in one. The tests were written first (red log saved), and the full swift test (1126 tests) and check-docs pass.
Concerns/Blockers: None. M-U6 must run again on a new signed build.
Open questions: None.
