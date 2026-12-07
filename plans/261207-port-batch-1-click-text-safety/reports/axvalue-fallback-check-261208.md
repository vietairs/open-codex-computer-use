# Check: AXValue fallback after an ignored AXSelectedText write

Date: 2026-12-08. Branch `feat/port-batch-1-click-text-safety` (PR #48), uncommitted change on top of f13ceb3. Reviewer: an independent code reviewer. Git state was not touched.

## Verdict

The fallback matches the owner decision, with one blocking defect: a double insert. The reviewer fixed it in this round and added tests.

## What holds

- **Fallback only after a verified no-op, with focus on the field.** `writeTypedTextThroughSelectedText` calls `writeTypedTextThroughValue` only in the branch where the value equals `original` and the selection equals `selection` after the re-checks, and only after `isStillFocused()` passed. Focus that moved still throws, and nothing is written.
- **All value-path checks run.** The fallback calls the same helper as the not-settable branch: the settable probes, the reads, the splice base with placeholder handling, the re-check that value and selection are unchanged, focus, the write, focus again, the read-back, the caret write and the caret read-back.
- **False only when no write is possible.** After a no-op, the helper returns false only when AXValue or the range is not settable, a read fails, or the selection does not fit the value. No keys are posted in `TypedTextReplacement.swift`. A text search finds no key API in that file.
- **Secure fields untouched.** `isSecure` returns false before any probe. `testSecureFieldReadsAndWritesNothing` pins an empty log.
- **The implementer's tests fail without the change.** With the no-op branch put back to `return false` (the c9f3181 behavior), 18 assertions fail across 5 tests. These are the three new behavior tests, the not-settable test (through its log-order assertion) and the two late-landing tests below. The guard test (`testSelectedTextWriteThatLandsNeverTouchesTheValue`) passes, as it should.

## Defect found and fixed: the text could be inserted twice

**Cause.** The helper re-read the value and selection itself. Its pre-write check `readValue() == original` compared against that fresh read, not against the state the no-op was verified on. If Chromium applied the ignored AXSelectedText write after the no-op check, the helper read `hello X` with the caret at (7,0), passed every check, and wrote `hello XX`. With AXValue not settable, it returned false, and the caller posted the text as keys on top of it.

**Proof (red).** With the new tests in place and the baseline argument removed, both tests fail. The first test's log shows `writes == ["writeSelectedText(X)", "writeValue(hello XX)", "writeSelection(8,0)"]`. The second shows `keyPosts == 1`. That is 7 assertion failures in 2 tests.

**Fix** (`TypedTextReplacement.swift`). `writeTypedTextThroughValue` takes an optional `afterIgnoredWrite: (value, selection)`. The no-op branch passes the verified `original` and `selection`. Right after the helper's first reads, and before the settable guard, a read that is present and differs from that baseline throws: "type_text text or selection changed after the AXSelectedText write; no keys were sent. Read the current text before retrying." The debug log gets `type_text selected_text_outcome=late`, with no text in it. The check adds no AX reads, so the pinned read order of the fallback test still holds. Because the helper's own `original` now equals the verified value, its later pre-write re-check also compares against the verified value.

The check runs before the settable guard on purpose. In the not-settable case, a changed read is evidence that the write landed, and returning false would post the keys a second time.

**Tests added** (`TypedTextWriteSequenceTests.swift`):
- `testSelectedTextThatLandsLateIsNeverWrittenAgainThroughTheValue`: AXValue is settable, and the value path reads `hello X` with the caret at (7,0). The call throws, the only write is `writeSelectedText(X)`, and `deliverTypedText` posts 0 keys.
- `testSelectedTextThatLandsLateWithoutASettableValueSendsNoKeys`: the same case with AXValue not settable. The call throws, and 0 keys are posted.

**Docs.** In the history entry, the "Insert, not append" bullet now names the late-landing throw. The residual-risk sentence is narrowed to a write that lands after the AXValue path's first read. `docs/RELIABILITY.md` names the error. ARCHITECTURE and the change note were checked: their wording stays accurate.

## Runs

All Swift commands ran from `packages/OpenComputerUseKit` with the Bash sandbox disabled, as plain commands.

| Run | Result | Exit |
|---|---|---|
| `swift test --filter TypedTextWriteSequenceTests`, baseline argument removed (red for the new guard) | 30 tests, 7 failures, all in the 2 new tests | 1 |
| `swift test --filter TypedTextWriteSequenceTests`, no-op branch set back to `return false` (red for the implementer's tests) | 30 tests, 18 failures in 5 tests | 1 |
| `swift build` (source restored) | Build complete | 0 |
| `swift test` (full suite) | 1114 tests, 5 skipped, 0 failures (the implementer's 1112, plus 2) | 0 |
| `bash scripts/check-docs.sh` | passed | 0 |

Both red runs edited the source temporarily, and the source was restored afterwards. Line 233 was checked by text search to call `afterIgnoredWrite: (original, selection)` before the build and the full run.

## Residual risks (not blocking)

- A late AXSelectedText write that lands after the AXValue path's first read can still double the text. In the gap before the AXValue write, the whole-value write usually overwrites it, and if it lands after the write, the read-back throws. In the not-settable case, it can land in the gap before the keys are posted. This gap is narrow, and it also existed at c9f3181.
- A late landing writes two outcome lines in one debug log: `selected_text_outcome=unchanged`, then `selected_text_outcome=late`. A reader who expects one outcome per call should read the last one.
- The AXValue read-back has no async re-check. An editor that applies AXValue asynchronously makes the call throw instead of losing text. M-U6 must run again on a new signed build.

## Open questions

- After a verified no-op, an unreadable value or selection in the AXValue path still returns false, and the caller posts keys. Throwing there would follow "throw on uncertain". Returning false follows "false only when no accessibility write is possible". The owner decision fixes the second rule, so the code keeps it. Recommended: keep it as is. The no-op was just verified, and a read failure is not evidence of a landed write.

## Status

Status: DONE_WITH_CONCERNS
Summary: The fallback matches the owner decision. A double-insert path was found: the AXSelectedText write landing after the no-op check made the AXValue splice add the text again. It is fixed with a baseline check and 2 red-then-green tests. The full suite passes: 1114 tests, 5 skipped, 0 failures.
Concerns: M-U6 must run again on a new signed build. A narrow late-landing gap after the AXValue path's first read remains.
Open questions: After a no-op, should an unreadable value or selection in the AXValue path return false (keys) or throw? Recommended: keep false. That follows the owner decision, and a read failure is not evidence of a landed write.
