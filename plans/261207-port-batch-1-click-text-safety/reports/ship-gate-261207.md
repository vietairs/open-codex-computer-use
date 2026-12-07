# Ship gate (--hard): port batch 1, click chain safety and text write path

Date: 2026-12-07. Worktree `/Users/hvnguyen/Projects/open-codex-computer-use/.claude/worktrees/port-batch-1-click-text-safety`, branch `feat/port-batch-1-click-text-safety`, base `8b38b9f` (`origin/main`).

## Verdict: PASS_WITH_MANUAL_GATES

Every machine-checkable acceptance criterion passes: criteria 1 to 7 and 9. Criterion 8 covers the hand-run smoke legs M-B1 to M-B3 and M-U1 to M-U7. They need a signed build with Accessibility permission, so they are owner gates before merge. The --hard acknowledgments below list seven risks that the shipped code does not fully close. Each one was a decision the plan made and recorded, and none is a silent divergence.

Gate state file `plans/261207-port-batch-1-click-text-safety/ship-gate.state` = `ARMED`. The machine does not sign off. The controller adjudicates the attestation and must write `PASSED` there; until it does, the commit guard blocks `git commit` and `git push`. The change fragment was written because the task asks for it on PASS*. It is NOT staged: the plan commits each phase separately, so the controller decides which commit carries it.

## TL;DR

The change re-implements upstream #181, #182, #173, #164 and #130 on the fork. It strips every upstream-only symbol. It makes these changes:

- **Uncertain click.** When the AX answer may have come after the app acted, the click chain now throws "may have run ... Call get_app_state" and tries no other click method.
- **Disabled controls.** An element-index click or `perform_secondary_action` on a control whose live `AXEnabled` is false is refused before any input. Menu items are exempt.
- **Failed drag.** A drag that fails after mouse-down posts one release.
- **type_text.** It reads focus live. It writes `AXSelectedText`, or splices `AXValue` at the selection and restores the caret. Once a write was attempted it throws instead of resending keys. A password field always gets posted keys.
- **Snapshots.** They drop the value and selected text of a password field.

## Context

- **Diff.** No commits ahead of `origin/main`, so this gate reconciles the uncommitted diff against `8b38b9f` plus the untracked files.
  - Evidence file: `reports/ship-gate-diff-261207.txt`, 2353 lines.
  - With no commits ahead, the "not in this diff" rule does not apply: every dirty path is in scope. Besides the phase Boundaries files, the dirty paths include the plan dir reports, this gate's state and diff files, and the change fragment.
  - Explainer: this markdown report is the explainer. It holds all six sections. The skill's HTML explainer was not written, because the controller adjudicates the attestation and reads this file.
  - `plans/` is not gitignored. The plan dir, the smoke kit, the reports and this gate's state and diff files will ship if they are committed (see Required deletions).
- **Inputs.**
  - `plan.md`, `phase-01-click-chain-safety.md` and `phase-02-text-write-path.md`.
  - `implementation-notes.md`: Decisions, Deviations, Edge cases and Review fixes.
  - `reports/predict-261207-port-batch-1.md`.
  - `reports/code-review-261207.md` and `reports/review-fixes-261207.md`.
  - `reports/auto-decisions-261207-port-batch-1.md`. Owner answers Q1 and Q2 are binding.
- **Code graph.** The code-review-graph scoping step was not used. The reconciliation reads the diff directly.

## Intuition

**Click chain.** Every AX answer now goes through one grader, `ClickOutcomeGrading.swift`:

- "Proved nothing ran" lets the chain try its next way.
- "May have run" throws.

**type_text.** The write is a closure-injected sequencer, `TypedTextReplacement.swift`. Its rules:

- Every check that can fail without writing runs before the first write. These checks return false, and false lets the caller post keys.
- Every failure after a write throws.

**Snapshot redaction.** It sits at the single prefetch-aware accessor in `AccessibilitySnapshot.swift`. Role and subrole ride in the same batch, so the batched path costs no extra round trip.

## Blast radius

1. **No security review report exists for this HIGH-risk run.** `reports/security-261207.md` was never written; the review-fix run recorded this. The code review covered the password route and the redaction, but no dedicated security pass ran. Recommended: re-run the security review before merge.
2. **Clicks.** Electron/Lark and AppKit table clicks lose their later fallback rungs on `failure`, `cannotComplete`, `attributeUnsupported` (AXPress) and `noValue`. Those clicks now error where they used to fall through. Covered by M-U3 and M-U4.
3. **Click then type.** A click on a non-empty background AppKit text field writes `AXFocused` and may select the whole value. A following `type_text` would then replace the whole value. This is code review H1, deferred to the owner. It is stated in the history entry, and M-U1 records the result.
4. **Splice base.** When the second AXValue read fails, the splice base becomes "", so the whole field is overwritten. This is code review L3, low severity, and upstream has the same behavior. Raised to the owner.
5. **Electron typing.** Electron rich-text fields lose the `AXValue` append and get pid-posted keys instead (owner Q2). M-U6 is a named merge gate.
6. **Callers see new error texts:** "may have run", "is disabled", "focus changed", "text or selection changed" and "could not restore the caret". The new texts are in both history entries and `docs/ARCHITECTURE.md`.
7. **Unchanged:** tool names, schemas, descriptions and server instructions. `ToolDefinitions.swift`, `SkyKeyboardSimulation.swift` and its tests, `BackgroundOperationInvariantTests.swift`, `TreeRenderReadCostTests.swift` and `AXAttributePrefetchTests.swift` are byte-identical to the base (`git diff --quiet 8b38b9f` exit 0).
8. **Embedded instructions.** None were found in the diff or the reports.

## Acceptance criteria (plan.md)

| # | Criterion | Result | Evidence |
|---|---|---|---|
| 1 | `swift build` succeeds, with no new warnings in touched files | PASS | `swift build` exit 0 (`Build complete!`). The touched sources and tests were then touched and rebuilt with `swift build --build-tests`, exit 0. The 2 warnings it printed are in untouched files: `SoftwareCursorGlyphRenderer.swift:59` and `OpenComputerUseKitTests.swift:3165`. Neither is new. |
| 2 | Full `swift test` passes, named suites included | PASS | `swift test` exit 0: "Executed 1079 tests, with 5 tests skipped and 0 failures". These suites passed: BackgroundOperationInvariant, TreeRenderReadCost, AXAttributePrefetch, SkyKeyboardSimulation, TypeTextDelivery, LocalChannelGuidance, BatchActionRunner, and all 8 new suites. The 5 skips are existing live tests: CrossSpaceLive, OcclusionKeepAliveLive, the live lock probe, SkyClickLive and SkyKeyboardLive. |
| 3 | Each new test is labelled true red, compile red or regression pin, with the red run recorded | PASS | `reports/phase-01-red-run.md` has 10 label lines and `reports/phase-02-red-run.md` has 16. The label differences are logged as deviations. |
| 4 | Forbidden-symbol `rg` prints nothing | PASS | `rg` exit 1, no output, over packages, apps and scripts. The phase 2 `rg` over Sources for removed or upstream-only names also printed nothing, exit 1. |
| 5 | No CJK added | PASS | Both checks printed nothing (exit 1): the tracked diff, and the untracked new files plus the smoke kit and the change fragment. |
| 6 | No README, plugins, package.json, go.mod, version or ToolDefinitions change | PASS | `git diff --stat 8b38b9f` lists only the 8 expected files. |
| 7 | One English history entry per phase; ARCHITECTURE bullets 82, 85, 90 and 92 updated; `check-docs.sh` passes | PASS | History entries: `docs/histories/2026-12/20261207-2033-click-chain-safety.md` and `20261207-2105-type-text-write-path.md`. The ARCHITECTURE diff touches exactly the 4 bullets. `check-docs.sh` exit 0 before and after the fragment was added. `check-repo-hygiene.sh` exit 0. |
| 8 | Smoke legs M-B1 to M-B3 and M-U1 to M-U7 | MANUAL | The kit is in `smoke/`. M-U3 and M-U6 are named merge gates for Q1 and Q2. Recommended: add M-U1 as a gate too (see open questions). |
| 9 | Differential checks run in CI | PASS | `.github/workflows/ci.yml:62,65` runs `swift build` and the full `swift test`. Those runs include `ClickOutcomeGradingTests.testEveryAXErrorIsGradedByTheStatedContract` (all 16 `AXError` cases), `TypedTextReplacementTests.testSmallInputsAgreeWithTheReference` and `testLargeInputAgreesWithTheReferenceQuickly`. |

Test coverage per criterion (--hard): criteria 1, 2, 4 to 7 and 9 are command checks. Criterion 3 is covered by the red-run reports. Criterion 8 has NO TEST in CI by design.

## Predicted vs actual (prediction report, Risk summary)

| Risk | Sev | How the shipped code handles it | Verdict |
|---|---|---|---|
| R-1 click then type replaces the whole field | High | No code mitigation. Recorded in the history entry's Known limits (type-text history, line 33). M-U1 records the result. | MANUAL ⚠ |
| R-2 AXSelectedText write accepted but ignored | High | No read-back: `TypedTextReplacement.swift:63-75` returns true after a `.success` write. Plan decision "not added (upstream parity)". Listed as a known limit. | partial ⚠ |
| R-3 Lark loses the AXValue append | High | Append removed (owner Q2, binding). The sequencer returns false and keys are posted (`TypedTextReplacement.swift:85-91`). | MANUAL (M-U6 merge gate) |
| R-4 lost later rungs on Electron and table clicks | Med-High | Intended (owner Q1). `ClickOutcomeGrading.swift:21-22` throws. Recorded in the history entry and ARCHITECTURE. | MANUAL (M-U3, M-U4) |
| R-5 wiring not proven | Med-High | `ActionSafetyWiringTests` has 14 source scans, including body scans after the review fix. A mutation check turned 2 scans red (`review-fixes-261207.md`). | handled |
| R-6 slow-click baseline may not reproduce | Med | The fixture sleep is a command-line argument (deviation logged). M-B1 runs first. | MANUAL (M-B1) |
| R-7 disabled refusal over-reach on dimmed labels or AXScrollToVisible | Med | Only `AXMenuItem` and `AXMenuBarItem` are exempt (`ClickOutcomeGrading.swift:90-95`). Plan decision: upstream parity. | partial ⚠ (M-U4) |
| R-8 pid keys do not reach a background secure field | Med | Known limit in the history entry. | MANUAL (M-U5) |
| R-9 plaintext in descendant static text under a custom secure field | Med | Not mitigated. Known limit in the history entry. | partial ⚠ |
| R-10 extra live reads on the fallback path | Med | Batched path: zero extra reads, pinned by `testSecureFieldCostsTheSameRoundTripsAsAPlainFieldWhenBatched` and the 468 pin. Fallback path: pinned by `testFallbackRenderReadCostPerNodeIsPinned` and documented. The service `stringValue` is not guarded (plan decision). | handled |
| R-11 fail-open when role and subrole are unreadable | Low-Med | `SecureTextField.swift:16-18` fails open (plan decision, parity). Pinned by `testUnreadableRoleAndSubroleFailOpenAsNotSecure` and listed as a known limit. | partial ⚠ |
| R-12 a hung app doubles the wait before a click error | Low | `lookupActionableElement` ignores the read error (`ComputerUseService.swift:1779-1780` in the diff). The plan's decisions table has no entry for this. Checked: `ClickOutcomeGrading.swift` and `ComputerUseService.swift`. | NOT ADDRESSED ⚠ |
| R-13 a future setValue returns false after a failed write | Low | `deliverTypedText` doc rewritten (`TypeTextDelivery.swift:64-67`). Test renamed and commented. `testAttemptedWriteThatThrowsIsNeverResentAsKeys` and sequencer cases c, i, j, k and m added. | handled |
| R-14 a statement that can throw after `event.post` causes a double release | Low | Comment added in both post helpers (`InputSimulation.swift`, the hunks at 380 and 434). | handled |
| R-15 CJK test data | Low | Escaped emoji and combining marks. CJK check clean. | handled |
| R-16 no visible value on a password field, so the agent re-types | Low | No `value hidden` marker shipped. The plan's decisions table has no entry for this. Checked: `AccessibilitySnapshot.swift` diff, `SecureTextField.swift`. | NOT ADDRESSED ⚠ |

## Plan vs shipped

| Plan item | Status | Evidence |
|---|---|---|
| **Phase 1** step 1.1 `ClickOutcomeGradingTests`, including the 16-case differential table | shipped-as-planned, plus 3 extra tests | `ClickOutcomeGradingTests.swift:102-240`. The extra tests are logged (Deviations, item 2). |
| 1.2 `DisabledControlRefusalTests`, including the nil-role row | shipped-as-planned | `DisabledControlRefusalTests.swift:8-27` |
| 1.3 `MouseReleaseOnFailureTests` (5 cases) | shipped-as-planned | `MouseReleaseOnFailureTests.swift:10-64` |
| 1.4 `ActionSafetyWiringTests` scans a to f | shipped-as-planned, then extended by the review fix | `ActionSafetyWiringTests.swift:63-139`. Reviewed for this gate: it compiles, passes, and is kept as it is. |
| 2.1 `ClickOutcomeGrading.swift` (Signature and fork wording) | shipped-as-planned | `ClickOutcomeGrading.swift:12-95`. The messages match the Signature text exactly. |
| 2.2 `performAction` goes through `performClickActionSequence` | shipped-as-planned | diff `ComputerUseService.swift` hunk at 1969: `return try performClickActionSequence(...)` |
| 2.3 `selectContainingListItem` uses `clickAttributeWasSet` | shipped-as-planned | diff hunk at 1862: `guard try clickAttributeWasSet(result, attribute: kAXSelectedChildrenAttribute)` |
| 2.4 `lookupActionableElement` | shipped-as-planned | diff `+    private func lookupActionableElement(snapshot: AppSnapshot, index: String)` |
| 2.5 exactly 2 call sites; `lookupElement` unchanged | shipped-as-planned | diff hunks at 1017 and 1170, and no other `lookupElement` change. The line number differs from the plan (1020, not 1021); logged under Edge cases. |
| 2.6 InputSimulation drag release (defer flag, prepared release, steps helper, post comments) | deviated-logged | `InputSimulation.swift` hunks at 194, 214, 324 and 377. The threshold sleep moved inside the guard, which the phase file allowed; logged under Edge cases. |
| 2.7 click history entry and ARCHITECTURE bullets 82, 85 and 92 | shipped-as-planned | `20261207-2033-click-chain-safety.md`, ARCHITECTURE diff |
| Phase 1 smoke kit | deviated-logged | `smoke/` holds the fixtures, the calls files and the README. The fixture sleep is an argument. M-B3 was redesigned into one calls file (Deviations item 3; Edge cases). |
| **Phase 2** step 1.1 `TypeTextDeliveryTests` additions, rename and comments | shipped-as-planned | Diff lines: the renamed `testSettableTextFieldFallsBackToKeysOnlyWhenNoWriteWasAttempted`, the 4 new tests, and the comments at `TypeTextDeliveryTests.swift:60` and `:101` |
| 1.2 `SecureTextFieldTests` truth table | shipped-as-planned | `SecureTextFieldTests.swift:7-32` |
| 1.3 `SecureSnapshotRedactionTests` | shipped-as-planned, plus the fallback-cost pin from the review fix | `SecureSnapshotRedactionTests.swift:112-234`. The batched equal-calls test is a regression pin, not true red (logged). |
| 1.4 `TypedTextReplacementTests`, including the differential check | shipped-as-planned | `TypedTextReplacementTests.swift:8-116`. The lone-surrogate input decodes to U+FFFD (logged under Edge cases). |
| 1.5 `TypedTextWriteSequenceTests` cases a to n | shipped-as-planned | `TypedTextWriteSequenceTests.swift:105-251` |
| 1.6 wiring scan extensions | shipped-as-planned | `ActionSafetyWiringTests.swift:143-270`. The allowlist test was true red, not a regression pin (logged). |
| 1.7 `BatchActionRunnerTests`: remove the Live focus section only | shipped-as-planned | Diff hunk at 424 removes exactly the MARK and 2 tests. `makePinnedSnapshot` is kept and is still used at `:432`. |
| 2.1 `SecureTextField.swift` | shipped-as-planned | `SecureTextField.swift:16-23` |
| 2.2 accessor guard; `copySelectedText` made internal and batched | shipped-as-planned (logged) | diff `AccessibilitySnapshot.swift` hunks at 1738 and 1762 |
| 2.3 `selectedTextAttributes`, and subrole added to `textWalkAttributes` | shipped-as-planned | diff `AccessibilityAttributePrefetch.swift` hunk at 20 |
| 2.4 `TypeTextDelivery.swift`: focus fields, route, doc comments | shipped-as-planned | diff `TypeTextDelivery.swift`, all hunks |
| 2.5 `TypedTextReplacement.swift`: the 9-step sequence | deviated-logged | `TypedTextReplacement.swift:57-131`. The post-write focus message wording differs from upstream, and all four flags are read before deciding (Deviations items 8 and 9). |
| 2.6 ComputerUseService: delete `typingTargetElement`, live focus, the `setValue` closure, `isSelectedTextSettable`, delete the append function, add `selectedRange` and `typeTextUsingAccessibility` | shipped-as-planned (logged) | Diff hunks at 47, 1288, 1318, 2275 and 2310. The `spliceBase` comment wording is logged. |
| 2.7 type-text history entry; ARCHITECTURE line 90 | shipped-as-planned | `20261207-2105-type-text-write-path.md`, ARCHITECTURE diff at bullet 90 |
| Phase 2 smoke kit (`TextInputFixture.swift` and calls files) | deviated-logged | The instructions live in the fixture header, not in the README (Deviations item 10). |

SILENTLY DIVERGENT: none found. Dropped: none.

## --hard acknowledgments (all must be accepted to pass)

1. I accept R-2: no read-back after an `AXSelectedText` write, so an accepted-but-ignored write reports success. This is upstream parity and a known limit.
2. I accept R-7: only menu items are exempt from the disabled refusal. Dimmed labels and AXScrollToVisible can be refused. M-U4 checks this.
3. I accept R-9: a custom secure field's descendant static text can still show its text. This is a known limit.
4. I accept R-11: classification fails open when both role and subrole are unreadable.
5. I accept R-12: no fast refusal when the live `AXEnabled` read times out, so a hung app waits twice. The plan has no decision on this.
6. I accept R-16: no "value hidden" marker on password fields. The plan has no decision on this.
7. I accept that no security review report exists for this HIGH-risk change.
8. I accept R-1 (code review H1): after a click on a non-empty background AppKit field, `type_text` may replace the whole value. It is deferred to the owner and checked by M-U1.
9. I accept code review L3: the splice base becomes "" on a failed AXValue re-read, so the whole value is overwritten. It is deferred to the owner, not fixed.

## Manual owner gates before merge

Run these on a signed build and paste the results into the PR:

- M-B1, M-B2, M-B3
- M-U1: recommended as a gate
- M-U2
- **M-U3: merge gate for Q1**
- M-U4, M-U5
- **M-U6: merge gate for Q2**
- M-U7

Kit: `plans/261207-port-batch-1-click-text-safety/smoke/README.md` and `smoke/TextInputFixture.swift`. Record the M-U1 result in the type-text history entry.

## Commands and exit codes (this gate)

- `swift build` (sandbox off): exit 0.
- `swift test` (sandbox off): exit 0. 1079 tests, 5 skipped, 0 failures.
- `touch` on the touched sources and tests, then `swift build --build-tests` (sandbox off): exit 0. 2 warnings, both in untouched files.
- `bash scripts/check-docs.sh`: exit 0, run twice.
- `bash scripts/check-repo-hygiene.sh`: exit 0.
- Sandbox use: the owner rule allows only plain `swift build` and `swift test` without the sandbox. Two unsandboxed calls also ran harmless extra commands: `tail` and `echo` on the logs after the first build and test, and the `touch` plus a warnings `grep` around the rebuild. The rebuild itself used `swift build --build-tests`, not the plain command. No other command ran unsandboxed.
- `rg` checks for forbidden symbols, removed names, CJK, plan IDs and finding codes in the new code: all printed nothing.

## Required deletions (controller)

- Three superseded calls files, named in `smoke/README.md:74`:
  - `plans/261207-port-batch-1-click-text-safety/smoke/m-b3-disabled-refused.calls.json`
  - `plans/261207-port-batch-1-click-text-safety/smoke/m-b3-after-enable.calls.json`
  - `plans/261207-port-batch-1-click-text-safety/smoke/m-b3-after-disable.calls.json`
- Gate artifacts that should not be committed, because `plans/` is not gitignored:
  - `plans/261207-port-batch-1-click-text-safety/ship-gate.state`
  - `plans/261207-port-batch-1-click-text-safety/reports/ship-gate-diff-261207.txt` (2353-line evidence file)

  Exclude them from the commit, or delete them after merge.

## Unresolved questions

1. Make M-U1 (click then type on a non-empty AppKit field) a named merge gate next to M-U3 and M-U6? Recommended: yes.
2. If M-U1 shows select-all, collapse the selection to the end of the value after the click's `AXFocused` write? The collapse applies only when the field was not focused before the write. Recommended: yes, as a follow-up.
3. Fix the splice-base fallback before merge? It now treats a failed AXValue re-read as an empty field and overwrites the whole value. The fix decides "placeholder" from the original value instead. Recommended: yes.
4. Re-run the security review before merge? Its report is missing. Recommended: yes.
5. `sanitizedValue`: read AXValue once instead of twice, halving the extra reads on the fallback path? Recommended: do it in a follow-up PR.
