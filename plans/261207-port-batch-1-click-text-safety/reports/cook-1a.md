# Cook report: click chain safety

Outcome: the phase is implemented. Build and all acceptance commands pass; the full suite passes (exit 0). The hand-run smoke legs (M-B1 to M-U7) are the owner's merge gate and have not been run.

This report replaces the first, blocked attempt. Since then the owner allowed `swift build` / `swift test` outside the Bash sandbox.

## Changes per file

- `packages/OpenComputerUseKit/Sources/OpenComputerUseKit/ClickOutcomeGrading.swift` (new, 95 lines). Pure helpers with no AX calls:
  - `clickActionRan`, `clickAttributeWasSet` and `clickMayHaveActedMessage`, with the fork wording.
  - `performClickActionSequence`, which throws "N of M was refused after K went out" on a partial multi-click.
  - `disabledControlRefusal`. Menu items and menu-bar items are exempt; a nil role is not.
- `packages/OpenComputerUseKit/Sources/OpenComputerUseKit/ComputerUseService.swift` (+25 −27).
  - `performAction` now delegates to `performClickActionSequence`. The `availableActions` guard and the default 0.05 s pause stay.
  - `selectContainingListItem` grades the write with `clickAttributeWasSet`, then sleeps 0.15 s.
  - New `private func lookupActionableElement`, placed after `lookupElement`. It reads `AXEnabled` live and treats a failed read as unknown. Records without an element are returned unchanged.
  - Two call sites changed: the click element branch (`lookupElement` became `lookupActionableElement`, before `windowElementClickRefusal`, `clickPoint` and `moveVisualCursor`) and `performSecondaryAction`.
  - Unchanged: `lookupElement`, the fixture click, `scroll`, `setValue`, `liveGeometrySnapshot` and `performAXClickSequence`.
- `packages/OpenComputerUseKit/Sources/OpenComputerUseKit/InputSimulation.swift` (+81 −23).
  - New helpers: `withMouseReleaseOnFailure` (finished flag plus `defer`), `postDragSteps`, `preparedMouseRelease` (click state 1, plus `applyDragMotionFields` with an optional gesture number) and `postPreparedRelease` (fresh timestamp, posted to the pid or to the HID tap, then a 0.03 s sleep).
  - `dragTargeted` and `dragGlobally` prepare the release before `mouseMoved` and the down event. They run the steps and the final up inside the wrapper, and `delivered` updates `release.location`.
  - In `dragGlobally`, the 0.05 s threshold sleep runs once, before the steps. The delta bookkeeping is inside the `post` closure.
  - `postMouseEvent` and `postMouseEventToPid` each gained a one-line comment.
  - Unchanged: `clickGlobally`, `clickTargeted` and `clickBackgrounded`.
- `docs/ARCHITECTURE.md` (+3 −3): the bullets at lines 82 (`perform_secondary_action`), 85 (click chain) and 92 (drag).
- `docs/histories/2026-12/20261207-2033-click-chain-safety.md` (new, created with `scripts/new-history.sh click-chain-safety`).
- Plan directory files:
  - `reports/phase-01-red-run.md`
  - `implementation-notes.md` (entries appended)
  - The smoke kit in `smoke/`: `SlowClickFixture.swift`, `DisabledControlFixture.swift`, the `*.calls.json` legs and `README.md`. Both fixtures pass `swiftc -typecheck`. M-B3 is one calls file, `m-b3-disabled-live-read.calls.json`.

## Tests added

- `ActionSafetyWiringTests` (6 tests; file kept from the first attempt unchanged). Scans a to f. Five are true red on 8b38b9f; the sky_key scan is a regression pin.
- `ClickOutcomeGradingTests` (7 tests). Covers:
  - partial delivery and fallback;
  - the pause count;
  - the upstream bucket tables plus `.apiDisabled` as stop;
  - a differential check over all 16 SDK `AXError` cases (from `AXError.h`) for AXPress, AXOpen, the attribute write and `performClickActionSequence` with `repeatCount: 1`;
  - exact fork strings for `.cannotComplete`, `.failure` and the partial message;
  - the "may have run"/"went out" plus `get_app_state` rule on every stop message;
  - unknown codes keeping the raw text.
- `DisabledControlRefusalTests` (4 tests). Disabled button gives the message; enabled gives nil; a nil-enabled window gives nil; menu item and menu-bar item are exempt; a nil role with `enabled: false` is refused.
- `MouseReleaseOnFailureTests` (5 tests). A throwing body releases once and rethrows the identical error; success releases 0 times; a throwing press gives 0 releases and the body never runs; a failure at step 3 of 5 gives delivered points 1 and 2 and the release at point 2; with no failure, all 5 are delivered in order.

## Commands and exit codes

All runs are from `/Users/hvnguyen/Projects/open-codex-computer-use/.claude/worktrees/port-batch-1-click-text-safety`. The Bash sandbox was off for SwiftPM only.

| Command | Exit | Result |
|---|---|---|
| `swift test --filter ActionSafetyWiringTests` (red, unfixed code) | 1 | 6 tests, 7 failures; the sky_key pin passes |
| `swift test --filter "ClickOutcomeGradingTests\|DisabledControlRefusalTests\|MouseReleaseOnFailureTests\|ActionSafetyWiringTests"` (red, unfixed code) | 1 | build failed: `cannot find 'disabledControlRefusal' in scope` |
| `swift build` | 0 | Build complete |
| `swift test --filter "ClickOutcomeGradingTests\|DisabledControlRefusalTests\|MouseReleaseOnFailureTests\|ActionSafetyWiringTests"` | 0 | 22 tests, 0 failures, no warnings in new files |
| `swift test --filter "BackgroundOperationInvariantTests\|SkyKeyboardSimulationTests\|LocalChannelGuidanceTests\|BatchActionRunnerTests"` | 0 | 106 tests, 0 failures |
| `swift test` (after the last edit) | 0 | 1038 tests, 5 skipped, 0 failures |
| `bash scripts/check-docs.sh` | 0 | passed |
| forbidden-symbol `rg` over packages, apps and scripts | 1 | no match (the required empty output) |
| `git diff 8b38b9f -- packages docs \| rg` for CJK added lines | 1 | no match |
| CJK `rg` on the new files (plus `smoke/`) | 1 | no match |

Red-run detail: `reports/phase-01-red-run.md`.

## Deviations and edge cases

All are logged in `implementation-notes.md`.

- The compile-red run printed errors for `DisabledControlRefusalTests.swift` only, because the frontend stops at the first failing file. The other two pure files are compile red by construction. No file was moved or deleted to show them separately.
- `ClickOutcomeGradingTests` has three tests beyond the phase list. They pin the Signature message rules and the pause count.
- I checked every caller between `performAction` and the tool result: no `try?` and no swallowing `catch`, so a stop reaches the tool result and halts a batch.
- The right-button `AXShowMenu` path also goes through the new stop rule, because it shares `performAction`.
- The phase file says line 1021 for the click lookup; it is line 1020 at 8b38b9f. I edited by content.
- The smoke fixture takes the slow-handler seconds as an optional second argument, for predict R-6. The calls files hold placeholder indices that the README explains.
- M-B3 differs from the phase text ("write `enable` to the command file"). `currentSnapshot` refreshes when no snapshot is cached, so a separate `call` after writing the command file could pass on a fresh snapshot without testing the live read. The disabled fixture therefore has two always-enabled buttons that enable or disable the targets after 1.5 s, and the whole leg runs in one calls file with `--sleep 3`. The command file still works for manual use.
- M-B1 and M-B2 use the default `auto` click method, the path users hit, not a forced `accessibility`.
- `performAction(named:` has exactly the five click callers that the phase names, so no non-click path gets the stop rule.
- I did not edit the phase file's status or todo marks, because it is not in the phase's Boundaries.

## Next

The owner runs smoke legs M-B1 (on 8b38b9f), M-B2, M-B3, M-U3 (merge gate), M-U4 and M-U7 from `smoke/README.md`, and records the results in `reports/phase-01-smoke-results.md`. Phase 2 can start; it reuses the helpers at the top of `ActionSafetyWiringTests.swift`.

Required deletions (superseded smoke files; nothing else):

- `plans/261207-port-batch-1-click-text-safety/smoke/m-b3-disabled-refused.calls.json`
- `plans/261207-port-batch-1-click-text-safety/smoke/m-b3-after-enable.calls.json`
- `plans/261207-port-batch-1-click-text-safety/smoke/m-b3-after-disable.calls.json`

```text
Status: DONE_WITH_CONCERNS
Summary: The click stop rule, the live disabled refusal and the drag release on failure are in place with tests. swift build, the phase acceptance commands and the full swift test (1038 tests, exit 0) pass.
Concerns/Blockers: The hand-run smoke legs have not run. M-U3 (Electron button and conversation-row clicks) is the merge gate for the throw-on-uncertain decision, and M-U4 checks that AppKit does not report dimmed labels or rows as disabled.
```
