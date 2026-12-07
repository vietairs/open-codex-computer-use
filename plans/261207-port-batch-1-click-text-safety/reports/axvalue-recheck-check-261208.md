# Check: re-checked AXValue read-back and caret read-back

Date: 2026-12-08. Branch `feat/port-batch-1-click-text-safety` (PR #48). I reviewed the uncommitted change on top of 818beeb independently. I did not change git state, drive a GUI app, or send keys. I did not edit any file in the change. The only temporary edit was the red-run revert described below, and I restored the file.

## Verdict

The fix is correct for the case it targets. I found no blocking defect. All six points the task asked me to check hold. The fix is still proven only against fakes. The live rerun of the Electron type_text smoke must confirm one open point: that Chromium's landed value reads back exactly as the spliced string (see "Open point for the live rerun").

## What I checked

| Claim | Result | Evidence |
|---|---|---|
| The loops are bounded | Holds | `readBack` (TypedTextReplacement.swift:64-77) stops at `reChecks < selectedTextReCheckLimit` (4). Each loop makes at most 5 reads and 4 pauses. A nil read keeps the loop going, but the count still bounds it. |
| A loop that runs out always throws and never returns false | Holds | Value loop (lines 179-189): any value other than `replacement.value` throws. The value equal to `original` gets the "has not shown up yet" message, and anything else (nil included) gets "value changed after writing". Caret loop (lines 197-206): it throws "could not restore the caret". |
| No path posts keys after an AXValue write was attempted | Holds | `writeTypedTextThroughValue` returns false only at lines 144 and 154, and both come before `writeValue` (line 167). After line 167 the function only throws or returns true. `writeTypedTextThroughSelectedText` passes that result through unchanged (line 264). `deliverTypedText` posts keys only on false (TypeTextDelivery.swift:77-81). `ComputerUseService.typeText` (line 1323) adds no catch, and nothing in Sources retries on `stateUnavailable`. |
| The baseline double-insert guard still holds | Holds | Lines 130-142 are unchanged and still run before any value-path write. `testSelectedTextThatLandsLateIsNeverWrittenAgainThroughTheValue` and `testSelectedTextThatLandsLateWithoutASettableValueSendsNoKeys` pass. |
| The caret loop is right | Holds | A `writeSelection` that does not return `.success` throws at once, as before. After `.success`, the loop accepts only `location == caret && length == 0`. The guard after the loop checks the same condition again, so a nil last read throws too. |
| The new tests fail without the fix | Holds | See "Red run". |
| The full suite passes after the restore | Holds | See "Full run". |
| Logs hold no text | Holds | The new line is `type_text value_outcome=written value_re_checks=N caret_re_checks=M`, which holds counts only. `testDebugLogCarriesOnlyBooleansAndCounts` pins it. |

Expected value on the AXValue path: I agree that only `replacement.value` should be accepted. An AXValue write sets the whole string. Accepting the AXSelectedText-style splice into the reported value would accept "X" + placeholder in a placeholder-only field, which `testPlaceholderValueIsReplacedNotSpliced` rejects. The baseline `original` (the reported value) is also the right "not shown up" reference, because a placeholder-only field keeps reporting its placeholder until the write applies.

Interaction with a late AXSelectedText landing: without a placeholder, a late AXSelectedText insert produces exactly `replacement.value`. If it lands during the value loop, the loop accepts it, and the whole-value AXValue write then sets the same string, so the text is not doubled. A late landing after the AXValue write applied can still double the text. That risk is older than this change and is already listed in reports/axvalue-fallback-check-261208.md. This change does not make it worse.

## Red run (my own)

I backed up the fixed `TypedTextReplacement.swift` (shasum 31fa0e6c...) and replaced it with the HEAD version, keeping the new tests. Then I ran `swift test --filter TypedTextWriteSequenceTests` from the repo root, unsandboxed and without `--disable-sandbox`. The result was 35 tests and 42 failures, exit 1. The failures were in the same 6 tests as the implementer's log:

- testValueWriteAppliedAsynchronouslyWithinTheReCheckIsAcceptedWithoutKeys (20)
- testCaretAppliedAsynchronouslyWithinTheReCheckIsAccepted (16)
- testValueWriteThatHasNotShownUpThrowsAndSendsNoKeys (2)
- testDebugLogCarriesOnlyBooleansAndCounts (2)
- testValueWriteThatBecomesUnexpectedThrowsAndSendsNoKeys (1, the pause count only)
- testCaretThatNeverShowsUpThrowsAfterTheReChecks (1, the pause count only)

Restore: I copied the backup back. The file shasum matches the backup (31fa0e6c...), and `git diff --stat` for the file again shows 47 insertions and 16 deletions.

Mutation coverage, by reading the tests:
- Removing the value loop breaks the lagging-value test.
- Removing the caret loop breaks the lagging-caret test.
- Dropping the distinct message breaks the "has not shown up" test.
- Returning false when the loop runs out breaks the "has not shown up" test, because the `deliver` key count would become 1.

## Full run

After the restore, I ran `swift test` from the repo root, unsandboxed and without `--disable-sandbox`. The result was "Executed 1119 tests, with 5 tests skipped and 0 failures (0 unexpected) in 118.646 seconds", exit 0. Both baseline-guard tests passed in this run. The source file was not changed after the restore.

## Findings

No critical or high findings.

Medium (test quality, non-blocking):
- `testSelectedTextNoOpThenUnconfirmedValueSpliceThrowsAndSendsNoKeys` still gets its error because the fake runs out of reads (nil), not because it reads a real wrong value. The new `testValueWriteThatBecomesUnexpectedThrowsAndSendsNoKeys` covers the real-value case, so the behavior is pinned. The older test only proves that an unreadable value throws.

Low:
- The doc comment on `TypedTextWriteBindings.pauseBeforeReRead` (TypedTextReplacement.swift:47-48) still says the pause is used only after an AXSelectedText write. It now serves all three read-backs. The constant name `selectedTextReCheckLimit` has the same staleness. Fix the comment and leave the rename for later.
- When the last value read is nil, the call throws "value changed after writing", even if every earlier read showed the baseline. The call still throws and sends no keys, so only the wording is wrong for that rare case.
- The new "has not shown up yet" message is also what a field that rejects the input shows (for example, a numeric field with a formatter that refuses "X"). Before this change, that case threw "value changed after writing". It still throws and sends no keys. The wording "it may still appear" is optimistic there, and the caller is told to read the text first, which is the right action.
- Focus is not checked again after the value loop (up to about 160 ms) and before the caret write. The caret write is an accessibility write to the bound element and posts no keys, so it cannot send text elsewhere. This follows the owner's instruction to keep the focus check right after the write.
- `pauseBeforeReRead` is `Thread.sleep(0.04)` on the calling thread. The worst case per call grows from about 160 ms to about 480 ms, plus AX call time.

## Open point for the live rerun

The value loop accepts only an exact match with `replacement.value`. The fifth-attempt smoke shows the text landing ("smoke text 1", then "smoke text 1X"). It does not capture the raw AXValue string that the tool read back. `smoke/m-u6-electron-type.calls.json` holds only the call input. If Chromium reports the landed value with a difference, the loop never accepts and every live call still throws "value changed after writing". Possible differences are U+00A0 in place of spaces and a trailing newline. The new distinct message makes the live rerun easy to read:

- Success, with `value_re_checks=N` in the debug log (`inputFallbackDebugEnabled`): the fix works.
- "the AXValue write has not shown up yet": Chromium is slower than about 160 ms.
- "value changed after writing" while the text landed: the read-back string does not equal the splice (normalization). That needs an owner decision on the comparison, not a quiet loosening.

The live rerun must check this first, on a new signed build.

## Docs

The changes to ARCHITECTURE.md, RELIABILITY.md, the change record and the history entry match the code: about 160 ms per read-back, about 480 ms in total, and the error text. The history and change docs already used the smoke IDs before this change, so the new mentions follow the existing convention. No plan IDs or finding codes appear in code, test names or comments. The implementation-notes entry is accurate.

Status: DONE_WITH_CONCERNS
Summary: The re-check fix is correct. Both loops are bounded. A loop that runs out always throws. Nothing can post keys after an AXValue write. The baseline guard holds. I reproduced the red run (42 failures in 6 tests), restored the file, and the full suite passed (1119 tests, 5 skipped, 0 failures). I made no code changes.
Concerns: The fix is proven only against fakes. On a new signed build, the live rerun of the Electron type_text smoke must first confirm that the landed AXValue reads back exactly as the spliced string. Low items: a stale comment on `pauseBeforeReRead`, the wording for a nil last read, and a worst case of about 480 ms per call.
Open questions: If the live rerun throws "value changed after writing" while the text has landed, should the AXValue comparison normalize U+00A0 and a trailing newline? Recommended: decide only after a raw AXValue read of the field (the debug log holds counts only, never text) shows the exact difference.
