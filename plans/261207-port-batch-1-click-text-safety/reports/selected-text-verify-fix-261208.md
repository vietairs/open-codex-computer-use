# AXSelectedText read-back fix for type_text (M-U6 regression), 2026-12-08

## Outcome

`type_text` no longer trusts an AXSelectedText write without a read-back. A write verified to have changed nothing (Chromium contenteditable) now returns false, so the caller posts keys, as the released build did. Unit tests, build, full suite and docs check pass. M-U6 itself was not re-run: it needs a new signed build and a GUI session, which this sandbox cannot drive.

## Behavior (TypedTextReplacement.swift, `writeTypedTextThroughSelectedText`)

1. Password guard first (unchanged; secure field reads and writes nothing).
2. Read value and selection. Either unreadable, or a selection that does not fit the value: no write, return false (keys). Log `selected_text_outcome=unverifiable`.
3. Expected values: the selection spliced with the typed text into the reported value, and into the placeholder-free base (`typedTextSpliceBase`), so an empty box that reports its placeholder as its value still verifies.
4. Focus check, then write AXSelectedText. Non-success: throws (unchanged).
5. Read value back; while it is not an expected value, pause (`bindings.pauseBeforeReRead`, production 40 ms) and re-read, at most `selectedTextReCheckLimit` = 4 times (about 160 ms).
6. Expected value seen: true (`outcome=inserted`). Value exactly as before and selection unchanged: false, keys sent (`outcome=unchanged`). Anything else, including an unreadable read-back or a moved selection: throws `stateUnavailable("type_text could not confirm the text written through AXSelectedText. Read the current text before retrying.")` (`outcome=unexpected`), no keys.

Debug log lines carry only outcome names, booleans and counts. The AXValue splice path and the click caret code are unchanged.

## Decisions on cases the spec left open

- Unreadable selection before the write: treated like an unreadable value (no write, false), because the no-op check needs the selection.
- Selection out of bounds for the value: same (no write, false).
- Value unchanged but selection moved: throws (not a verified no-op).
- Unreadable value on read-back after the window: throws.

## Tests (TypedTextWriteSequenceTests.swift)

New: verified insert (exact call order), no-op returns false and, through `deliverTypedText`, posts keys exactly once with one write; async apply on the third read returns true with 2 pauses and no keys; unexpected change throws with no keys; unreadable read-back throws; moved selection throws; unreadable value / unreadable selection / out-of-bounds selection write nothing and post keys; placeholder-only field verifies; debug log names each outcome without text. The old `testSettableSelectedTextIsWrittenOnce` was replaced by the exact-order verified-insert test. The fake records each pause, so no test sleeps.

## Commands and exit codes

SwiftPM's manifest sandbox fails inside the agent sandbox (`sandbox-exec: sandbox_apply: Operation not permitted`), so SwiftPM runs were re-run with the agent sandbox disabled (plain `swift`, never `--disable-sandbox`). Package root is the repo root.

| Command | Exit | Result |
|---|---|---|
| `swift test --filter TypedTextWriteSequenceTests` (sandboxed, packages dir) | n/a | SwiftPM manifest sandbox error |
| `swift test --filter TypedTextWriteSequenceTests` (red: plumbing-only, new binding field wired, no behavior change) | 1 | 24 tests, 8 failed, 25 failures; log `reports/selected-text-verify-red-run-261208.log` |
| `swift build` (after fix) | 0 | |
| `swift test --filter TypedTextWriteSequenceTests` (after fix) | 0 | 24 tests, 0 failures |
| `swift test` (full) | 0 | 1108 tests, 5 skipped, 0 failures |
| `bash scripts/check-docs.sh` | 0 | passes |

## Files changed

- `packages/OpenComputerUseKit/Sources/OpenComputerUseKit/TypedTextReplacement.swift`: new `pauseBeforeReRead` binding, `selectedTextReCheckLimit`, verified AXSelectedText helper, doc comment.
- `packages/OpenComputerUseKit/Sources/OpenComputerUseKit/ComputerUseService.swift`: wires `pauseBeforeReRead` (40 ms sleep) and updates the `typeTextUsingAccessibility` doc comment. Touched because the new binding is a required field.
- `packages/OpenComputerUseKit/Tests/OpenComputerUseKitTests/TypedTextWriteSequenceTests.swift`
- `docs/ARCHITECTURE.md`, `docs/RELIABILITY.md`, `docs/changes/feat-port-batch-1-click-text-safety.md`, `docs/histories/2026-12/20261207-2105-type-text-write-path.md`
- `plans/261207-port-batch-1-click-text-safety/implementation-notes.md` (4-line entry)

No git state touched. New files: `reports/selected-text-verify-red-run-261208.log` and this report.

## Sandbox

Two unsandboxed Bash calls did more than SwiftPM: the call that ran `swift build` and the filtered `swift test` after the fix also ran a Python edit of doc comments in `TypedTextReplacement.swift` and `ComputerUseService.swift` (the debug-log comment and the `typeTextUsingAccessibility` comment), and the full-suite call also ran read-only `rg` over five docs. All within this worktree; disclosed here.

## Residual risks

- An editor that applies the AXSelectedText write later than about 160 ms is read as a no-op and then gets the text again as keys (double insertion). The M-U6 re-run must check the prompt holds the text exactly once.
- If Chromium normalizes the value after insert (for example drops or adds a trailing newline relative to the spliced expectation), or moves the selection on a write it ignores, the result reads as "unexpected" and throws. M-U6 would then fail with an error instead of a silent success: a better failure, but still a failed gate. The `selected_text_outcome=` debug line (with input-fallback debug enabled) shows which branch ran.

## Unresolved questions

- M-U3 and M-U6 still need a re-run. Recommended: build a signed binary from this branch, drive M-U6 through `smoke/mcp-drive.py` with the input-fallback debug env set, check that the prompt holds the text exactly once and which `selected_text_outcome=` line printed, and re-run M-U3 on the same build.
