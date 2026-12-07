# Test report: phase 1 click chain safety (independent tester)

Worktree: `/Users/hvnguyen/Projects/open-codex-computer-use/.claude/worktrees/port-batch-1-click-text-safety`, base 8b38b9f. `cook-1a.md` was not relied on. No source or test edits were made, so `implementation-notes.md` got no entry. SwiftPM ran with the sandbox off (owner build rule); everything else sandboxed.

## Commands and results

| Command | Exit | Result |
|---|---|---|
| `swift build` | 0 | Build complete |
| `swift test --filter "ClickOutcomeGradingTests\|DisabledControlRefusalTests\|MouseReleaseOnFailureTests\|ActionSafetyWiringTests"` | 0 | 22 tests, 0 failures (Wiring 6, Grading 7, Disabled 4, MouseRelease 5) |
| `swift test --filter "BackgroundOperationInvariantTests\|SkyKeyboardSimulationTests\|LocalChannelGuidanceTests\|BatchActionRunnerTests"` | 0 | 106 tests, 0 failures |
| `swift test` (full, run twice) | 0 / 0 | 1038 tests, 5 skipped, 0 failures, 0 unexpected (both runs) |
| `bash scripts/check-docs.sh` | 0 | prints its (Chinese) pass line; script output, not repo text |
| rg forbidden symbols over packages apps scripts | 1 (no match) | prints nothing |
| `git diff 8b38b9f -- packages docs \| rg "^\+.*<CJK>"` | 1 (no match) | prints nothing |
| rg CJK over the 6 new files (source, 4 tests, history) | 1 (no match) | prints nothing |

The 12 "failed" lines in the full log are the kit's own stderr diagnostics ("disable failed", "Lock state unknown ...") from occlusion and lock tests that pass; they are not test failures.

## Per-criterion

| Criterion | Verdict | Evidence |
|---|---|---|
| Build green | PASS | exit 0 |
| Four new test classes green | PASS | 22 tests |
| Regression filter green (BackgroundOperationInvariant, SkyKeyboard, LocalChannelGuidance, BatchActionRunner) | PASS | 106 tests |
| Full suite green | PASS | 1038 / 0 failures, twice |
| check-docs | PASS | exit 0 |
| Forbidden upstream symbols absent | PASS | rg no match |
| No CJK added | PASS | both rg checks empty |
| `performAction` uses `performClickActionSequence`, keeps `availableActions` guard, no `case .failure` | PASS | diff; wiring test a |
| `selectContainingListItem` uses `clickAttributeWasSet`, no switch | PASS | diff; wiring test b |
| `lookupActionableElement` added after `lookupElement`; reads AXEnabled live; read error = unknown; fixture records pass through; `lookupElement` unchanged | PASS | diff |
| Exactly two call sites changed (click element branch, `performSecondaryAction`); fixture click, scroll, setValue, liveGeometry untouched | PASS | diff shows only 2 call-site lines; wiring tests c, d |
| Refusal runs before `windowElementClickRefusal`, `clickPoint`, cursor | PASS | lookup is first statement of branch |
| sky_key menu walk untouched, no disabled check | PASS | `SkyKeyboardSimulation*` and `BackgroundOperationInvariantTests` have no diff; wiring test e |
| Q1 binding: uncertain outcome THROWS, `skyMenuPressNote` wording ("may have run", `get_app_state`) | PASS | exact-string tests; message text checked in source |
| Fork message texts match Signature section exactly (cannotComplete, failure, partial 2 of 3, disabled, unknown-code raw text) | PASS | `testMayHaveActedMessagesUseTheForkWording`, `testUnknownAnswersKeepTheirRawErrorText`, `DisabledControlRefusalTests` |
| Differential check: 16-case AXError tables for AXPress, AXOpen, attribute, and sequence repeatCount 1 | PASS | `testEveryAXErrorIsGradedByTheStatedContract`; table is independent of the switch |
| Partial delivery never falls back; `[.success,.actionUnsupported]`, `[.success,.cannotComplete]`, `[.cannotComplete]` throw | PASS | `testClickSequenceNeverFallsBackAfterPartialDelivery` |
| Drag release: prepared before press, posted once only on failure, last delivered point, success path posts same events; `postMouseEvent`/`ToPid` carry the no-throw-after-post comment | PASS | diff; MouseRelease tests; wiring test f |
| Drag 0.05 s threshold sleep runs once before steps, not in per-step closure; no timestamp-override comment kept | PASS | diff |
| `clickGlobally/clickTargeted/clickBackgrounded`, `performAXClickSequence` (1898-1965) untouched | PASS | diff |
| No Chinese; no plan IDs, phase numbers or finding codes in code comments or test names | PASS | rg over new files and diff additions |
| No README/plugin/npm/go.mod/version hunks | PASS | git status shows only ARCHITECTURE.md, 2 sources, new files |
| Docs: history entry (English, covers stop rule, behavior change, disabled refusal and menu exemption, drag release, skyMenuPressNote split, upstream PR numbers) | PASS | `docs/histories/2026-12/20261207-2033-click-chain-safety.md` |
| ARCHITECTURE.md edits limited to the 3 bullets (secondary action, click chain, drag) | PASS | diff |
| `reports/phase-01-red-run.md` with labels (true red / compile red / regression pin) | PASS | present; wiring scan true red 5 of 6, 1 regression pin |
| Smoke kit (2 fixtures, calls JSONs M-B1..M-U7, README) | PASS (present) | files exist; hand legs not run (owner gate, needs signed build) |

## Not verified

- Smoke legs M-B1 to M-U7 need a signed build and a human (Lark/Feishu M-U3 is a merge gate per Q1/Q2). Not run here.
- Red run was not reproduced on 8b38b9f; I trusted the report only for the red labels, and confirmed the wiring tests assert real structure (they would fail on the old code since `performClickActionSequence`, `lookupActionableElement` and `preparedMouseRelease` do not exist there).

## Unresolved questions

None.
