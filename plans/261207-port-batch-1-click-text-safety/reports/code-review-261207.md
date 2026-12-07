# Code review: port batch 1 (click chain safety, text write path)

Date: 2026-12-07. Reviewer: code-reviewer (read-only on source).
Worktree: `/Users/hvnguyen/Projects/open-codex-computer-use/.claude/worktrees/port-batch-1-click-text-safety`, branch `feat/port-batch-1-click-text-safety`, base `8b38b9f`. Scope: `git diff 8b38b9f` plus untracked files, `plans/` excluded.

## Verdict

No Critical defect. The click chain, the disabled-control refusal, the drag release, the password route and the no-resend rule all do what the plan says. The sky_key menu path is untouched. The success paths of `performAction`, `selectContainingListItem` and both drags post the same events as before.

The gaps are in two places:

- One user-visible risk has no blocking gate yet. After this change, a click on a background AppKit text field followed by `type_text` can replace the whole field (H1).
- Several wiring tests prove only that a helper is *called*, not that its body still does the safety work (M1).

`swift build` and `swift test` could not be re-run here: SwiftPM's nested `sandbox-exec` is refused inside the agent sandbox (see "Verification evidence"). 220 targeted tests passed from the prebuilt test bundle, which is newer than every source file.

## Scope

- Changed tracked files (291 insertions, 150 deletions): `ComputerUseService.swift`, `InputSimulation.swift`, `TypeTextDelivery.swift`, `AccessibilitySnapshot.swift`, `AccessibilityAttributePrefetch.swift`, `BatchActionRunnerTests.swift`, `TypeTextDeliveryTests.swift`, `docs/ARCHITECTURE.md`.
- New files (1,544 lines): `ClickOutcomeGrading.swift`, `SecureTextField.swift`, `TypedTextReplacement.swift`, 8 test files, 2 history entries.
- Focus: the click chain (double press, placement of the disabled guard, the sky_key menu path, drag mouse-up on every failure path, byte-identical success path) and `type_text` (password wipe, secure detection by role or subrole, AXSelectedText protection, no retype after a failed write). Also test quality: true-red labels and wiring scans.

Paths below are relative to `packages/OpenComputerUseKit/` unless they start with `docs/`. `S/` is `Sources/OpenComputerUseKit/` and `T/` is `Tests/OpenComputerUseKitTests/`. Line numbers are in the current working tree.

## Critical

None.

## High

### H1. A click followed by type_text can replace the whole content of a background AppKit text field

- Where:
  - `S/ComputerUseService.swift:1076`: `focusTextEntryAfterClick` runs after every left click on a text entry.
  - `S/ClickTextEntryFocus.swift:66-68`: `writeClickedTextEntryFocus` writes `AXFocused = true`.
  - `S/TypedTextReplacement.swift:63-75`: the AXSelectedText write.
- How it happens:
  1. A pid-posted or AX click on a background app does not move keyboard focus. So the fork writes `AXFocused = true` on the clicked field.
  2. For an `NSTextField` or `NSSearchField`, becoming first responder normally runs `selectText:`, which selects all of the content. A real mouse click places the caret instead.
  3. `type_text` now writes AXSelectedText first, which replaces the selection.
  4. So "click a field that holds `hello`, then type `X`" can now leave `X`. At `8b38b9f` the same flow left `helloX` (the old code appended).
- Status in the plan: recorded as risk U4 (Unknown x High). Smoke leg M-U1 only says "record the result". Upstream #130 has the same exposure. The fork-specific part is the post-click `AXFocused` write.
- Impact: silent data change in forms, recipient fields and search fields that hold content. It affects the most common agent flow (click, then type).
- Fix:
  1. Make M-U1 a named merge gate, next to M-U3 and M-U6.
  2. If M-U1 shows select-all, collapse the selection after the click's focus write. After `writeClickedTextEntryFocus` succeeds, and only when the field was not focused before the write, set `AXSelectedTextRange` to `(valueLength, 0)`. This mirrors the old append position and a human's click-at-end.
  3. Alternatively, accept the behavior and state it in the PR body and in the tool guidance. This is an owner decision (see open questions).

## Medium

### M1. Wiring scans check call sites, not the bodies that hold the safety rule

- Where: `T/ActionSafetyWiringTests.swift:75-91` (disabled check), `:120-130` (type_text), `:99-110` (drags).
- What can regress with every test still green:
  - `lookupActionableElement` (`S/ComputerUseService.swift:1772-1784`) could be reduced to `return try lookupElement(snapshot: snapshot, index: index)`. `DisabledControlRefusalTests` covers only the pure function, and the scans only require the name at the two call sites. I checked that no test reads its body.
  - `typeTextUsingAccessibility` (`S/ComputerUseService.swift:2287-2323`) could return `false` or drop `isSecure: focus.isSecure`. The scan only requires the name inside `typeText`, and `TypedTextWriteSequenceTests` exercises the pure sequencer with fakes.
  - The drag scan compares first-line indices only. The final `.leftMouseUp` or the `postDragSteps(` call could be moved *after* the closing brace of `withMouseReleaseOnFailure`, and the order check would still pass.
- Fix: add body scans with the existing `functionBody(declarationPrefix:in:)` helper.
  - `"    private func lookupActionableElement("` contains `kAXEnabledAttribute`, `AXUIElementCopyAttributeValue(`, `disabledControlRefusal(` and `throw`.
  - `"    private func typeTextUsingAccessibility("` contains `writeTypedTextThroughAccessibility(` and `isSecure: focus.isSecure`.
  - `"    private func typeTextFocus("` contains `isSelectedTextSettable:`. Without it, a control that only accepts AXSelectedText routes to keys.
  - For each drag body, find the line that closes the `withMouseReleaseOnFailure` closure. It is the first line after the `withMouseReleaseOnFailure(` line that equals `        }`. Assert that the `postDragSteps(` line and the `.leftMouseUp` line both fall between the opening line and that closing line.

### M2. Accessor-level redaction costs more live reads than documented when the batch read fails

- Where: `S/AccessibilitySnapshot.swift:1744-1754` (the guard), `:1809-1830` (`sanitizedValue`), `:1673-1696` (`valueTypeTrait`).
- What happens: when `AXUIElementCopyMultipleAttributeValues` fails (for example, a busy app answers `cannotComplete`), the renderer has no prefetch. Every guarded AXValue read then makes two live reads, role and subrole.
  - `sanitizedValue` calls the accessor twice for a node with no string value, which is most nodes. That adds 4 live reads per node.
  - `valueTypeTrait` calls it once more on settable nodes, so a settable node pays 6.
  - On a slow app each extra read can wait out the AX messaging timeout.
- What the docs say: the history entry (`docs/histories/2026-12/20261207-2105-type-text-write-path.md`, "When the batch call fails, the check costs two extra single reads ... per value read") and the plan both understate this. No test pins the cost in this mode. The 468 pin is batched only, and `testSelectedTextOfAPlainFieldCostsTwoExtraSingleReadsWhenTheBatchFails` covers `copySelectedText` only.
- The batched path, which is the normal path, costs nothing extra. That part is pinned.
- Fix, either one:
  - (a) In `sanitizedValue`, call `attributeValue(of:attribute:prefetch:)` once, then branch on `CFStringGetTypeID` or `NSNumber`. This halves the cost and also removes the existing duplicate AXValue read. It needs owner sign-off, because the phase file put `sanitizedValue` out of bounds.
  - (b) Keep the code. Correct the history entry to "up to 4 extra single reads per rendered node, 6 for a settable one". Add a fallback-mode count pin to `SecureSnapshotRedactionTests` for one plain node, so the cost cannot grow unnoticed.

## Low

### L1. The prepared drag release overrides the event timestamp, which breaks the fork's own rule for the global drag path

- Where: `S/InputSimulation.swift:283-292` (`postPreparedRelease`, line 285 `event.timestamp = DispatchTime.now().uptimeNanoseconds`). It conflicts with the comment at `:218-220`: "no timestamp override. This is what lets macOS recognize the synthetic sequence as a real window-server drag".
- Evidence on this machine: a freshly created mouse `CGEvent`, with a nil source or with the `combinedSessionState` source, reports `timestamp == 0`. So the comment "The event was created before the press; delivery must carry the current time" does not describe how these events behave here. With 0, the event system stamps the event when it is posted. Whether `uptimeNanoseconds` uses the same unit as the event clock on Apple Silicon (timebase 125/3) is unverified.
- Impact: failure path only. The only way the drag body can fail in the fork is a nil `CGEvent`, which is very rare. Upstream #173 does the same.
- Fix: drop the override, or at least skip it when `pid == nil` (the global path).

### L2. An element click now sends an AX read before any mouse input, for every click method

- Where: `S/ComputerUseService.swift:1010` and `S/ComputerUseService.swift:1772-1784`.
- What changed: `sky_click`, `global` and `appPost` clicks by element index used to send no AX message before the mouse events. Now they read `AXEnabled` first. On a hung app, the click waits for the AX messaging timeout before it does anything.
- Impact: latency only, and it matches upstream #182. State it in the PR body.

### L3. The splice base becomes "" when the second AXValue read fails

- Where: `S/ComputerUseService.swift:2299-2304` (`spliceBase`) and `editableBaseValue` (`:2357-2385`).
- What happens: `editableBaseValue` re-reads AXValue. If that read fails transiently, it returns `""`. Because `original` is non-empty, `spliceBase` then picks `""`. With the caret at `(0,0)`, `typedTextReplacement("", (0,0), "X")` gives `"X"`. The re-read check compares against `original` and passes, so AXValue is overwritten with only `"X"`. That is a whole-field replace.
- A field whose real content equals its placeholder text gets the same result.
- Upstream #130 has the same code.
- Fix: decide "placeholder" from `original` itself. Use `""` only when `looksLikeEditablePlaceholder(original)` is true, or when `original` equals `AXPlaceholderValue` or `AXPlaceholder` read live. Never treat a failed read as an empty field.

### L4. `perform_secondary_action` reports "disabled" before it validates the action name

- Where: `S/ComputerUseService.swift:1163`. Upstream ran the check after `matchingAction` and the element guard.
- Impact: a wrong action name on a disabled control returns "is disabled" instead of the list of valid actions. Cosmetic.
- Fix (optional): move the refusal after `matchingAction`. This keeps the order that the wiring test pins (lookup before `AXUIElementPerformAction(`).

### L5. A secure settable field loses its `string` value-type trait in snapshots

- Where: `S/AccessibilitySnapshot.swift:1673-1696`. The accessor now returns nil, so `valueTypeTrait` returns nil.
- Impact: the agent no longer sees `string` on password fields. The `settable` trait stays.
- Fix: accept and document it, or decide the trait from `isSecureTextElement` (it is always a string).

### L6. Test-quality nits

- `T/MouseReleaseOnFailureTests.swift:31-45` (`testAPressThatFailsOwnsNoRelease`) only proves that Swift's `try` stops the sequence. It cannot fail for any production reason. The plan asked for it, so keep it, but do not count it as coverage.
- `T/TypedTextReplacementTests.swift:74`: the "lone high surrogate" piece decodes to U+FFFD, so no real lone surrogate is ever tested. In production a bridged `CFString` from AX can hold one. Fix: build it with `NSString(characters: [0xD83D], length: 1) as String`, which keeps the raw unit in `.utf16`.
- `T/ActionSafetyWiringTests.swift:196-227`: the allowlist is keyed by function name. A second AXValue reader added inside an allowlisted function, such as `typeTextFocus` or `sanitizedValue`, goes undetected. Fix: key it by `file:function` plus a per-site count.

## Edge cases found while scouting (no change requested; covered by smoke legs or recorded risks)

- `.invalidUIElement` counts as "ran nothing" (upstream parity). If an app answers it *after* a press that destroyed the element, the chain may go on to a later rung and click whatever now sits at that point. This is unverified. Watch for it in M-U3 and M-U4.
- `isStillFocused` relies on `CFEqual` of two live focus reads. An app that creates a new AX element object for each query would get "focus changed" on every `type_text`, with no fallback to keys. Upstream has the same check. M-U6 covers Electron.
- `selectContainingListItem` now stops on `.failure` or `.cannotComplete` from the `AXSelectedChildren` write, where it used to fall through to AXPress. This is recorded in the history entry and is part of the M-U4 table-app leg.
- With the click-focus select-all from H1, a secure field gets pid keys that replace the selection. That matches what happens when a person tabs into the field. The M-U5 fixture sets focus without a click on purpose.

## Verified non-issues (with source)

- **Double press.** `performClickActionSequence` (`S/ClickOutcomeGrading.swift:56-84`) returns false only when the first send proves nothing ran. Any later refusal throws. The x/y `.auto` loop and the element `.auto` fallback (`S/ComputerUseService.swift:1028-1036`, `:1104-1126`) reach the mouse fallback only on false. No layer retries on `stateUnavailable` or `message`: a grep for retry and recovery logic finds only snapshot-recovery policies, which never re-run an action.
- **Disabled guard placement.** The lookup comes before `windowElementClickRefusal`, `clickPoint` and `moveVisualCursor` (`:1010-1023`). The other `lookupElement` sites (fixture 988, scroll 1207, setValue 1365, batch geometry 1532) are untouched, and `lookupElement` itself is unchanged. Batch click and secondary-action steps go through the same functions (`performBatchStep`, `:1497-1518`).
- **sky_key path.** `git diff --quiet 8b38b9f` passes for `SkyKeyboardSimulation.swift`, `SkyKeyboardSimulationTests.swift`, `BackgroundOperationInvariantTests.swift`, `TreeRenderReadCostTests.swift`, `AXAttributePrefetchTests.swift` and `ToolDefinitions.swift`.
- **Upstream `setBoolAttribute` hunk.** The fork's only `setBoolAttribute` is the window-raise helper in `S/InputSimulation.swift:476`, which is not part of the click chain. `testNoSwitchTreatsFailureAndCannotCompleteAsNothingHappened` confirms that no `.failure`/`.cannotComplete` list is left in ComputerUseService.
- **Drag release on every failure path.**
  - A failed mouse-down owns no release: the press is outside the guard.
  - A failure in any step, or in the final up, posts the prepared release once, at the last delivered point.
  - On success nothing extra is posted.
  - The 0.05 s threshold sleep and the delta bookkeeping are unchanged.
- **Password wipe.** `typeTextRoute` sends a secure focus to keys before it checks whether the value is settable (`S/TypeTextDelivery.swift:49-55`). The sequencer also returns false on `isSecure` with zero reads.
- **Secure detection and AXSelectedText.** Classification uses role OR subrole (`S/SecureTextField.swift:16-18`). The snapshot guard covers every AXValue and AXSelectedText reader (`sanitizedValue`, `valueTypeTrait`, the row and summary walks, `copySelectedText`). The focus summary line is rendered through the same accessor. `find_elements` reads no AXValue (grep). The service-side AXValue readers (`accessibilityLabels`, `editableBaseValue`) feed classification only, never output or logs (`clickDebugDescription` prints the role only).
- **No retype after a failed write.** Every path in `writeTypedTextThroughAccessibility` that returns false comes before the first write. Every failure after a write throws. `deliverTypedText` rethrows without posting keys (`TypedTextWriteSequenceTests` c, i, j, k, m; `TypeTextDeliveryTests.testAttemptedWriteThatThrowsIsNeverResentAsKeys`).
- **Red labels.** The phase 1 and phase 2 red-run reports label the tests correctly.
  - `testSecureFieldCostsTheSameRoundTripsAsAPlainFieldWhenBatched` is labelled "regression pin".
  - The base run of `testSecureValuesNeverRenderWith*` rendered `hunter2-row`, so the row-walk coverage is real.
- **Port rules.**
  - The forbidden-symbol `rg` prints nothing. It also checks `requireCurrentTextFocus` and `focusedElement(pid:`.
  - No CJK appears in tracked edits or in the new files.
  - No plan IDs or phase numbers appear in new code or tests.
  - `git diff --check` is clean.
  - `bash scripts/check-docs.sh` passes.

## Verification evidence

- `swift build` and `swift test`, run from the worktree root, both fail before compiling. SwiftPM's manifest build runs `sandbox-exec`, which the agent sandbox refuses (`sandbox-exec: sandbox_apply: Operation not permitted`). The task forbids bypassing the sandbox, so the full suite was not re-run here.
- 220 tests passed (0 failures) from the prebuilt bundle `.build/out/Products/Debug/OpenComputerUseKitTests.xctest`, run with `xcrun xctest -XCTest <classes>`. The bundle was built at 21:02:58, after the last source change at 21:01:42. Classes run:
  - new in this change: `ClickOutcomeGradingTests`, `DisabledControlRefusalTests`, `MouseReleaseOnFailureTests`, `ActionSafetyWiringTests`, `SecureTextFieldTests`, `SecureSnapshotRedactionTests`, `TypedTextReplacementTests`, `TypedTextWriteSequenceTests`;
  - existing: `TypeTextDeliveryTests`, `TreeRenderReadCostTests`, `AXAttributePrefetchTests`, `BackgroundOperationInvariantTests`, `BatchActionRunnerTests`, `SkyKeyboardSimulationTests`, `LocalChannelGuidanceTests`, `BackgroundFocusResolutionTests`, `ClickTextEntryFocusTests`.
- The wiring scans read the current sources from disk, so their result is current.
- A full-bundle run stalled at the SkyLight SPI probe test. `AppAgentQuitMarkerTests` failed on `mkdtemp`. Both are effects of the sandbox, not of this diff. This is therefore not a full-suite pass. The tester's 1,075-test green run (`reports/test-1b.md`) is the tester's evidence, not mine.

## Recommended actions (priority order)

1. H1: make M-U1 a merge gate. Decide whether to collapse the selection after the click's focus write (owner).
2. M1: add the four body scans to `ActionSafetyWiringTests`.
3. M2: correct the fallback-cost text in the history entry and add a fallback count pin. Optionally make `sanitizedValue` read the value once (owner sign-off).
4. L1: remove the timestamp override from `postPreparedRelease`, at least for the global path.
5. L3: base the placeholder decision on `original`, not on a re-read.
6. L2, L4, L5, L6: PR-body notes and small test fixes.

## Plan follow-ups

- Plan code steps for both phases look complete against `plan.md`, `phase-01-click-chain-safety.md` and `phase-02-text-write-path.md`.
- Still open, and owner-run: smoke legs M-B1 to M-B3 and M-U1 to M-U7, with results to be pasted into the PR and the history entry. The history entry says "not run yet".
- Acceptance criterion 1 ("no new warnings in the touched files") could not be checked here, because the build was blocked by the sandbox.

## Required deletions

None.

## Unresolved questions

1. H1: should M-U1 become a merge gate? If select-all is confirmed, should the post-click focus write collapse the selection to the end? Recommended: yes to both. The alternative is to accept the behavior and document it in the PR body and the tool guidance.
2. M2: may `sanitizedValue` be changed to read AXValue once (outside the phase file's boundaries), or should only the docs and a count pin change? Recommended: change only the docs and add the count pin in this PR, and do the `sanitizedValue` change as a follow-up.
