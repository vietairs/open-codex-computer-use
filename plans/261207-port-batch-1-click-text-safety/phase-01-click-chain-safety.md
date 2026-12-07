---
phase: 1
title: "Click chain safety (#181, #182, #173)"
status: pending
effort: 4h
depends_on: []
blocks: [2]
---

# Phase 1: click chain safety (#181, #182, #173)

## Context

- Spec sections 2, 3 and 4 (`reports/xia-port-spec.md`). Predict E1-E9, A5, A6, Q1, Q2 (`reports/predict-261207-port-batch-1.md`). Counsel findings 1 and 4 and risks 1 and 4 (`plans/261207-upstream-pr-feature-review/reports/counsel-kongming.md`).
- Upstream reference hunks. Read them, do not copy them: `reports/upstream/pr-181.diff:115-323`, `pr-182.diff:75-152`, `pr-173.diff:77-260`.
- `S/` = `packages/OpenComputerUseKit/Sources/OpenComputerUseKit/`, `T/` = `packages/OpenComputerUseKit/Tests/OpenComputerUseKitTests/`. Line numbers are at 8b38b9f.

## Current behavior (verified at 8b38b9f)

- `S/ComputerUseService.swift:1967-1990` `performAction(named:on:availableActions:repeatCount:)` returns false for `.failure, .actionUnsupported, .attributeUnsupported, .cannotComplete, .noValue, .invalidUIElement, .illegalArgument` (line 1982). The chain then tries the next method. A slow button answers `.cannotComplete` while its handler runs, so one click can press it 3 times.
  Callers: `performPreferredClick` at 1806, 1810, 1814 and 1818, and `performContainingWebRowClick` at 2210. Those two are called from `performAXClickSequence` (1898-1965). That is called from the click element branch (1037, 1052) and the x/y `.auto` loop (1110-1125).
- `S/ComputerUseService.swift:1854-1873` `selectContainingListItem` has the same switch (line 1869).
- The click element branch is at `S/ComputerUseService.swift:1020-1024`: `lookupElement`, then `windowElementClickRefusal`, then `clickPoint`. `performSecondaryAction` (1171-1197) calls `lookupElement` (1173), then the `record.element` guard (1187-1189), then `AXUIElementPerformAction` (1191). Neither reads `AXEnabled`.
- `perform_actions` click and secondary-action steps go through the same functions (`performBatchStep`, 1505-1527). `click_method: sky_click` by element index is the `.appPost, .skyClick, .global` case of the same element branch.
- `lookupElement` (1769-1775) also serves the fixture branch (998), `scroll`, `setValue` and `liveGeometrySnapshot`. It must stay unchanged.
- `S/InputSimulation.swift:192-210` `dragTargeted` and `212-236` `dragGlobally` post mouse-down and then the steps. Any throw before the final `leftMouseUp` (nil `CGEvent` in `postMouseEvent` at 320-329 or `postMouseEventToPid` at 374-382) leaves the button held. Neither helper can throw after `event.post`/`postToPid`.
- `S/SkyKeyboardSimulation.swift:32-44` `skyMenuPressNote` is the wording source. Neither it nor its tests (`T/SkyKeyboardSimulationTests.swift:283-300`) may change. The sky_key menu walk (`skyMenuItemMatches`, 105-108, and its own `AXUIElementPerformAction` at 241) gets no disabled check.

## TDD order

Write each test file first and run it to show red, then change the code. Record the red output in `reports/phase-01-red-run.md`. Label "true red" means an assertion fails on 8b38b9f. Label "compile red" means the symbol does not exist yet, which proves only that the helper is new. That is why the wiring scans exist.

### Step 1: failing tests

1. **`T/ClickOutcomeGradingTests.swift`** (new, compile red). Port upstream `testClickSequenceNeverFallsBackAfterPartialDelivery` and `testClickChainTriesAnotherWayOnlyWhenTheAppRanNothing` (pr-181.diff:257-322) with these changes:
   - `repeatCount: 3` outcomes `[.success, .actionUnsupported]`, `[.success, .cannotComplete]` and `[.cannotComplete]` all throw, and `calls == outcomes.count`.
   - `.actionUnsupported` returns false after 1 call. Two `.success` return true after 2 calls. AXOpen with `.attributeUnsupported` returns true after 1 call.
   - The `clickActionRan` table includes `.apiDisabled` giving "stop". The `clickAttributeWasSet` table is as upstream.
   - Exact-string assertions use the fork wording (see Signature): one for `.cannotComplete`, one for `.failure` ("the app answered AXError -25200"), and one for the partial message "AXPress 2 of 3 was refused after 1 went out".
   - Every message contains `may have run` or `went out`, and `get_app_state`.
   - **Differential check (verification behaviour 2).** Build a reference table in the test: a dictionary from `AXError` to an expected bucket ("ran", "refused", "stop") for `clickActionRan(_:action: "AXPress")`, a second one for `action: "AXOpen"`, and one ("set", "refused", "stop") for `clickAttributeWasSet`. Cover every case of the SDK `AXError` enum (16 cases, `.success` through `.notEnoughPrecision`), listed by hand in the test. The table states the intended contract independently of the switch statement. Assert that each function agrees with its table for every case, and that `performClickActionSequence` with `repeatCount: 1` returns or throws exactly as `clickActionRan` says for each case. Compile red.
2. **`T/DisabledControlRefusalTests.swift`** (new, compile red). Port `testPressOnADisabledControlIsRefusedBeforeInput` (pr-182.diff:136-150):
   - A disabled `AXButton` gets the exact message.
   - Enabled gives nil. `nil` enabled on `AXWindow` gives nil.
   - Disabled `AXMenuItem` and disabled `AXMenuBarItem` give nil.
   - `nil` role with `enabled: false` gives the message. This row is not in upstream; it pins that an unknown role is not exempt.
3. **`T/MouseReleaseOnFailureTests.swift`** (new, compile red). Pure, with no events posted:
   - The body throws: release runs exactly once and the same error is rethrown (compare with `===` on a class error, or with an `Equatable` error).
   - The body succeeds: release runs 0 times.
   - Model the press as a throw outside the wrapper (`try press(); try withMouseReleaseOnFailure(...)`): a throwing press gives 0 releases and the body never runs.
   - `postDragSteps` with 5 points and `post` throwing at point 3: `delivered` saw exactly points 1-2, and a release that reads the last delivered point gets point 2, not point 3.
   - `postDragSteps` with no failure: `delivered` saw all 5 in order.
4. **`T/ActionSafetyWiringTests.swift`** (new, true red). A source scan in the style of `T/BackgroundOperationInvariantTests.swift:56-72`.
   - Locate sources the same way (`#filePath`, 3 parents up, `Sources/OpenComputerUseKit`). Add a small helper `functionBody(declarationPrefix:in:)`. It finds the first line that `hasPrefix(declarationPrefix)` (leading spaces included) and returns the lines from there up to the next line matching `^ {0,4}(public |private |fileprivate )?(static )?func `. The 0-4 spaces cover both type members and the file-scope functions that phase 2 scans in AccessibilitySnapshot.swift. Matching on the exact prefix tells the internal declarations apart from the public wrappers.
   - Assertions:
     - a. `"    private func performAction("` (ComputerUseService.swift) contains `performClickActionSequence(` and no `case .failure`.
     - b. `"    private func selectContainingListItem("` contains `clickAttributeWasSet(` and no `case .failure`.
     - c. In `"    func click("` (the internal declaration at line 966; the public one at 944 starts with `    public func`), `lookupActionableElement(snapshot: snapshot, index: elementIndex)` appears and its line comes before the first `clickPoint(for: record`.
     - d. `"    func performSecondaryAction("` (internal, line 1171) has `lookupActionableElement(`, no `lookupElement(`, and the lookup line comes before `AXUIElementPerformAction(`.
     - e. `SkyKeyboardSimulation.swift` contains neither `disabledControlRefusal(` nor `lookupActionableElement(`.
     - f. In `InputSimulation.swift`, inside both `"    static func dragTargeted("` and `"    static func dragGlobally("`: the line with `preparedMouseRelease(` comes before the line with `.leftMouseDown`, which comes before `withMouseReleaseOnFailure(`, which comes before the line with `.leftMouseUp`.
   - Phase 2 extends this file. Keep the helpers at the top so phase 2 can reuse them.

Run: `swift test --filter "ClickOutcomeGradingTests|DisabledControlRefusalTests|MouseReleaseOnFailureTests|ActionSafetyWiringTests"`. The first three fail to compile. The executor can show the wiring scan red on its own by temporarily leaving the other three files out of the build. A simpler way is to write and run the wiring file first, before the pure test files exist.

### Step 2: code changes

1. **New `S/ClickOutcomeGrading.swift`**. Holds the pure helpers in the Signature. Port the bodies from pr-181.diff:123-163 and pr-182.diff:85-90, with these changes:
   - Fork message text (below).
   - No `requireUsableComputerUseSession`.
   - Keep the six-code "not applied" list in `clickAttributeWasSet` local. Do not import #201's shared helper.
   - The file makes no AX calls. Its unknown-code messages contain the text `AXUIElementPerformAction(` and `AXUIElementSetAttributeValue(` inside string literals. That is fine: `BackgroundOperationInvariantTests` flags only write statements that also name a focus or window token, and these messages name none. Do not add a focus or window token to any message (predict E9).
2. **`S/ComputerUseService.swift:1967-1990` `performAction`**. Keep the `availableActions` guard (1968-1970). Replace lines 1972-1989 with `return try performClickActionSequence(action: action, repeatCount: repeatCount, send: { AXUIElementPerformAction(element, action as CFString) })`. The default `pause` keeps the 0.05 s sleep.
3. **`S/ComputerUseService.swift:1854-1873` `selectContainingListItem`**. Replace the `switch result` (1864-1872) with `guard try clickAttributeWasSet(result, attribute: kAXSelectedChildrenAttribute) else { return false }`, then `Thread.sleep(forTimeInterval: 0.15)` and `return true`.
4. **`lookupActionableElement`**. Add `private func lookupActionableElement(snapshot:index:)` right after `lookupElement` (after line 1775).
   - It calls `lookupElement`.
   - If `record.element` is nil, it returns the record (fixture records have no element).
   - Otherwise it reads `kAXEnabledAttribute` live with `AXUIElementCopyAttributeValue` and ignores the read error, so an unread value counts as unknown.
   - It throws `ComputerUseError.message(refusal)` when `disabledControlRefusal(enabled: value as? Bool, role: record.role, elementIndex: index)` is non-nil.
   - Doc comment: it reads now, not from the snapshot, because an earlier batch step may have enabled the control.
5. **Call sites**. Exactly two:
   - line 1021 (click element branch) `lookupElement` becomes `lookupActionableElement`. The refusal then runs before `windowElementClickRefusal`, `clickPoint` and `moveVisualCursor`, so no cursor moves and no input goes out.
   - line 1173 (`performSecondaryAction`) `lookupElement` becomes `lookupActionableElement`.
   - Do not touch line 998 (fixture click), `scroll`, `setValue`, `liveGeometrySnapshot` or `lookupElement` itself.
6. **`S/InputSimulation.swift`** (#173).
   - Add `static func withMouseReleaseOnFailure`, `static func postDragSteps`, `private static func preparedMouseRelease` and `private static func postPreparedRelease`.
   - `preparedMouseRelease` creates a `leftMouseUp` at a point. It sets click state 1 and calls `applyDragMotionFields(to:delta: nil, eventNumber:)`. That call is a no-op when `eventNumber` is nil, which matches `postMouseEventToPid`. It throws "Failed to prepare mouse release before pressing." on a nil event.
   - `postPreparedRelease` sets `event.timestamp = DispatchTime.now().uptimeNanoseconds`, posts to the pid or to `.cghidEventTap`, and sleeps 0.03 s.
   - `dragTargeted`:
     1. Create the source.
     2. `let release = try preparedMouseRelease(source: source, point: start)`.
     3. Post `mouseMoved` and `leftMouseDown` as today.
     4. `try withMouseReleaseOnFailure(release: { postPreparedRelease(release, pid: pid) }) { ... }`. Inside: `try postDragSteps(points, post: { try postMouseEventToPid(type: .leftMouseDragged, ..., point: $0, ...) }, delivered: { release.location = $0 })`, then the existing final `leftMouseUp` post.
   - `dragGlobally` has the same shape. Use `source: nil` and `eventNumber: gesture` on the release. The 0.05 s threshold sleep runs once, right after the mouse-down and before `postDragSteps`; it does not go inside the per-step `post` closure. Only the `previous`/delta bookkeeping goes inside the `post` closure: compute the delta from `previous`, post, then set `previous = point`. Keep the existing "no timestamp override" comment.
   - Add a one-line comment in `postMouseEvent` and `postMouseEventToPid`: nothing that can throw may follow the post, or a failed drag would release twice.
   - The happy path posts exactly the same events as today. The prepared release is never posted on success.
   - Do not touch `clickGlobally`, `clickTargeted` or `clickBackgrounded`.
7. **Docs**.
   - New history `docs/histories/2026-12/<yyyyMMdd-HHmm>-click-chain-safety.md`, created with `scripts/new-history.sh click-chain-safety`, in English. Record:
     - the click stop rule and the codes it covers;
     - that `.attributeUnsupported` on AXPress and `.failure` on Electron AXPress now stop where they used to fall through (spec 2.5, predict E1-E3);
     - the disabled refusal and its menu exemption;
     - the drag release;
     - the split from `skyMenuPressNote`, which is success with a note, with the reason (a batch must halt);
     - upstream credit (PR numbers only; URL and author go in the PR body).
   - `docs/ARCHITECTURE.md`:
     - line 85 (click chain bullet): add the stop rule and the disabled refusal.
     - line 82 (`perform_secondary_action` bullet): add the disabled refusal.
     - line 92 (drag bullet): add the release on failure.

## Task Contract

## Signature

```swift
// S/ClickOutcomeGrading.swift (new, pure, internal)
func clickActionRan(_ result: AXError, action: String) throws -> Bool
func clickAttributeWasSet(_ result: AXError, attribute: String) throws -> Bool
func clickMayHaveActedMessage(what: String, result: AXError) -> String
func performClickActionSequence(
    action: String,
    repeatCount: Int,
    send: () throws -> AXError,
    pause: () -> Void = { Thread.sleep(forTimeInterval: 0.05) }
) throws -> Bool
func disabledControlRefusal(enabled: Bool?, role: String?, elementIndex: String) -> String?

// S/ComputerUseService.swift (private, inside ComputerUseService)
private func lookupActionableElement(snapshot: AppSnapshot, index: String) throws -> ElementRecord

// S/InputSimulation.swift (inside enum InputSimulation)
static func withMouseReleaseOnFailure(release: () -> Void, body: () throws -> Void) rethrows
static func postDragSteps(_ points: [CGPoint], post: (CGPoint) throws -> Void, delivered: (CGPoint) -> Void) rethrows
private static func preparedMouseRelease(source: CGEventSource?, point: CGPoint, eventNumber: Int64? = nil) throws -> CGEvent
private static func postPreparedRelease(_ event: CGEvent, pid: pid_t? = nil)
```

`withMouseReleaseOnFailure` body, so that the locked "defer" wording holds and success posts nothing extra:

```swift
var finished = false
defer { if !finished { release() } }
try body()
finished = true
```

Message texts (fork wording, reusing `skyMenuPressNote`'s "(AXError N)" and "Call get_app_state and check the app's state before ..."):

- `clickMayHaveActedMessage(what: "AXPress", result: .cannotComplete)` gives:
  `click: AXPress went out and the app did not answer in time (AXError -25204). It may have run, so no other click method was tried. Call get_app_state and check the app's state before clicking again; a repeat could act twice.`
- Any other code gives `the app answered AXError <raw>` in place of `the app did not answer in time (AXError -25204)`.
- Partial multi-click gives:
  `click: AXPress 2 of 3 was refused after 1 went out, so no other click method was tried. Call get_app_state and check the app's state before clicking again.`
- Disabled gives:
  `element <N> is disabled, so nothing was sent. Wait for it to be enabled, or act on another element.`
- Unknown AX codes keep today's texts: `AXUIElementPerformAction(<action>) failed with <raw>` and `AXUIElementSetAttributeValue(<attribute>) failed with <raw>`.

## Boundaries

May create:
- `packages/OpenComputerUseKit/Sources/OpenComputerUseKit/ClickOutcomeGrading.swift`
- `packages/OpenComputerUseKit/Tests/OpenComputerUseKitTests/ClickOutcomeGradingTests.swift`
- `packages/OpenComputerUseKit/Tests/OpenComputerUseKitTests/DisabledControlRefusalTests.swift`
- `packages/OpenComputerUseKit/Tests/OpenComputerUseKitTests/MouseReleaseOnFailureTests.swift`
- `packages/OpenComputerUseKit/Tests/OpenComputerUseKitTests/ActionSafetyWiringTests.swift`
- `docs/histories/2026-12/<timestamp>-click-chain-safety.md`
- `plans/261207-port-batch-1-click-text-safety/smoke/` (hand-run kit, see below) and `plans/261207-port-batch-1-click-text-safety/reports/phase-01-*.md`

May edit:
- `packages/OpenComputerUseKit/Sources/OpenComputerUseKit/ComputerUseService.swift`, only `performAction` (1967-1990), `selectContainingListItem` (1854-1873), the line after `lookupElement` (1775), line 1021 and line 1173
- `packages/OpenComputerUseKit/Sources/OpenComputerUseKit/InputSimulation.swift`, only `dragTargeted`, `dragGlobally`, the new helpers and the one-line comments in `postMouseEvent`/`postMouseEventToPid`
- `docs/ARCHITECTURE.md`, only lines 82, 85 and 92

Must not edit: `SkyKeyboardSimulation.swift`, `SkyKeyboardSimulationTests.swift`, `BackgroundOperationInvariantTests.swift`, `ToolDefinitions.swift`, server instructions, `lookupElement`, any phase 2 file.

## Acceptance

Run from `/Users/hvnguyen/Projects/open-codex-computer-use/.claude/worktrees/port-batch-1-click-text-safety`:

```bash
swift build
swift test --filter "ClickOutcomeGradingTests|DisabledControlRefusalTests|MouseReleaseOnFailureTests|ActionSafetyWiringTests"
swift test --filter "BackgroundOperationInvariantTests|SkyKeyboardSimulationTests|LocalChannelGuidanceTests|BatchActionRunnerTests"
swift test
bash scripts/check-docs.sh
# Forbidden symbols. rg, not git grep: new files are untracked until the controller commits. Must print nothing.
rg -n "requireUsableComputerUseSession|LockedUse|AgentDisplay|TargetedQuery|AXSnapshotReadCache|ElementIdentity" packages apps scripts
# No CJK added, in tracked edits and in the new files. Both must print nothing.
git diff 8b38b9f -- packages docs | rg "^\+.*[\p{Han}\p{Hiragana}\p{Katakana}\p{Hangul}]"
rg -n "[\p{Han}\p{Hiragana}\p{Katakana}\p{Hangul}]" packages/OpenComputerUseKit/Sources/OpenComputerUseKit/ClickOutcomeGrading.swift packages/OpenComputerUseKit/Tests/OpenComputerUseKitTests/ClickOutcomeGradingTests.swift packages/OpenComputerUseKit/Tests/OpenComputerUseKitTests/DisabledControlRefusalTests.swift packages/OpenComputerUseKit/Tests/OpenComputerUseKitTests/MouseReleaseOnFailureTests.swift packages/OpenComputerUseKit/Tests/OpenComputerUseKitTests/ActionSafetyWiringTests.swift docs/histories/2026-12/*click-chain-safety.md
```
Done means all of the above pass, `reports/phase-01-red-run.md` shows the red run (each test labelled true red, compile red or regression pin), and the history entry exists.

## Review follow-up tests (owner answer, auto-decisions entry 7)

`perform_secondary_action` grades its one `AXUIElementPerformAction` answer through `checkSecondaryActionResult`: `failure` and `cannotComplete` throw the click "may have run" wording naming the action; no retry. Labels:

- `ActionSafetyWiringTests.testSecondaryActionGradesTheAnswerAfterPerformingTheAction`: true red, run red.
- `ClickOutcomeGradingTests.testSecondaryActionAnswersThatMayComeAfterTheActionSayItMayHaveRun`: compile red, run red.

Record: `reports/owner-fixes-261207.md`.

## Smoke legs (hand-run on a signed build; owner gate before merge)

Kit: `plans/261207-port-batch-1-click-text-safety/smoke/`. The executor writes the kit; the owner runs it.

- `SlowClickFixture.swift`: a re-implementation of pr-181.diff:324-360 in English. It needs no Locked Use code.
- `DisabledControlFixture.swift`: a re-implementation of pr-182.diff:153-193.
- One `*.calls.json` per leg for `open-computer-use call --calls-file <file> --sleep 0.5`.
- `README.md` with the build lines (`swiftc -o <tmp>/SlowClickFixture SlowClickFixture.swift`), the launch line (with a state-file path) and the expected state-file values.

Legs:
- **M-B1** (run first, on the unported build 8b38b9f): click "Slow action" once and record the press count. It must be greater than 1. If it is 1, raise the fixture's sleep until it reproduces (predict R-6), and record the value used.
- **M-B2** (port): slow click gives 1 press and an error matching `may have run`. Fast button single click gives 1. `click_count: 2` adds 2.
- **M-B3** (port): the disabled button is refused through `click_method: accessibility`, `click_method: sky_click` and `perform_secondary_action Increment` on the slider. Each error contains `is disabled` and the state is unchanged. Then write `enable` to the command file without a new `get_app_state`: the click succeeds, which proves the read is live. Then write `disable`: refused again.
- **M-U3** (merge gate for owner answer Q1): in Lark/Feishu (or another Electron app), one ordinary button click and one conversation-row click (the web-row path) still succeed.
- **M-U4**: in an AppKit table app (Finder list view, Mail), click a button inside a row and a dimmed label in a row. Record any "may have run" or "is disabled" error on a click that should work.
- **M-U7**: one drag on the default path and one with `OPEN_COMPUTER_USE_ALLOW_GLOBAL_POINTER_FALLBACKS=1` (window move on macOS 26) still register.

## Risks

| Risk | L x I | Mitigation |
|---|---|---|
| Electron/table clicks lose later rungs (predict E1-E3, R-4) | M x H | M-U3, M-U4. PR body. Revert path below. |
| A porter puts the disabled check inside `lookupElement` | M x M | The Boundaries forbid it. Wiring scan d checks `performSecondaryAction`, and `scroll`/`set_value` tests stay green. |
| A new `func` is inserted inside `performAXClickSequence`, which breaks the invariant scanner's body bounds (predict A6) | L x M | No edits in 1898-1965. |
| A throwing statement is added after `event.post`, so a failed drag posts a second up (predict R-14) | L x L | Comment in both post helpers. |
| AppKit reports `AXEnabled = false` on dimmed labels or rows, so clicks are refused (predict U3) | M x M | M-U4. Known risk in the PR body. Upstream parity is kept. |

## Rollback

Revert the phase 1 commit. No state, schema or contract migration. Phase 2 must be reverted first if it has landed, because `ActionSafetyWiringTests.swift` is shared.
