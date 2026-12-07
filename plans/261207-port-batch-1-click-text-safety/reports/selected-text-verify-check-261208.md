# Independent check of the AXSelectedText read-back fix for type_text, 2026-12-08

## Verdict

The fix meets the requirement in the code and the unit tests. I found one small defect and fixed it: no focus re-check before keys are posted after a verified no-op. I also fixed two stale contract comments. Build, the full test suite and the docs check pass. M-U3 and M-U6 were NOT re-run. They need a new signed build and a GUI session, which this step cannot drive. PR #48 stays blocked on M-U6 until that re-run passes.

## Requirement check (TypedTextReplacement.swift, `writeTypedTextThroughSelectedText`)

| Requirement | Code | Test |
|---|---|---|
| Password fields never read | `isSecure` guard runs before any read (unchanged); the route also always posts keys for secure fields | `testSecureFieldReadsAndWritesNothing` |
| Unreadable value before the write: no write, keys | `guard let original = readValue(), let selection = readSelection() else return false` | `testUnverifiableSelectedTextWriteIsNotAttempted` (also unreadable selection, out-of-bounds selection) |
| Value and selection exactly unchanged after the bounded re-check: false, keys | 4 re-checks x 40 ms, then compare value and selection | `testSelectedTextWriteThatChangesNothingReturnsFalseSoKeysAreSent` (4 pauses, one write, one key post) |
| Typed text inserted: success | expected set = splice into the reported value and into the placeholder-free base | `testSelectedTextWriteIsVerifiedByReadingTheValueBack`, `...AppliedAsynchronouslyWithinTheReCheck...` |
| Any other change: throw, no keys | `unexpected` branch throws `stateUnavailable` | unexpected value, unreadable read-back, moved selection; each through `deliverTypedText` with 0 key posts |

The red run (`reports/selected-text-verify-red-run-261208.log`) shows 8 of the new or changed tests failing on the old behavior: the verified insert, no-op, async, unexpected, unreadable read-back, moved selection, unverifiable and debug-log tests. `testSelectedTextIntoAPlaceholderOnlyFieldIsVerified` passed on the red run, because the old code returned true without checking. It guards against a regression; it does not prove the fix.

## Fixes made in this review

1. **Focus re-check before the no-op fallback (defect).** After the write, the re-check can take about 160 ms plus the time for the AX reads. Then `deliverTypedText` posted keys to the process, and those keys go to whatever holds focus. Before this change, the last focus check ran before the write. A write that Chromium ignores looks the same as a write that was ignored because focus left the field. The unchanged branch now calls `isStillFocused()` before it returns false. If focus moved, the call throws "focus changed ... no keys were sent. Read the app state and try again." The new test `testSelectedTextNoOpAfterFocusMovedThrowsAndSendsNoKeys` checks this on the direct call and through `deliverTypedText`: it expects 0 key posts and one write. Without the guard, the call returns false and keys are posted, so the test fails (checked by reading the code, not by a red run). The no-op test now expects `isStillFocused` as the last call.
2. **Stale contract comments.** `TypeTextDelivery.swift` (`deliverTypedText`) said `setValue` returns false "only when no accessibility write was attempted". `TypedTextReplacement.swift` said it "throws once a write was attempted". The verified no-op case contradicts both. Both now match the wording in `ComputerUseService.swift`.
3. The history doc's "Insert, not append" line now says that keys are posted only after focus is confirmed. The fix is logged in `implementation-notes.md`.

## Residual risk (stated plainly)

- **Double typing beyond the window.** After an "unchanged" verdict the value is never read again, and keys are posted at once. An editor that applies the AXSelectedText write more than about 160 ms later gets the text twice: once from the late apply and once from the keys. This includes an apply that lands while the keys are being posted. Nothing in the code prevents this beyond the window. It is most likely when Chromium's AX tree updates lag. The second M-U6 attempt saw this lag with the window off stage in Stage Manager, where effects reached the tree "one action behind". The re-check never moves the window to the front. The docs name this limit.
- **Transient insert then revert.** If the editor shows the inserted text inside the window and then reverts it (for example ProseMirror rejecting a DOM change that no input event caused), the call reports success while the box ends up empty. This is the original M-U6 symptom by a different route. Only the M-U6 re-run can rule it out.
- **False "could not confirm" errors (safe, but a failed gate).** These cases throw instead of typing twice:
  - Chromium normalizes the inserted text (nbsp for trailing or double spaces in contenteditable, a trailing newline, line-ending changes).
  - A single-line field drops a newline.
  - In a placeholder-only box, the caret sits at the placeholder's length. The splice into the empty base is then out of bounds, so only the value spliced into the placeholder is expected, and a real insert reads as unexpected.

  Watch the `selected_text_outcome=` debug line during M-U6.
- **Behavior change for native apps.** A control with a settable AXSelectedText but an unreadable AXValue now gets posted keys instead of the AX write. This is safe by the requirement, but the delivery route changes.

## Not fixed (notes)

- `pauseBeforeReRead` calls `Thread.sleep(0.04)` directly, not the service's injected `sleepHandler`. This is a consistency nit with no production effect.
- Large documents: the value is read up to 6 times on this path (the first read, the first read-back, and 4 re-checks; the placeholder check adds none). This cost is not measured.

## Commands and exit codes

All runs used plain `swift`, never `--disable-sandbox`. SwiftPM ran with the agent sandbox off, and that call held only SwiftPM commands with output sent to a log.

| Command | Exit | Result |
|---|---|---|
| `swift build` (implementer's tree, before my edits) | 0 | |
| `swift test` (implementer's tree) | 0 | 1108 tests, 5 skipped, 0 failures |
| `swift build` (after my edits) | 0 | |
| `swift test` (after my edits) | 0 | 1109 tests, 5 skipped, 0 failures (1 new) |
| `bash scripts/check-docs.sh` | 0 | passes |

## Files changed in this review

- `packages/OpenComputerUseKit/Sources/OpenComputerUseKit/TypedTextReplacement.swift`: focus guard and the doc comment.
- `packages/OpenComputerUseKit/Sources/OpenComputerUseKit/TypeTextDelivery.swift`: the doc comment.
- `packages/OpenComputerUseKit/Tests/OpenComputerUseKitTests/TypedTextWriteSequenceTests.swift`: the new test and one updated assertion.
- `docs/histories/2026-12/20261207-2105-type-text-write-path.md`: one clause.
- `plans/261207-port-batch-1-click-text-safety/implementation-notes.md`: one entry.

No git state was touched.

## Unresolved questions

- M-U3 and M-U6 still need a re-run, which was the user's request. Recommended steps:
  1. Build a signed binary from this branch.
  2. Drive the checks as an MCP server through `smoke/mcp-drive.py`, with Stage Manager off and input-fallback debug enabled.
  3. For M-U6, use the empty New session prompt and `type_text "smoke text 1"`. Then click elsewhere, click the prompt again and `type_text "X"`. Check that the prompt holds `smoke text 1X` exactly once, and record which `selected_text_outcome=` line printed.
  4. Re-run M-U3 on the same build.
