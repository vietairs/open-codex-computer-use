# Review fixes: port batch 1

Date: 2026-12-07. Inputs: `reports/code-review-261207.md`. The second named input, `reports/security-261207.md`, does not exist. A search of `plans/` for `*ecur*` found only `smoke/m-u5-secure-field.calls.json`, so no security findings were processed.

## Outcome

M1 and M2 are fixed. H1 is deferred to the owner, because the fix depends on a smoke result that has not been run. The code review reported no Critical findings. The Low findings are out of scope. The full `swift test` run is green.

## Per finding

| Finding | Result | Evidence |
| --- | --- | --- |
| H1: click followed by `type_text` can replace a field that AppKit auto-selected | Deferred to the owner (open question) | The finding is real by reasoning but has not been checked live. `phase-02-text-write-path.md:249` says "Owner decides". The proposed fix depends on the M-U1 result, which has not been run. It would also add a second AX write after the click, next to the one `AXFocused` write (`ClickTextEntryFocus.swift:79-81`) that the background invariant allows. No source code changed. The risk is now written in the history entry's "Known limits" (plan.md:107 required that). This High finding remains unfixed until the owner decides. |
| M1: wiring scans checked call sites, not helper bodies | Fixed | The finding was real: no test read the bodies of `lookupActionableElement` (`ComputerUseService.swift:1771-1783`), `typeTextUsingAccessibility` (`:2287-2323`) or `typeTextFocus` (`:2325`). The drag scan checked first-line order only. `ActionSafetyWiringTests` gained 3 tests: `testActionableLookupReadsEnabledLiveAndThrowsTheRefusal`, `testTypeTextHelpersKeepTheSecureFlagAndTheSelectedTextProbe` (this test requires `return try writeTypedTextThroughAccessibility(`, so a body that throws the result away also fails) and `testDragStepsAndFinalReleaseRunInsideTheReleaseGuard`. The drag test bounds the guard closure by the first later line equal to 8 spaces plus `}`. It requires `postDragSteps(` and `.leftMouseUp` to sit strictly inside that closure, and each to appear exactly once. |
| M2: fallback-mode redaction cost was understated and not pinned | Fixed with option (b): docs plus a pin | The measurement mostly matches the reviewer. One difference: a settable node with a string value pays 4 extra reads, not 6. With the batch call failing, the guard adds 2 single reads per live AXValue read. A valueless node reads AXValue 2 times (4 extra reads). A settable node with a string value also reads it 2 times (4 extra). A settable node without a value reads it 3 times (6 extra). The "extra" figures follow from the code path: each guarded read makes one live role read and one live subrole read. They were not measured against a build without the guard. The test pins the totals. The new test `SecureSnapshotRedactionTests.testFallbackRenderReadCostPerNodeIsPinned` pins the single-read counts for role, subrole and value: `[5,5,3]`, `[4,4,2]` and `[4,3,2]`. `docs/histories/2026-12/20261207-2105-type-text-write-path.md` now states the per-node cost. Option (a), reading AXValue once in `sanitizedValue`, is outside the phase boundaries and is an open question. |
| L1 to L6 | Not changed (out of scope: Low) | L3 has the same impact as H1. If the AXValue re-read in `editableBaseValue` fails, `spliceBase` returns `""` and the whole field is overwritten. It is raised as an open question. |

## Mutation check (proves the new scans are not vacuous)

The sources were copied to the scratchpad first. Two temporary mutations followed:

- the `AXEnabled` read in `lookupActionableElement` was changed to use a string literal;
- the mouse-up in `dragTargeted` was moved after the guard's closing brace.

`swift test --filter ActionSafetyWiringTests` then ran 14 tests with 2 failures (exit 1): `testActionableLookupReadsEnabledLiveAndThrowsTheRefusal` and `testDragStepsAndFinalReleaseRunInsideTheReleaseGuard`. Both files were then restored from the copies, and the restore was confirmed with `rg`.

## Files changed

- `packages/OpenComputerUseKit/Tests/OpenComputerUseKitTests/ActionSafetyWiringTests.swift`: 3 tests added.
- `packages/OpenComputerUseKit/Tests/OpenComputerUseKitTests/SecureSnapshotRedactionTests.swift`: 1 test added.
- `docs/histories/2026-12/20261207-2105-type-text-write-path.md`: the fallback cost sentence was corrected, and the click-then-type replacement risk was added to "Known limits".
- `plans/261207-port-batch-1-click-text-safety/implementation-notes.md`: a "Review fixes" section was added.
- No production source changed.

## Commands and exit codes

All SwiftPM commands ran from the worktree root with the Bash sandbox off, per the owner rule.

- `swift test --filter 'ActionSafetyWiringTests|SecureSnapshotRedactionTests'`: exit 0, 21 tests.
- The mutated run (`swift test --filter ActionSafetyWiringTests`): exit 1, 2 expected failures.
- `bash scripts/check-docs.sh` (sandboxed): exit 0.
- `swift build`, after the last edit: exit 0.
- `swift test` (full suite), after the last edit: exit 0. It ran 1079 tests with 5 skipped and 0 failures. The full suite was run twice, before and after the final token tightening, and both runs were green.
- Warnings: the full-test log has no `warning:` line that names `ActionSafetyWiringTests` or `SecureSnapshotRedactionTests`.
- Sandbox slip: two unsandboxed calls ran more than SwiftPM. The mutation call also ran the `cp` restore and a read-only `git diff --stat`. The first full-suite call also ran read-only `rg` over the log. Nothing else ran outside the sandbox. The count is the earlier 1075 plus the 4 new tests. The 5 skips are the existing live tests.

## Required deletions

None.

## Unresolved questions

1. H1: should M-U1 become a named merge gate, next to M-U3 and M-U6? Recommended: yes.
2. H1: if M-U1 shows select-all, should the click's focus write collapse the selection to the end of the value? The collapse would apply only when the field was not focused before the write. Recommended: yes, as a follow-up after M-U1. The alternative is to document the behavior in the PR body and the tool guidance.
3. M2: may `sanitizedValue` read AXValue once instead of twice (option (a))? That change is outside the phase boundaries. Recommended: do it as a follow-up PR. The pin added here would then be lowered on purpose.
4. L3: should the splice-base fallback be raised to High and fixed before merge? The fix would decide "placeholder" from `original` and never treat a failed read as an empty field. Recommended: yes, because the impact is the same silent whole-field overwrite as H1.
5. The security review report `security-261207.md` is missing. Should the security review be re-run before merge? Recommended: yes.
