# Plan red-team: port batch 1 (click safety + text write path)

Date: 2026-12-07. Reviewer: planner (opus), with one same-family counsel pass from the advisor tool. The planner could not spawn `kongming` from this agent (no agent-spawn tool here), so the advisor tool gave the counsel. No red check was blocked, so the run did not return NEEDS_COUNSEL.

Two passes: a planner red-team, then an advisor review of the written plan, which found RT20-RT26. Plan under review: `plan.md`, `phase-01-click-chain-safety.md`, `phase-02-text-write-path.md`. Every finding below was checked against the worktree source at 8b38b9f. The "Change" column says what was folded into the plan.

`S/` = `packages/OpenComputerUseKit/Sources/OpenComputerUseKit/`, `T/` = `packages/OpenComputerUseKit/Tests/OpenComputerUseKitTests/`.

## Verdict

The plan holds after the fixes below. Five findings would have blocked execution or produced a check that proves nothing: RT1 (AXSelectedText), RT2 (the live-focus test), RT20 (greps blind to untracked files), RT21 (a check matching its own test) and RT22 (a check contradicting the Signatures). All are fixed. The remaining risk is product behavior on real apps (Electron fallbacks, AppKit select-all, Lark rich text). Only the hand-run smoke legs can settle it, so it stays an owner gate before merge.

## Findings and changes

| ID | Sev | Finding (evidence) | Change |
|---|---|---|---|
| RT1 | High | **AXSelectedText test would be vacuous.** `TreeRenderer` never calls `copySelectedText`; only `SnapshotBuilder` does (`S/AccessibilitySnapshot.swift:692`). A render test asserting no `hunter2-selected` passes on the unfixed code. | Phase 2: `copySelectedText` becomes internal and gets a direct test under `FakeAccessibilityTree.serving`. The test asserts nil for secure nodes, a value for a plain node, and 0 `.single(kAXSelectedTextAttribute)` calls, so the secret is never even requested. |
| RT2 | High | **Live focus reverses a pinned test outside the phase's boundaries.** `T/BatchActionRunnerTests.swift:450-470` pins "a single action never reads live focus" (#23 rule). An executor bound only to the phase 2 files would be blocked, or would keep the old rule. | Phase 2 Boundaries include that file's "Live focus" section. Both `typingTargetElement` tests go along with the function. A true-red source scan on `typeText` replaces them (`liveFocusedElement(pinned: snapshot)` present, `snapshot.focusedElement` absent). The cost and the sky_key gate effect are recorded. |
| RT3 | High | **Wiring is unproven.** Compile-red pure helpers pass even if `performAction` still has its old switch or `refuseDisabledControl` is never called (predict Q1). | New `T/ActionSafetyWiringTests.swift` (true red). It checks that `performAction` calls `performClickActionSequence`; that `selectContainingListItem` calls `clickAttributeWasSet`; that the disabled check comes before `clickPoint(` and before `AXUIElementPerformAction(`; that the drag line order holds; that the old function names are gone; that the secure guard sits in the accessor; and it pins an allowlist of AXValue/AXSelectedText reader sites. |
| RT4 | High | **Locked Use symbol leak.** Upstream calls `requireUsableComputerUseSession()` inside the click `send` closure (pr-181.diff:243), before the secondary action (pr-182.diff:111), in `requireCurrentTextFocus` (pr-130.diff:204), before `set_value` read-back (pr-164.diff:213), and `DragReleaseTests` uses `LockedUseActionScope.withValidator` (pr-173.diff:225). A porter chasing a compile will add a stub. A stub would also put a failure point between mouse-down and mouse-up, which is the bug #173 fixes (counsel risk 1). | The Signatures leave every call out. Both phases' Acceptance includes the forbidden-symbol `git grep` (must print nothing). The porter-traps table below names each symbol. #173's test is rewritten as pure (no event queue, no validator). |
| RT5 | High | **sky_key menu path.** A porter might "unify" the two AX contracts, either by adding the disabled check to `skyMenuItemMatches` (`S/SkyKeyboardSimulation.swift:105-108`) or by making `skyMenuPressNote` (32-44) throw. That breaks `T/SkyKeyboardSimulationTests.swift:283-300` and the locked "NOT the sky_key menu path". | Phase 1 Must-not-edit lists `SkyKeyboardSimulation.swift` and its tests. Wiring scan (e) fails if `disabledControlRefusal(` or `lookupActionableElement(` appears there. The history entry records why click throws while the menu path notes (a batch must halt before Send, `S/BatchActionRunner.swift:160-176`). |
| RT6 | Med | **Mouse-down/up gap.** Five ways to get #173 wrong: (i) building the release after the press fails under the same nil-`CGEvent` condition; (ii) a plain `defer` posts a second mouse-up on success; (iii) setting `release.location` before a step's post succeeds releases at a point never delivered; (iv) any session or lock check between down and up; (v) the click paths (`clickGlobally`, `clickTargeted`, `clickBackgrounded`) keep the same gap. | (i) `preparedMouseRelease` is called before the down post, checked by scan (f). (ii) The flagged `defer` (`finished = true` after the real up) matches the locked "defer" wording and keeps the happy path byte-identical, as `dragGlobally`'s "no timestamp override" comment requires (`S/InputSimulation.swift:213-215`). (iii) `postDragSteps` reports a point only after its post; a test checks that a failure at step 3 releases at point 2. (iv) Forbidden grep plus the counsel rule. (v) Left out of scope (locked "on drag failure") and recorded. A comment in `postMouseEvent`/`postMouseEventToPid` says nothing that can throw may follow the post. |
| RT7 | Med | **#182 placed inside `lookupElement`** would refuse `scroll`, `set_value`, fixture clicks and batch geometry. `lookupElement` (`S/ComputerUseService.swift:1769-1775`) is called from 998, `scroll`, `setValue` and `liveGeometrySnapshot`. | `lookupActionableElement` is used at exactly two lines (1021, 1173). `lookupElement` is on the Must-not-edit list. Scan (d) checks that `performSecondaryAction` uses the actionable lookup. |
| RT8 | Med | **Upstream `focusedElement(pid:)` reads only `AXFocusedUIElement`**, which is nil for a background app. Ported as written, every background `type_text` would fail (spec N2). | Phase 2 uses `liveFocusedElement(pinned:)` (`S/ComputerUseService.swift:1639-1652`) for both the target and `isStillFocused`. The Acceptance `rg` fails on `focusedElement\(pid:` and `requireCurrentTextFocus`. |
| RT9 | Med | **Subrole missing from the text-walk batch.** The accessor guard needs the subrole for every AXValue read. `textWalkAttributes` (`S/AccessibilityAttributePrefetch.swift:24-26`) lacks it, so each row node would make a live subrole read. | Phase 2 step 3 appends `kAXSubroleAttribute`. The existing `testRowTextFlatteningReadsEachNodeOnce` and the 468 pin (`T/TreeRenderReadCostTests.swift:218-255`) catch the omission. The new equal-calls test catches extra reads on a secure node. |
| RT10 | Med | **An unguarded second accessor exists.** The 2-argument `attributeValue(of:attribute:)` is also called from `urlValue` (`S/AccessibilitySnapshot.swift:2069`). Its callers all pass `kAXURLAttribute` (1586, 1917, 2053, 2725), so there is no leak today. A future caller could pass AXValue. | The wiring scan pins the 2-argument call sites to {guarded accessor, `urlValue`}. The reader-site allowlist fails on any new site that names AXValue/AXSelectedText. |
| RT11 | Med | **Secret in error or debug text.** Upstream's debug line logs booleans only (pr-130.diff:229-231). A porter could add the value "for diagnosis". `clickDebugDescription` (`S/ComputerUseService.swift:2642-2647`) logs role, actions and frame only. | The sequencer's `log` closure gets booleans only. Test (n) asserts that no logged line holds the scripted value. Error texts are upstream's and contain no value. |
| RT12 | Med | **The `.failure` stop on Electron.** After #181, `.failure` from the first web-row parent (`S/ComputerUseService.swift:2210`), from the first x/y candidate (1110-1125) or from a list selection (1854-1873) stops the chain where it used to fall through (predict E1-E3). | Upstream parity is kept, with the reasons in the plan.md decision table. Smoke legs M-U3 and M-U4 are merge gates, and the PR body names the risk. Not changed further: narrowing the list is unmeasured and fork-native. |
| RT13 | Low | **Scan ambiguity.** `click`, `performSecondaryAction` and `typeText` each have a public wrapper and an internal declaration (944/966, 1165/1171, 1273/1282). AccessibilitySnapshot functions are at file scope (column 0). | The scan helper matches an exact declaration prefix. The end-of-body regex accepts 0-4 leading spaces. |
| RT14 | Low | **CJK grep false positive.** ComputerUseService.swift already holds CJK strings (lines 604, 609, 713, 2384). A whole-file grep would fail on fork code. | Acceptance greps only the added lines of `git diff 8b38b9f`. Upstream CJK test data is replaced with escaped emoji and combining marks (`"a\u{1F642}be\u{301}"`, caret 4 kept). |
| RT15 | Low | **Closure contract drift.** `deliverTypedText`'s `setValue` false used to mean "refused". It now means "not attempted". A later caller returning false after a failed write would bring back double typing (predict A3). | The doc comment is rewritten. The misleading test is renamed. A regression pin checks that a thrown `setValue` posts no keys. |
| RT16 | Low | **Invariant scanner tokens in new files.** `BackgroundOperationInvariantTests` (`T/...:52-54, 173-209`) scans every kit file for write statements that name a focus or window token. The new pure files hold error texts with `AXUIElementPerformAction(` / `AXUIElementSetAttributeValue(` inside string literals. The scanner collects those, finds no focus or window token, and passes. | The AX writes stay in ComputerUseService bindings, which name no focus or window token. No message may add one. There is no edit inside `performAXClickSequence` (1898-1965). An earlier draft added an `rg` "no write tokens" check to Acceptance. It would have matched those literals and failed, so it was removed (RT22). The invariant suite is the enforcement. |
| RT17 | Low | **The slow-click baseline may not reproduce.** The fork's AX messaging timeout was not measured (predict E4). | M-B1 runs first on the unported build. The sleep is raised until it shows more than 1 press. |
| RT18 | Info | Checked: the secure route needs `acceptsKeyboardText == true` for secure fields. `isClickFocusTextEntry` accepts role and subrole `AXSecureTextField` (`S/ClickTextEntryFocus.swift:11-36`), and `canUseKeyboardTextFallback` returns early on it (`S/ComputerUseService.swift:682-685`). | No change. |
| RT19 | Info | Checked: `sky_click` by element index goes through the same element branch (`.appPost, .skyClick, .global` case, `S/ComputerUseService.swift:1067`). `perform_actions` steps call the same `click`/`performSecondaryAction` (1505-1527). So two call sites cover all four tools in the locked outcome. | No change. |
| RT20 | High | **Acceptance greps were blind to new files.** Executors never commit, so new files stay untracked. `git grep` and `git diff 8b38b9f` do not see untracked files, so the forbidden-symbol and CJK checks missed exactly the files where a stub or CJK test data would land. | plan.md criteria 4 and 5 and both phases' Acceptance now use `rg` over `packages apps scripts` for forbidden symbols. CJK is checked twice: on the tracked diff, and with `rg` over every new file named in Boundaries. |
| RT21 | High | **The removed-names check matched its own test.** `rg ... typingTargetElement ... packages` would hit `ActionSafetyWiringTests.swift`, which names those strings as literals so it can assert they are absent. | Scoped to `packages/OpenComputerUseKit/Sources`. |
| RT22 | High | **The "no write tokens" checks contradicted the Signatures.** Phase 1 keeps `AXUIElementPerformAction(<action>) failed with ...` in `ClickOutcomeGrading.swift`. Phase 2 keeps `type_text AXUIElementSetAttributeValue(AXSelectedText) failed ...` in `TypedTextReplacement.swift`. Both `rg` lines would always fail. | Both lines were removed. The phase text now says the messages are allowed and why (RT16). |
| RT23 | Med | **Verification behaviour 2 (differential or randomized test against a reference) was missing.** | Phase 1: `ClickOutcomeGradingTests` checks all 16 `AXError` cases against reference bucket tables for `clickActionRan` (AXPress and AXOpen) and `clickAttributeWasSet`, and checks that `performClickActionSequence` agrees. Phase 2: `TypedTextReplacementTests` compares with a brute-force UTF-16 splice reference on 500 seeded random strings (every range, including lone surrogates), plus one timed 100k-unit input. A disagreement must be investigated, not picked (behaviour 5). |
| RT24 | Low | **The docs check was not in Acceptance.** Both phases write `docs/histories/` entries and edit ARCHITECTURE.md, and `scripts/ci.sh:7` runs `scripts/check-docs.sh`. | `bash scripts/check-docs.sh` added to both phases (green at 8b38b9f; it checks only the docs skeleton, not `plans/`). |
| RT25 | Low | **The old-list scan depended on order.** The three old lists put the codes in different orders (`S/ComputerUseService.swift:1869, 1982, 2292`). | The scan is now a set of substring checks (`case .`, `.failure`, `.cannotComplete`) on one line. On 8b38b9f it matches exactly those 3 lines. |
| RT26 | Low | **Owner-question framing was inconsistent.** plan.md called Q1/Q2 "not owner questions" in one section and sent Q2 to the owner in another. | Reframed as planner defaults that the owner may overrule. Both are returned as open questions. |

## Porter traps (upstream-only names and their fork equivalents)

| Upstream | Fork |
|---|---|
| `requireUsableComputerUseSession()` | Delete. The fork checks the lock once per call at the dispatcher. |
| `LockedUseActionScope.withValidator` (#173 tests) | Delete. Use the pure `withMouseReleaseOnFailure`/`postDragSteps` tests. |
| `AXSnapshotReadCache`, `.current`, `NodeScan` query batch (#164) | Delete. Guard `attributeValue(of:attribute:prefetch:)` instead. `find_elements` reads no AXValue (spec N5). |
| `isSecureTextField(subrole:)` | `isSecureTextElement(role:subrole:)`, which checks role OR subrole. |
| `Self.focusedElement(pid:)`, `requireCurrentTextFocus` | `liveFocusedElement(pinned:)` plus `CFEqual` in the `isStillFocused` binding. |
| `canTypeTextUsingKeyboardFallback(on:)` | Nothing. `typeTextFocus` and `typeTextRoute` already do it. |
| `pauseBeforeReadBack(x)` | `Thread.sleep(forTimeInterval: x)` (click chain) or `sleepHandler` (service). |
| `actionResult(for:)` | `finishAction(query:context:)`. |
| `if text.isEmpty { ... }` (#130) | Delete. The dispatcher already rejects empty text (spec N3). |
| `set_value` read-back skip (#164) | No target in the fork (N4). It belongs to the later #111 port. |
| `setBoolAttribute` rung (#181) | No target in the click chain. Leave `InputSimulation.setBoolAttribute` alone. |
| #201 shared "not applied" helper | Keep the six-code list local. #153 is not ported. |
| CJK test strings, Chinese docs hunks | English data, the fork's own English history entry. |
| `ElementIdentity` text in #182's ARCHITECTURE hunk | Drop it. |

## Validation against the locked outcome (auto-decisions section 2)

| Locked item | Where the plan meets it | Status |
|---|---|---|
| (a) No second press on `cannotComplete`, reusing the `skyMenuPressNote` wording | Phase 1 steps 2.1-2.3. The message carries "(AXError -25204)" and "Call get_app_state and check the app's state before ...". Exact-string tests. | Met. Scope is wider than `cannotComplete` alone, as upstream #181 is (decision table). |
| (b) Refuse disabled controls in click, perform_secondary_action, sky_click and perform_actions, NOT the sky_key menu path | Phase 1 steps 2.4-2.5 at the two call sites that serve all four (RT19). Scan (e) keeps sky_key clean. | Met. "Shared element lookup" is implemented as `lookupActionableElement` (RT7). |
| (c) Mouse-up in a defer on drag failure | Phase 1 step 2.6, flagged `defer`. | Met literally. |
| (d) type_text no longer wipes passwords; secure values dropped after classification; role OR subrole; AXSelectedText protected; with #130's rewrite | Phase 2 steps 2.1-2.6, tests 1-6. | Met. Option (a), no extra batched reads. |
| Re-implement, never cherry-pick; no forbidden symbols | Both phases' Acceptance grep, the traps table. | Met. |
| No Chinese docs, README, plugin, npm, go.mod or version hunks | plan.md criteria 5 and 6. | Met. |
| Instructions-budget test green | No tool description edits. `LocalChannelGuidanceTests` is in both regression runs. | Met. |
| Check upstream follow-up fixes | Spec checked through #228. Nothing newer was checked. | Partly met. Listed as a concern. |
| Non-goals: #47, Locked Use, agent display | Not touched. | Met. |

## Predict recommendations not adopted (and why)

- C1 role exemptions (`AXStaticText`, `AXImage`, `AXRow`, `AXCell`, `AXGroup`) and the `AXScrollToVisible` exemption: there is no evidence for them and nobody asked for them. Upstream parity is kept. U3 is recorded, with smoke leg M-U4.
- C2 fail-closed on a nil role: the stakes are low. Parity is kept, and the truth table names the limit.
- C5 read-back after an AXSelectedText write: it could throw falsely on async editors (Electron). Parity is kept and R2 is recorded.
- C6 fast refusal when the AXEnabled read times out: not requested. A hung app still ends in #181's throw.
- C7 "value hidden" marker: not requested. AppKit already answers `""`, so agents see no regression.
- S3 skipping descendant text under a secure node: AppKit and Chromium do not expose that text. Recorded as a known limit.

## Housekeeping

- Stray paths: none. This run wrote only `plan.md`, the two phase files and this report.
- Required deletions: none.
- Sandbox blocks: none.
