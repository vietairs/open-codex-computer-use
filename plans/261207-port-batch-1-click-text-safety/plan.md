---
title: "Port upstream batch 1: click chain safety and text write path"
description: "Re-implement upstream #181, #182, #173 (click safety) and #164 + #130 (text write path) on fork main 8b38b9f, test first."
status: pending
priority: P1
effort: 10h
branch: feat/port-batch-1-click-text-safety
tags: [port, upstream, safety, click, type_text, password, macos]
created: 2026-12-07
---

# Port upstream batch 1: click chain safety and text write path

## Outcome

After this plan, the fork stops four harmful behaviors:

1. One `click` no longer presses a control two or three times when the app answers an AX action late (#181).
2. A click or secondary action on a control that reports `AXEnabled = false` is refused before any input is sent (#182).
3. A drag that fails after mouse-down still sends the mouse-up (#173).
4. `type_text` no longer wipes a password field. Secure values are dropped from snapshots after classification (#164). `type_text` writes into the live focus and replaces the selection at the caret (#130).

Locked outcome and constraints: `reports/auto-decisions-261207-port-batch-1.md` section 2. Port guidance: `reports/xia-port-spec.md` (the spec) and `reports/predict-261207-port-batch-1.md` (predict). Red-team findings: `reports/plan-red-team-261207.md`.

## Phases

| # | Phase | Upstream | Status | Effort | File |
|---|---|---|---|---|---|
| 1 | Click chain safety | #181, #182, #173 | pending | 4h | [phase-01-click-chain-safety.md](phase-01-click-chain-safety.md) |
| 2 | Text write path | #164 + #130 | pending | 6h | [phase-02-text-write-path.md](phase-02-text-write-path.md) |

## Dependencies

- Phase 2 starts only after phase 1 is complete and `swift test` is green. Both phases edit `ComputerUseService.swift`, `docs/ARCHITECTURE.md` and `Tests/.../ActionSafetyWiringTests.swift`, so they never run in parallel.
- Neither phase needs fork PR #47. Counsel confirmed that #47 touches none of these files.
- The hand-run smoke legs need a signed build with Accessibility permission. The unattended run cannot do them. They are an owner gate before merge. HIGH risk, so the run never auto-merges.

## Port rules (apply to every hunk)

- Re-implement against fork code. Never cherry-pick.
- Never add `requireUsableComputerUseSession`, `LockedUse*`, `AXSnapshotReadCache`, `ElementIdentity`, `TargetedQuery` or `AgentDisplay`. Never add a stub that stands in for any of them.
- Drop every upstream docs, README, plugin, npm, `go.mod` and version hunk. Write the fork's own English history entry and ARCHITECTURE.md edits.
- Do not change tool descriptions or server instructions. The budget test `LocalChannelGuidanceTests.swift:68` stays green.
- English only in code, comments, messages and test data. Replace upstream CJK test strings with escaped emoji and combining marks.
- Upstream-only names and their fork equivalents are listed in the red-team report, section "Porter traps".

## Data flow (what changes)

- **Click by element_index** (`click`, every `click_method`, and `perform_actions` click steps). The flow is: `lookupActionableElement`, then a live `AXEnabled` read, then a refusal or the chain. The chain runs `selectContainingListItem` and then `performAction(named:)` through `performClickActionSequence`. In the chain, an AX answer that proves nothing ran (`actionUnsupported`, `illegalArgument`, `notImplemented`, `invalidUIElement`) returns false and the next method is tried. An answer that may come after the app acted throws "may have run". The throw goes through the x/y and batch callers unchanged.
- **perform_secondary_action** follows the same steps: `lookupActionableElement`, the live `AXEnabled` read, a refusal or `AXUIElementPerformAction`.
- **Drag.** The mouse-up event is built before mouse-down. A flagged `defer` posts it at the last delivered point only when the body exits before the real final up was posted.
- **Snapshot.** The prefetch batch still reads `AXValue`. The prefetch-aware accessor `attributeValue(of:attribute:prefetch:)` returns nil for `AXValue` and `AXSelectedText` when role or subrole says secure. This covers rendered values, the value-type trait, row and summary text walks, and `copySelectedText`. Nothing secret leaves the accessor.
- **type_text.** Focus is read live through `liveFocusedElement(pinned:)`. `typeTextFocus` adds `isSecure` and `isSelectedTextSettable`. `typeTextRoute` sends a secure focus to pid-posted keys. Otherwise the route goes to `writeTypedTextThroughAccessibility`, which returns false only before any write and throws after any attempted write that fails or cannot be verified. A false return falls back to keys. A throw never resends the text.

## Decisions (planner defaults, logged)

Each row is the default the executor follows. Two rows were put to the owner and are now binding owner answers (`reports/auto-decisions-261207-port-batch-1.md` entry 5): Q1 (an uncertain click throws, with the `skyMenuPressNote` wording "may have run" and a call to get_app_state) and Q2 (follow upstream #130: no AXValue append, fall back to pid-posted keys). The Lark/Feishu smoke legs M-U3 and M-U6 are a merge gate for those answers.

| Fork | Decision | Why |
|---|---|---|
| #181 error lists | Upstream parity: `.failure`, `.cannotComplete`, `.attributeUnsupported` (except AXOpen), `.noValue` and unknown codes stop the chain | A second press of Send or Delete is the worst outcome in scope. Narrowing the list would be fork-native and unmeasured. The Electron fallback risk is recorded and covered by smoke legs. |
| Uncertain click contract | Throw, not success with a note (owner answer Q1, binding) | A throw halts `perform_actions` before the next step (BatchActionRunner.swift:160-176). The message reuses `skyMenuPressNote` wording ("may have run"). |
| #182 placement | `lookupActionableElement` (lookup plus live `AXEnabled` read), called only by the click element branch and `performSecondaryAction` | Matches "shared element lookup" without refusing scroll, set_value, fixture or batch geometry, which also call `lookupElement`. |
| #182 exemptions | Upstream parity: only `AXMenuItem` and `AXMenuBarItem`. Unknown (`nil`) is allowed | No evidence for further exemptions. Risks U3 and P5 are recorded, with smoke leg M-U4. |
| #182 scope | x/y clicks and candidates inside the chain are not checked. The sky_key menu walk is untouched | Same as upstream. The sky_key menu walk is already stricter (SkyKeyboardSimulation.swift:105-108). |
| #173 shape | Flagged `defer` with a release event built before the press. Happy path is byte-identical | Matches the locked "defer" wording. `dragGlobally` depends on "no timestamp override" (InputSimulation.swift:213-215). |
| #173 scope | Drag paths only, not `clickGlobally`, `clickTargeted` or `clickBackgrounded` | Locked scope says "on drag failure". |
| #164 option | (a): keep `AXValue` in the batch and drop it at the accessor | Owner decision 4. Zero extra reads on the batched path. |
| #164 classification | `role == "AXSecureTextField" OR subrole == kAXSecureTextFieldSubrole`. Fails open when both are nil (upstream parity) | Low stakes. Listed as a known limit. |
| #164 service reads | No guard in `ComputerUseService.stringValue`. The write path is closed by the route and the sequencer's secure check | Those reads (`editableBaseValue`, `accessibilityLabels`, `editableDescendantTextValues`) never reach output. `clickDebugDescription` (ComputerUseService.swift:2642-2647) prints role only. |
| #130 focus | Live focus for single calls too. `typingTargetElement` is removed | This is #130's core. It reuses the batch path that already runs in production (`liveFocusedElement`, ComputerUseService.swift:1639-1652). |
| #130 testability | Closure-injected write sequencer in a new file. Thin AX bindings stay in ComputerUseService | This puts the high-risk rules under CI tests. |
| #130 read-back after an AXSelectedText write (predict C5) | Not added (upstream parity) | It could throw falsely on editors that update `AXValue` asynchronously (Electron). Risk R2 is recorded. |
| AXValue append fallback | Dropped when the selection range is unavailable (owner answer Q2, binding) | The append is the data-corruption bug. Lark/Feishu smoke legs M-U3 and M-U6 are a merge gate. |
| Smoke fixtures | Hand-run kit under `plans/261207-port-batch-1-click-text-safety/smoke/`, driven by `open-computer-use call --calls-file` | No CI gate is possible (Accessibility permission). The CLI already runs tool sequences, so no Node driver is needed. Nothing ships in `scripts/`. |

## Acceptance criteria (whole plan)

Run every command from the worktree root `/Users/hvnguyen/Projects/open-codex-computer-use/.claude/worktrees/port-batch-1-click-text-safety`. `Package.swift` is at that root.

1. `swift build` succeeds with no new warnings in the touched files.
2. `swift test` passes in full. This includes `BackgroundOperationInvariantTests`, `TreeRenderReadCostTests` (golden text, the 468 pin, the row flattening test), `AXAttributePrefetchTests`, `SkyKeyboardSimulationTests`, `TypeTextDeliveryTests` and `LocalChannelGuidanceTests`.
3. Each new test is labelled in its phase file as "true red" (an assertion fails on 8b38b9f), "compile red" or "regression pin". The executor records the red run in `reports/`.
4. `rg -n "requireUsableComputerUseSession|LockedUse|AgentDisplay|TargetedQuery|AXSnapshotReadCache|ElementIdentity" packages apps scripts` prints nothing. Use `rg`, not `git grep` or `git diff`: the executor does not commit, so new files stay untracked, and `git grep` would not see them.
5. No CJK text is added. Two checks: `git diff 8b38b9f -- packages docs | rg "^\+.*[\p{Han}\p{Hiragana}\p{Katakana}\p{Hangul}]"` (edits to tracked files), and `rg -n "[\p{Han}\p{Hiragana}\p{Katakana}\p{Hangul}]" <every new file in the phase Boundaries>` (untracked new files). Both must print nothing. The CJK strings already in ComputerUseService.swift (lines 604, 609, 713, 2384) are fork code and stay as they are.
6. `git diff --stat 8b38b9f` shows no change to README*, `plugins/`, `package.json`, `go.mod`, version files or `ToolDefinitions.swift`.
7. One English history entry per phase under `docs/histories/2026-12/`. ARCHITECTURE.md lines 82, 85, 90 and 92 describe the new behavior. `bash scripts/check-docs.sh` passes; it is green at 8b38b9f.
8. Before merge (owner gate, signed build): smoke legs M-B1 to M-B3 and M-U1 to M-U7 pass, with results pasted into the PR. See each phase's "Smoke legs". M-U3 (phase 1, Lark/Feishu clicks) and M-U6 (phase 2, Lark/Feishu `type_text`) are named merge gates for owner answers Q1 and Q2. M-U1 (phase 2, `click` then `type_text` on an AppKit field holding `hello`) is a named merge gate too (owner answer, `reports/auto-decisions-261207-port-batch-1.md` entry 7). If M-U1 shows select-all (the field holds only `X`), the planned follow-up moves the caret to the end of the value after the click sets focus, only when the field was not focused before the click (see `follow-ups.md`).
9. Differential checks (verification behaviour 2) run in CI. `typedTextReplacement` is compared with a brute-force UTF-16 reference on every range of short random strings and on one timed large input. The click grading functions are checked against a reference table over every `AXError` case.

## Test matrix

| Level | Phase 1 | Phase 2 |
|---|---|---|
| Unit (pure) | `ClickOutcomeGradingTests`, `DisabledControlRefusalTests`, `MouseReleaseOnFailureTests` | `SecureTextFieldTests`, `TypedTextReplacementTests`, `TypedTextWriteSequenceTests`, `TypeTextDeliveryTests` additions |
| Differential (reference) | every `AXError` case against a reference bucket table (`ClickOutcomeGradingTests`) | random and exhaustive-range splice against a brute-force UTF-16 reference, plus one timed 100k-unit input (`TypedTextReplacementTests`) |
| Integration (fake AX backend) | none needed | `SecureSnapshotRedactionTests` (`FakeAccessibilityTree` through the real `TreeRenderer` and `copySelectedText`) |
| Wiring (source scan) | `ActionSafetyWiringTests` (click chain and disabled check) | `ActionSafetyWiringTests` (type_text focus, sequencer, old function gone) |
| Regression (existing) | `BackgroundOperationInvariantTests`, `SkyKeyboardSimulationTests:283-300`, full `swift test` | `TreeRenderReadCostTests`, `AXAttributePrefetchTests:89-100`, `BatchActionRunnerTests` (two focus tests replaced), full `swift test` |
| End to end (hand-run) | M-B1, M-B2, M-B3, M-U3, M-U4, M-U7 | M-U1, M-U2, M-U5, M-U6 |

## Risks (top items; full list in predict and red-team)

| Risk | Likelihood x Impact | Mitigation |
|---|---|---|
| Electron/Lark clicks that used to reach a later rung (next web-row parent, hit-test candidate, mouse fallback) now stop with "may have run" (predict E1-E3) | Medium x High | Smoke legs M-U3 and M-U4 before merge. The behavior change is stated in the PR body. Rollback is one revert of the phase 1 commit. |
| After `click` focuses a non-empty field, `type_text` replaces a selection that AppKit auto-selected (predict U4) | Unknown x High | Smoke leg M-U1 is a merge gate (owner answer, entry 7). State the result in the history entry and the PR body. If it shows select-all, the follow-up in `follow-ups.md` moves the caret to the end after click focus, only for a field that was not focused before. |
| Lark rich-text input loses the AXValue append and falls to pid keys (spec R1) | Medium x High | Smoke leg M-U6 is a merge gate. Owner answer Q2 is binding: follow upstream #130, no append. |
| Wiring is not proven: the helpers pass their tests while the production path is unchanged | Medium x High | `ActionSafetyWiringTests` source scans (true red). |
| A porter adds a Locked Use stub to get a compile | Low x High | Forbidden-symbol grep (criterion 4). |

## Rollback

- Each phase lands as its own commit. `git revert <phase commit>` restores the earlier behavior. No data, schema, config or tool contract changes, so there is no migration.
- Phase 2 can be reverted alone. Phase 1 can be reverted alone after reverting phase 2 only if the `ActionSafetyWiringTests.swift` conflict is resolved by hand. The file is shared, so revert phase 2 first.

## Backwards compatibility

- Tool names, schemas, descriptions and server instructions do not change.
- Changes callers can see: new error texts ("may have run", "is disabled", type_text "focus changed", "text or selection changed", caret restore). `type_text` inserts at the caret and replaces a selection, where it used to append at the end. A secure field gets keys, not an AX write. All of these go into the history entries and the PR body.
