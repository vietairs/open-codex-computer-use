# Prediction Report: port upstream batch 1 (#181, #182, #173, #164 + #130) into the fork

Date: 2026-12-07. Skill: ak-predict, 5 personas (architecture, security, performance, UX/agent-caller, QA/testing).
Inputs: `reports/xia-port-spec.md` (the spec), counsel `plans/261207-upstream-pr-feature-review/reports/counsel-kongming.md`,
`reports/auto-decisions-261207-port-batch-1.md` (locked outcome, section 2), upstream diffs in `reports/upstream/`.
Read-only. No source edited. Line numbers are at fork `main` 8b38b9f, in the worktree
`.claude/worktrees/port-batch-1-click-text-safety`. `S/` = `packages/OpenComputerUseKit/Sources/OpenComputerUseKit/`,
`T/` = `packages/OpenComputerUseKit/Tests/OpenComputerUseKitTests/`.

## Verdict: CAUTION

The spec is sound and matches the source. No persona found a STOP trigger: no unmitigated data exposure, no design
incompatibility, no read explosion on the batched path. But the port changes four user-visible behaviors at once:
click errors, disabled refusals, type_text insert position, and secure-field routing. Several failure modes appear
only on real apps (Electron/Lark, Chromium, AppKit tables), and unit tests cannot reach them. Proceed with the
mitigations and the must-test list below. Three items change the spec (C2, C3, C4 in the conflicts table). They are
planner decisions, not owner questions.

## Evidence checked in this run (beyond the spec)

- E1. `performContainingWebRowClick` (S/ComputerUseService.swift:2176-2219) walks up to 6 parents and calls
  `performAction(named: kAXPressAction)` on each one that looks like a row. If that path is chosen and returns false,
  `performAXClickSequence` returns false (1908-1913, 1915 skipped) and the caller falls to `performNonAXClickFallback`
  (1037-1046). After #181, a `.failure`/`.cannotComplete` on the first parent throws, so neither the next parent nor
  the app_post mouse fallback runs. This path is gated to the Electron/Lark scope (`isElectronScopedWebRowClickOptimizationTarget`, 696).
- E2. The x/y `.auto` loop (S/ComputerUseService.swift:1110-1125) iterates `clickCandidates` (best element, then
  hit-test element). After #181, a throw on candidate 1 skips candidate 2 and the mouse fallback.
- E3. `selectContainingListItem` (1854-1873) runs first for every single left click on a non-web element inside a
  list item. Today `.failure` returns false and the chain goes on to AXPress on the clicked element. With
  `clickAttributeWasSet`, `.failure` throws "may have acted".
- E4. The fork sets no app-wide AX messaging timeout: `AXUIElementSetMessagingTimeout` appears only at
  SkyKeyboardSimulation.swift:211 (0.5 s, menu path), SkyLightTargetWindowValidation.swift:115,143 and
  LazyWebAccessibility.swift:111,114. The click chain's `AXUIElementPerformAction` therefore runs on the OS default
  timeout. This run did not measure that default. Upstream's history says about 1.5 s on upstream. The spec's
  slow-click fixture sleeps 2 s.
- E5. The snapshot already renders a `disabled` trait from the prefetched `AXEnabled` (S/AccessibilitySnapshot.swift:1657),
  so an agent can see why #182 refused.
- E6. `BatchActionRunner.run` (S/BatchActionRunner.swift:160-176) stops at the first thrown step and still returns the
  step lines plus a final state. A "may have acted" throw inside `perform_actions` therefore comes back with state.
- E7. The read-cost pin `testWalkRoundTripCountIsPinned` (T/TreeRenderReadCostTests.swift:218-223, value 468) drives
  `TreeRenderer` only (`render`, 171-195). It never reaches `SnapshotBuilder` or `copySelectedText` (S/AccessibilitySnapshot.swift:692, 1765).
  Every `sanitizedValue` (1299, 2676, 2706) and `valueTypeTrait` (1666) caller passes a prefetch. So 468 stays green
  if `kAXSubroleAttribute` joins `textWalkAttributes`, and `testRowTextFlatteningReadsEachNodeOnce` (243-255) fails
  if it does not. The live reads that the guard adds in `copySelectedText` are not pinned by any test.
- E8. `accessibilityLabels(for:)` (S/ComputerUseService.swift:2262-2275) reads AXValue per candidate inside
  `isLikelySyntheticSideAction` (2142-2148), which runs on the click chain's hit-test loop. The value stays in process
  and is used only for matching.
- E9. `BackgroundOperationInvariantTests` scans for the tokens `AXUIElementSetAttributeValue(`, `AXUIElementPerformAction(`,
  `setBoolAttribute(`, `performAction(` together with AXFocused / window-order attribute tokens (T/BackgroundOperationInvariantTests.swift:52-54, 173-196),
  and scans the body of `performAXClickSequence` for `Raise`, `kAXMainAttribute`, `kAXFocusedAttribute`,
  `setBoolAttribute(`, `.activate(` (198-209). `performClickActionSequence(` does not contain the token `performAction(`.
  The new type-text writes (AXSelectedText, AXValue, AXSelectedTextRange) name no focus or window-order token.
- E10. The upstream #130 test (pr-130.diff:325-335) uses CJK test strings (`"中🙂文e\u{301}"`).

---

## Persona 1: Architecture

Predicted failure modes:
- A1. **Guard drift for future element actions (#182).** The spec puts `refuseDisabledControl` at two call sites
  (click element branch, `performSecondaryAction`) instead of in `lookupElement` (deviation D1, correct reason:
  `lookupElement` also serves scroll, set_value, fixture mode and batch geometry). The tools planned for later batches
  (#68, #124, #213) will add element-action sites. A porter can call `lookupElement` and forget the refusal, and
  no test catches it. Proposal: one helper `lookupActionableElement(snapshot:index:)` = `lookupElement` + live
  disabled check, used by the two action sites only. This matches the locked wording "shared element lookup" more
  closely than D1 does, and keeps scroll/set_value/geometry on plain `lookupElement`.
- A2. **Two contracts for one AX error.** After #181, `.cannotComplete` on the click chain throws, while the sky_key
  menu path (`skyMenuPressNote`, S/SkyKeyboardSimulation.swift:32-44) returns success with a note. That is deliberate
  (spec Q1: a throw halts a batch before Send). But a later reader may "unify" them in the wrong direction. Record
  the split and the reason in the history entry and `docs/ARCHITECTURE.md`.
- A3. **Closure contract change in `deliverTypedText`.** `setValue` returning false used to mean "the write was refused".
  Now it must mean "no write was attempted". Any later caller that returns false after a failed write brings back
  double typing. The doc comment (S/TypeTextDelivery.swift:55-56) must change. The name of
  `testSettableTextFieldWritesValueThenFallsBackToKeys` (T/TypeTextDeliveryTests.swift:100-115) still describes the old
  meaning. Rename it or comment it so that `setValueSucceeds: false` models "not attempted".
- A4. **File size.** ComputerUseService.swift is 2922 lines. The #130 write sequence adds about 80 lines. Moving it to an
  extension in another file would require widening `private` helpers (`isSettable`, `stringValue`,
  `editableBaseValue`). Better: keep the thin AX bindings in ComputerUseService and put the sequencing logic,
  closure-injected, in `TypedTextReplacement.swift` (see Q-side conflict C3).
- A5. **Drag release: catch, not defer (D2).** Architecture agrees with the spec: a catch-only release with a pre-built
  up event leaves the happy path byte-identical, which `dragGlobally`'s "no timestamp override" comment
  (S/InputSimulation.swift:213-215) requires. A `defer` guarded by a `released` flag, set after the real up is
  posted, is equivalent and literally a defer. Either works. The invariant both rely on: no statement that can throw
  may sit after `event.post` in `postMouseEvent`/`postMouseEventToPid` (320-329, 374-382). Otherwise the catch posts a
  second up.
- A6. **Invariant scanner.** New code must not add a `func` inside `performAXClickSequence` (the scanner ends the body
  at the next `private func`/`func`), and new pure files must not name the scanned tokens (E9).

## Persona 2: Security

Predicted failure modes:
- S1. **Write wipe (primary bug).** Today `type_text` on a settable secure field writes `"" + text`
  (S/ComputerUseService.swift:2287-2288). The route change (`isSecure -> .postKeysToProcess`) plus a backstop as the
  first statement of the new write function closes it. Failure mode: the backstop or route uses only the subrole, and
  a field with ROLE `AXSecureTextField` (S/AccessibilitySnapshot.swift:302-308, S/ClickTextEntryFocus.swift:14,24)
  still takes the AX write. The truth table must cover role-only.
- S2. **Snapshot exposure.** Option (a) still reads AXValue in the render batch
  (S/AccessibilityAttributePrefetch.swift:10), so a cleartext-returning app (Electron, Java, custom-drawn: the
  counsel's "Unknown" row) puts the plaintext in process memory. The single guard in
  `attributeValue(of:attribute:prefetch:)` (S/AccessibilitySnapshot.swift:1741) must run before every consumer:
  `sanitizedValue`, `valueTypeTrait`, `copySelectedText`, `descendantTexts*`. Failure mode: a consumer reads through
  the non-prefetch live accessor (1732) directly. The spec's sweep says none does today. Keep it that way with a
  source-scan test (must-test M-S4).
- S3. **Descendant leak under a secure node.** A custom secure field can expose its text as child `AXStaticText`
  nodes. The guard classifies the node that is read, so a non-secure static-text child of a secure parent still
  renders its value. AppKit and Chromium do not do this (per #164's body). Unknown for custom-drawn apps. Low
  likelihood, high impact. Cheap mitigation: the renderer and the text walks skip the text of descendants of a
  secure node. Planner decision; at least record it as a known limit.
- S4. **Fail-open classification.** Role nil and subrole nil means "not secure" (spec section 5.6). With
  `AXUIElementCopyMultipleAttributeValues`, each attribute can fail on its own, so the role can be missing while the
  value is present. Elements with no role are rare, so failing closed (hide AXValue/AXSelectedText when the role is
  unreadable) costs almost nothing in output. Planner decision; if kept fail-open, list it in the PR body.
- S5. **Secondary channels.** Error and debug text must never contain a value: the upstream debug line
  (pr-130.diff:262) prints booleans only; keep it that way. The new "text changed before input" messages must not
  echo the value. `Decision*.swift` and `find_elements` inherit the snapshot guard (spec N5, sweep); no extra work.
- S6. **No regression in the lock model.** Stripping `requireUsableComputerUseSession` is right (counsel risk 1). The
  failure mode is a porter adding a stub to make code compile. The success-metric grep catches it.

## Persona 3: Performance

Predicted failure modes:
- P1. **Batched render path: zero extra reads, if done as specified.** Role and subrole ride in `renderAttributes`;
  adding subrole to `textWalkAttributes` keeps one `.multiple` call per text-walk node (E7). Failure mode: the
  subrole is left out of `textWalkAttributes`, which makes the row walk issue a live subrole read for every
  AXValue read (about 20 rows × several nodes). `testRowTextFlatteningReadsEachNodeOnce` would catch this.
- P2. **Fallback path (batch read fails) multiplies reads.** With no prefetch, every AXValue read in the guard costs
  2 live reads (role, subrole). `sanitizedValue` can read AXValue twice (1802 then 1807) and `valueTypeTrait` once,
  so one settable text node can gain about 6 live reads. Apps whose multi-attribute read fails already run on
  single reads, so this adds about 2× on value reads for them. Mitigation: classify each node once (compute
  `isSecure` in the renderer and pass it down), or check only when the value read succeeded and is non-empty.
- P3. **Guard in ComputerUseService `stringValue` (spec 5.4).** It adds 2 live reads to every AXValue read in that
  file, including `accessibilityLabels` per click-chain candidate (E8) and `editableDescendantTextValues` per child
  (2358-2380). On a slow Electron app, each read is a cross-process call. Mitigation: pass a known role/subrole
  (records carry `role`/`subrole`), or guard only the write path (see conflict C4).
- P4. **#130 write path costs more round trips.** Upstream's sequence: 3 settable checks, AXValue read ×3, range read
  ×3, `editableBaseValue` (descendant walk to depth 4), focus check ×2. With the fork's `liveFocusedElement`, each
  focus check can probe AXFocused on every text-entry record of a background app
  (S/ComputerUseService.swift:1639-1652). That is about 12-20 AX calls in place of about 4, which adds maybe
  100-300 ms per `type_text` on a slow app. Acceptable, but measure it once in the smoke.
- P5. **#182 adds one live AXEnabled read per element click.** On a hung app, the read waits for the AX timeout,
  returns an error, is treated as unknown (allowed), and then AXPress waits for the timeout again. So the worst case
  is 2× the timeout before the error. Mitigation: if the AXEnabled read answers `.cannotComplete`, refuse at once
  with "the app did not answer; nothing was sent". This is fast, and it is safe because no input went out. Do not set
  a messaging timeout on `record.element`: the timeout is stored per element reference and would also change the
  later AXPress timeout, and with it #181's behavior.
- P6. **#181 makes the worst case better.** One timeout and then an error, in place of three presses (upstream: 6.2 s
  down to about 1.5 s). **#173 costs nothing on the happy path** (one CGEvent is pre-created).
- P7. `copySelectedText` gains up to 2 live reads per snapshot (focused element only). Negligible, and not pinned (E7).
  Optional: pass the renderer's known role/subrole.

## Persona 4: UX / agent-caller behavior

Predicted failure modes:
- U1. **New error class "may have acted".** Agents usually retry on error. The message must say plainly "read state
  first, a repeat could act twice". Tool descriptions cannot change (the instructions budget,
  T/LocalChannelGuidanceTests.swift:68), so the message text is the only teacher. In `perform_actions` the batch
  stops and returns state (E6), which is good. In a single `click` no state comes back, so the agent must call
  `get_app_state`. Keep the substring `may have acted`.
- U2. **Lost fallbacks on Electron/Lark (E1, E2, E3).** Clicks that used to succeed through a later rung (next parent
  row, hit-test candidate, AXPress after a failed row select, app_post mouse fallback) now fail after the first
  `.failure`. To the agent this is a click regression. `.attributeUnsupported` and `.noValue` on AXPress now stop too
  (spec 2.5). Severity depends on how often Chromium/Lark answer `.failure` for an action that did nothing. Nothing
  here has measured that.
- U3. **Disabled refusal over-reach (#182).** (a) AppKit code sometimes dims labels with `isEnabled = false`. A click
  on such an `AXStaticText` inside a table row is now refused before `selectContainingListItem` can select the row.
  (b) `perform_secondary_action AXScrollToVisible` on a disabled control is refused, though scrolling does not
  operate the control. (c) In a batch, "type text, then click Send" is refused when Send becomes enabled a few
  hundred ms after typing (debounced validation). Before the port, AXPress on the disabled Send succeeded silently
  and did nothing, which is worse. Now the batch stops with a clear error, which is better, but agents will see
  more batch failures. Mitigations: exempt non-control roles (`AXStaticText`, `AXImage`, `AXRow`, `AXCell`, `AXGroup`)
  and `AXScrollToVisible`. Keep upstream's immediate refusal (no polling) for KISS. Planner decision; the locked
  wording "refuse disabled controls" allows exempting elements that are not controls.
- U4. **type_text now inserts at the caret and replaces the selection, where it used to append at the end.**
  Predicted, NOT verified: when `click` focuses a non-empty NSTextField through AX (`writeClickedTextEntryFocus`),
  AppKit may select all of its text, as it does on Tab focus. A following `type_text` then REPLACES the whole field
  through the AXSelectedText write. Before the port it appended. High impact if true (silent loss of field
  content), even though it matches what real keystrokes would do. This is #130's intended behavior, so it is not an
  owner question, but it must be tested (M-U1) and stated in the history entry and the PR body.
- U5. **Silent no-op on Chromium-like editors (R2).** The AXSelectedText write is preferred and has no read-back
  (pr-130.diff:253-255, 279-284, 296). Upstream's open PR #155 shows the Chrome omnibox accepts that write and ignores
  it. `type_text` then reports success with no text entered, and the agent goes on to Send. Mitigation within the
  no-resend rule: if AXValue was readable before the write, the selection length was 0, and the value is unchanged
  after the write, THROW "the app accepted the write but the text did not change; read the field before retrying".
  Never retype. Planner decision (conflict C5).
- U6. **Electron rich-text inputs lose the AXValue append (R1, spec Q2).** When the selection range is unreadable, the
  new path returns false and the text goes as pid-posted keys. Those reach Lark-like inputs in the background
  unreliably, and the keys path does not verify, so text can be lost silently. Still owner Q2; this persona supports
  the spec's recommendation only if the Lark manual check passes.
- U7. **Secure fields.** After the port, `type_text` on a password field holding `hunter2` should give `hunter2X`, but
  the snapshot no longer shows any value, so the agent cannot check its own input. It may type again, giving
  `hunter2XX`. A password field also loses its `string` trait (`valueTypeTrait` gets nil). Mitigation: render a
  fixed marker (for example `value hidden`) on secure nodes, decided from role/subrole only. This is tool output,
  not server instructions, so the budget is not affected. Optional, low cost.
- U8. **Background secure input.** Whether pid-posted keys reach an `NSSecureTextField` in a background app (and in a
  frontmost app under Secure Event Input) is unverified in the fork. Upstream's smoke passed on its own build.
  Must-test.
- U9. **Single `type_text` now reads focus live (spec 6.2).** A stale cached snapshot used to reach the write with an
  invalid element and fall back to keys. Now it is refused with `typeTextNeedsTextFocusMessage`. This fails closed,
  which is correct. Agents will see this message a little more often.

## Persona 5: QA / testing

Predicted failure modes:
- Q1. **Red-before proofs are weak where they matter most.** A compile failure on a new pure helper
  (`clickActionRan`, `disabledControlRefusal`, `typedTextReplacement`) proves the helper exists, not that it is wired
  in. A port where `performAction` still returns false on `.cannotComplete`, or where `refuseDisabledControl` is never
  called, passes every proposed unit test. Fix: add source-scan wiring tests in the style of
  `BackgroundOperationInvariantTests`, which the fork already uses:
  `performAction(named:` calls `performClickActionSequence`; `selectContainingListItem` calls `clickAttributeWasSet`
  and its old `switch result` is gone; the click element branch and `performSecondaryAction` call the disabled check
  before `clickPoint(` and `AXUIElementPerformAction(`; `typeText`'s `setValue:` closure calls the new write
  function, and `typeTextBySettingFocusedValueIfAvailable` no longer exists.
- Q2. **The #130 write sequence is unit-testable if it is built like the fork's other sequencers.** The spec says
  it is not unit-testable (no fake write backend). The fork's own pattern says otherwise: `deliverTypedText` takes
  closures, and upstream's `performClickActionSequence` takes `send:`. Write the sequence as a pure function over a
  small struct of closures (settable checks, read value, read range, write, write range, focus check). Then these
  rules become unit tests: secure gives false before any read; nothing written gives false; a write that is
  attempted and fails throws and never resends; a value or range mismatch before the write throws; a read-back
  mismatch after the write throws; the caret is restored. The same pattern applies to the drag loop (#173):
  `performDragSequence(points:post:release:)` lets a test check that the release goes to the last DELIVERED point.
  It must not go to the point whose post failed.
- Q3. **Smoke baseline may not reproduce (E4).** The slow-click fixture sleeps 2 s. If the fork's effective AX
  messaging timeout is longer than that, the unported fork answers `.success`, presses once, and the baseline proves
  nothing. Run the fixture on the unported build first and record the press count. If it shows 1, lengthen the
  handler sleep until the baseline shows more than 1.
- Q4. **Golden and pin stability.** Add the secure nodes in a NEW test file (spec 5 tests), never to `makeFixture`:
  that would change the golden text and the 468 pin. The pin does not cover `copySelectedText` (E7). If the planner
  wants that cost pinned, add a separate `SnapshotBuilder`-level count test. Otherwise state that it is unpinned.
- Q5. **English-only test data (E10).** Replace the CJK strings in the ported UTF-16 tests with escaped emoji,
  combining marks and astral-plane characters that give the same surrogate coverage (for example
  `"a\u{1F642}b e\u{301}"`, `"\u{1D538}"`).
- Q6. **Tests that must stay green:** T/SkyKeyboardSimulationTests.swift:283-300, T/BackgroundOperationInvariantTests.swift
  (all; especially 173-209), T/AXAttributePrefetchTests.swift:89-100 (renderAttributes order),
  T/TreeRenderReadCostTests.swift (golden, 468, three-round-trip, row flattening), T/TypeTextDeliveryTests.swift (3
  memberwise inits at 8-10 must compile with a defaulted `var isSecure`), T/BackgroundFocusResolutionTests.swift:144,
  T/LocalChannelGuidanceTests.swift:68 (instructions budget), plus the full `swift test`.
- Q7. **Do not port upstream's `secretReads == 0` assertion.** Option (a) still reads AXValue in the batch. Assert
  only that the plaintext never appears in output, and that the secure node's call counts equal those of a matching
  non-secure node.

## Load-bearing assumptions (cross-persona)

| # | Assumption | If wrong | How to check |
|---|---|---|---|
| L1 | An AX `.failure`/`.cannotComplete` can arrive after the app acted (upstream measured 3 presses) | #181 only removes fallbacks | Slow-click smoke on the fork baseline (Q3) |
| L2 | Chromium/Lark rarely answer `.failure` for a press that did nothing | Click regressions on Electron (U2) | Electron smoke legs M-U3, M-U4 |
| L3 | AppKit/Chromium return `""` or a mask for secure AXValue | The snapshot filter becomes the primary control, not defense in depth | Cleartext-providing secure fixture (M-S2) |
| L4 | Pid-posted keys reach a secure field in a background app | `type_text` on passwords fails silently | M-U5 |
| L5 | The AX focus write does not select all of a text field's content | U4 does not happen | M-U1 |

---

## Agreements (all personas align)

- Re-implement, do not cherry-pick. Strip every upstream-only symbol. Keep the instructions budget unchanged.
- Throw (not success with a note) on an uncertain click, so a batch halts before Send (spec Q1). All five agree.
  UX asks for the message to stay actionable.
- #182's live AXEnabled read at execution time (not from the pinned snapshot) is correct. The sky_key menu path stays
  untouched.
- #173 as a catch-only release with a pre-built up event (D2). The happy path stays byte-identical.
- #164 option (a) with one guard at the prefetch-aware accessor, plus subrole in `textWalkAttributes`. Zero extra reads
  on the batched path.
- Secure focus routes to keys. The write function keeps a one-line backstop.
- Every finding that only a real app can show needs a hand-run smoke leg pasted into the PR. Unit tests alone are not
  enough evidence for this batch.

## Conflicts and resolutions

| # | Topic | Architecture | Security | Performance | UX | QA | Resolution |
|---|---|---|---|---|---|---|---|
| C1 | Where the #182 check lives | One helper `lookupActionableElement` at action sites | Indifferent | Indifferent | Exempt non-control roles and AXScrollToVisible | Needs a wiring scan test | Use `lookupActionableElement` at the two action sites, plus a scan test. Exemptions: planner decision (recommend exempting `AXStaticText`/`AXImage`/`AXRow`/`AXCell`/`AXGroup` and `AXScrollToVisible`). Menu items stay exempt as upstream. |
| C2 | Fail-open vs fail-closed on unreadable role | Keep parity | Fail closed on nil role | Indifferent | Indifferent | Add a truth-table row | Fail closed when the role is nil. It costs almost nothing in output and removes one leak path. Planner may keep parity and list it as a known limit instead. |
| C3 | Unit-testability of the #130 write | Pure logic in a new file | Wants the "secure before any read" rule tested | Indifferent | Indifferent | Closure-injected sequencer | Changes the spec: build the sequence with injected closures, as `deliverTypedText` and `performClickActionSequence` are built, and unit-test its rules. Keep the AX bindings in ComputerUseService. |
| C4 | Guard inside ComputerUseService `stringValue` (spec 5.4) | Avoid widening helpers | Defense in depth | +2 live reads per value read on click-chain paths (P3) | Indifferent | Not unit-reachable | Changes the spec: guard the write path (route plus backstop) and every value that can reach output. For internal-only readers (`accessibilityLabels`, `editableDescendantTextValues`), classify using the record's known role/subrole, or skip them, since their values never leave the process. Record the choice. |
| C5 | Read-back after an AXSelectedText write | Upstream parity (none) | Indifferent | 1 extra read | Throw on an unchanged value (U5) | Testable through C3 | Changes the spec (recommended): when the value was readable, the selection length was 0, and the value is unchanged after the write, throw. Never retype. If the planner keeps parity, record R2 in the PR body. |
| C6 | Disabled read on a hung app | Indifferent | Indifferent | Fail fast on `.cannotComplete` (P5) | Clear "not answering" error | Pure fn row | Add `.cannotComplete` -> refuse with "nothing was sent" in `disabledControlRefusal`'s input. This is a small fork-native addition; planner decision. |
| C7 | Secure-field marker in output | Indifferent | No value, length or hash | Zero reads | Marker helps the agent avoid re-typing (U7) | Golden unaffected (new file) | Optional: render a fixed `value hidden` marker on secure nodes, from role/subrole only. |

## Risk summary (consolidated, severity-ranked)

| ID | Risk | Severity | Early signal | Mitigation |
|---|---|---|---|---|
| R-1 | U4: after `click` focuses a non-empty field, `type_text` replaces all of its content in place of appending (unverified AppKit select-all) | High | Smoke M-U1 shows the field holding only the typed text | Test it. If true, state it in the history and PR body. Consider a click-then-type note in the result text. |
| R-2 | U5/R2: an AXSelectedText write that is accepted but ignored (Chromium-like) reports success with no text | High | A Chrome/Electron smoke leg shows an empty field after success | C5 read-back that throws, never retypes |
| R-3 | U6/R1: Electron rich-text (Lark) loses the AXValue append path; background pid keys drop text silently | High (fork is Lark-heavy) | Lark manual check shows no text | Owner Q2 (spec). Run the Lark manual check before merge. |
| R-4 | E1/E2/E3: #181 removes later rungs (next web-row parent, hit-test candidate, AXPress after a failed row select, mouse fallback), so some Electron/table clicks now error | Medium-High | "may have acted" errors on clicks that never acted (app state unchanged) | Electron + table smoke legs (M-U3, M-U4). Record in the PR body. |
| R-5 | Wiring not proven: pure-helper tests pass while production paths still use old behavior | Medium-High | Grep shows the old `switch result` or old function name still present | Source-scan wiring tests (Q1) |
| R-6 | Q3: slow-click fixture does not reproduce on the fork baseline (timeout longer than the 2 s sleep), so no red-before proof | Medium | Baseline shows 1 press | Run the baseline first and lengthen the sleep until it reproduces |
| R-7 | U3: #182 refuses dimmed labels / AXScrollToVisible / just-enabling Send in batches | Medium | `is disabled` errors on rows or labels in AppKit tables | C1 exemptions. The message tells the agent to wait. |
| R-8 | U8: pid-posted keys do not reach a background secure field | Medium | Smoke M-U5 shows no change | Record as a known limit. Agent uses set_value for passwords. |
| R-9 | S3: plaintext in descendant static text of a custom secure field | Medium (low likelihood, high impact) | A cleartext fixture shows `hunter2` under a secure node | Skip descendant text under secure nodes, or record as a known limit |
| R-10 | P2/P3: extra live reads in the single-read fallback and in click-chain heuristics | Medium (perf) | Slower snapshots on apps where multi-attribute reads fail | Classify once per node; known-role parameter (C4) |
| R-11 | S4: fail-open when the role is unreadable | Low-Medium | — | C2 |
| R-12 | P5: hung app doubles the wait before the click error | Low | A click on a frozen app takes 2× the timeout | C6 |
| R-13 | A3: a future `setValue` closure returns false after a failed write, which brings back double typing | Low | — | Doc comment, test rename, sequencer test "attempted write never resends" |
| R-14 | A5: a statement that can throw, added after `event.post`, makes the catch post a second mouse-up | Low | — | Comment the invariant in the post helpers. Sequencer test for #173. |
| R-15 | Q5/E10: CJK test data breaks the English-only rule | Low | Grep for CJK in new tests | Escaped emoji and combining marks |
| R-16 | U7: no visible value on a password field, so the agent re-types | Low | — | C7 marker |

## Must-test list

Unit (CI, must fail before the port or be a wiring scan that fails before it):
- M-C1. `ClickOutcomeGradingTests`: the full `clickActionRan`/`clickAttributeWasSet` table, including `.apiDisabled` -> throw,
  AXOpen + `.attributeUnsupported` -> ran (no second open), and `repeatCount: 3` sequences `[.success,.actionUnsupported]`
  (throws "2 of 3"), `[.success,.cannotComplete]` (throws), `[.cannotComplete]` (throws "may have acted"),
  `[.actionUnsupported]` (false, chain continues). The message keeps `may have acted` and uses the fork wording.
- M-C2. Wiring scan: `performAction(named:` body calls `performClickActionSequence`. `selectContainingListItem` calls
  `clickAttributeWasSet`. No `case .failure, .actionUnsupported, .attributeUnsupported, .cannotComplete` list is left in
  the click chain.
- M-D1. `disabledControlRefusal`: disabled button -> message; enabled -> nil; nil -> nil; `AXMenuItem`/`AXMenuBarItem` -> nil;
  plus any rows for exemptions chosen in C1 and C6.
- M-D2. Wiring scan: the disabled check runs in the click element branch before `clickPoint(` and in
  `performSecondaryAction` before `AXUIElementPerformAction(`, and nowhere in the sky_key menu walk.
- M-M1. `MouseReleaseOnFailureTests`: press throws -> 0 releases and the body is not run; body throws -> exactly 1
  release and the same error is rethrown; success -> 0 releases. If a drag sequencer is extracted (Q2): failure at
  step k releases at point k-1 (the last delivered point), not at point k.
- M-S1. `SecureTextFieldTests` truth table: subrole only, role only, both, neither, nil/nil (and the C2 nil-role row).
- M-S2. Snapshot secure test (new file, `FakeAccessibilityTree`): subrole-secure node and role-secure node, each with
  AXValue `hunter2-planted` and AXSelectedText `hunter2-selected`, settable. No output line contains `hunter2`, in both
  the batched and the `supportsMultipleAttributeReads = false` variants. In the batched variant, the call counts on
  the secure node equal those on a matching non-secure text field, with no `.single(kAXValueAttribute)` or
  `.single(kAXSelectedTextAttribute)`. Include a secure node inside a row, to cover the `descendantTexts*` walk.
- M-S3. `TypeTextDeliveryTests`: secure + settable -> `.postKeysToProcess`, and the `setValue` closure is never called;
  role-only secure gives the same; non-secure unchanged; SelectedText-only-settable focus -> `.setFocusedValue`.
- M-S4. Scan: no `AXValue`/`AXSelectedText` read in AccessibilitySnapshot.swift outside the guarded accessor.
- M-T1. `TypedTextReplacementTests` (ported, English-only data): UTF-16 splice, caret, combining marks, out-of-range
  and split-surrogate rejection.
- M-T2. If C3 is adopted, the write-sequencer tests: secure -> false before any read; not writable / no range ->
  false with zero writes; write error -> throws, no resend; value or range changed before the write -> throws;
  read-back mismatch -> throws; caret restore failure -> throws; and, if C5 is adopted, unchanged value after a
  SelectedText write -> throws.
- M-G1. Keep green: everything in Q6, the full `swift test`, and the forbidden-symbol grep
  (`requireUsableComputerUseSession|LockedUse|AgentDisplay|TargetedQuery|AXSnapshotReadCache|ElementIdentity`) with no hits.

Manual smoke (signed build, results pasted into the PR):
- M-B1. Slow-click baseline on the UNPORTED fork: record the press count. It must be greater than 1, or the sleep must be lengthened (Q3).
- M-B2. Slow click on the port: 1 press, error matches `/may have acted/`. Fast button single click = 1 press. `click_count: 2` = +2.
- M-B3. Disabled fixture: refused via `click_method: accessibility` and via `perform_secondary_action Increment`; state
  unchanged; enable without a re-snapshot -> succeeds; disable without a re-snapshot -> refused.
- M-U1. Click (by element_index) an NSTextField that holds `hello`, then `type_text X`. Record the result for the
  app_post click and for the AX click (predicts `X` if select-all happens, `helloX` or a caret insert otherwise).
- M-U2. Text fixture: replace a selection in `hello world`; caret preserved; value-only fallback; rejected write -> error, no keystrokes.
- M-U3. Electron/Lark: one ordinary button click and one web-row click (the E1 path) both still succeed.
- M-U4. AppKit table: click a button inside a row whose selection is refused (E3), and click a dimmed label in a row (U3a).
- M-U5. NSSecureTextField holding `hunter2`: `type_text X` -> `hunter2X` with the app frontmost AND in the background; no
  `hunter2` in `get_app_state` or `find_elements` output; cleartext-providing secure field -> no `hunter2` in output.
- M-U6. Chrome/Electron text input: `type_text` lands, or throws (if C5 is adopted); never reports success with an empty field.
- M-U7. Drag on the happy path is unchanged (a window-server drag still registers on macOS 26).

## Recommendations

1. Adopt `lookupActionableElement` plus the wiring scan tests (C1, Q1). These prove that the safety rules are wired
   in, not only that the helpers exist.
2. Build the #130 write as a closure-injected sequencer (C3), and add the C5 read-back throw. Together they cover
   R-2 and R-13 with CI tests instead of manual checks alone.
3. Run M-B1 before anything else. Without a reproducing baseline, #181 has no red-before evidence.
4. Run M-U1, M-U3, M-U4 and M-U6 before merge. Write the results and the four behavior changes (click errors,
   disabled refusal, insert at caret / replace selection, secure routing) into the history entry and the PR body.
5. Keep the secure guard at the prefetch-aware accessor with subrole in `textWalkAttributes`. Classify once per node
   on the fallback path, and use known roles in ComputerUseService (C4, R-10).
6. Planner decisions to record (not owner questions): C1 exemptions, C2 fail-closed, C6 fast refusal, C7 marker,
   S3 descendant skip.

## Status

Status: DONE_WITH_CONCERNS
Summary: Five-persona prediction for batch 1 complete. Verdict CAUTION: the design holds; four spec changes are
proposed (C1 helper, C3 testable sequencer, C4 guard placement, C5 read-back), and seven real-app smoke legs are
required before merge.
Concerns: R-1 (U4, field content replaced after click) and R-6 (the AX timeout and the slow-click baseline) are
unverified predictions that only a signed-build smoke can settle. R-3 depends on owner Q2.
Open questions: none new. Spec Q1 (throw; recommendation unchanged, confirmed by E6) and Q2 (follow upstream;
recommendation stands only if the Lark manual check M-U3/M-U6 passes) still apply.

Stray paths: none.
Required deletions: none.
Sandbox blocks: none.
