# Follow-ups: port batch 1 (click chain safety, text write path)

Work found in review that is not part of this branch. Owner answers: `reports/auto-decisions-261207-port-batch-1.md` entry 7. Sources: `reports/code-review-261207.md`, `reports/security-261207.md`.

## 1. Caret to the end after click focus (conditional on M-U1)

- Trigger: only if the hand-run check M-U1 shows select-all, that is, `click` by element_index on an AppKit field holding `hello` followed by `type_text X` leaves only `X`.
- Change: after the click writes `AXFocused = true` on a text-entry control, move the caret to the end of the value (`AXSelectedTextRange` = `{length, 0}`), but only when the field was not focused before the click. A field that already had focus keeps the selection the user or agent made.
- Why: `type_text` now replaces the selection, so an AppKit select-all on focus turns a click-then-type into a whole-field replace. The old append hid this.
- Status: done in this PR (3155f37). M-U1 failed first, then passed on the rebuilt signed build with default, accessibility and app_post clicks (reports/merge-gate-smoke-261207.md).

## 2. One AXValue read in `sanitizedValue`

- Change: when the batched read fails, `sanitizedValue` and the renderer read `AXValue` more than once per node, and each read pays the role and subrole check. Read the value once per node and reuse it.
- Test impact: `SecureSnapshotRedactionTests.testFallbackRenderReadCostPerNodeIsPinned` pins the current fallback cost (4 extra single reads per rendered node, 6 for a settable node without a value). Lower that pin on purpose in the same change, and say so in the history entry.

## 3. Harder password detection

- Live re-read: when the batched read covered role and subrole but returned neither (the batch lost them), re-read role and subrole live before deciding that a node is not secure.
- `AXRoleDescription`: also treat an element whose role description is the secure text field description as secure, for custom controls without the secure role or subrole.
- Why: detection fails open today. A value can reach snapshots, and an undetected password field that reports `""` with the caret at `{0,0}` can be replaced by `type_text` before the read-back throws.

## 4. `invalidUIElement` after a send: smoke before any rule change

- Question: an app may answer `invalidUIElement` after its own press removed the element (a sheet that closes itself). Today that answer counts as proof that nothing ran, so the chain tries other candidates and the mouse fallback.
- Step first: a hand-run smoke with a self-closing sheet fixture, to see which answer AppKit gives. Change the grading only on that evidence; the current rule follows upstream.

## 5. Disabled check for x/y clicks (security low)

- Change: the coordinate click path does not call `lookupActionableElement`. A disabled `NSButton` answers `AXPress` with success, so an x/y click on it reads as delivered although nothing ran. Run `disabledControlRefusal` for each candidate record the coordinate path presses.
- Impact: no double action; the gap is a success report when nothing happened.

## 6. Re-check secure focus before posting keys (security low)

- Change: on the key route, focus is read once, then the text is posted in 20 ms chunks with no focus re-check. Every password field now takes this route. For a secure focus, check that the focused element is still the same before each chunk (or refuse text that contains a newline), so the rest of a secret never lands in the next focused control.

## 7. Drag release timestamp (low)

- Change: `postPreparedRelease` (`InputSimulation.swift`) replaces the prepared mouse-up's timestamp with the current time. It runs on the failure path only and matches upstream. Check whether any app rejects a release whose timestamp is later than the last drag event.

## 8. Secondary-action error names the requested action (low)

- Change: the `perform_secondary_action` "may have run" error names the raw AX action. For an AppKit custom action, that is a multi-line descriptor with a pointer value. Name the action the caller requested instead.

## 9. Non-throwing settable check in type_text focus (low)

- Change: `typeTextFocus` uses the throwing `isSettableForSetValue(AXValue)`. An error there blocks both the password key route and the selected-text route. Upstream uses a non-throwing check; the base already behaves this way.
