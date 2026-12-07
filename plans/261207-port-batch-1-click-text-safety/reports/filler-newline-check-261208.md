# Filler line break read-back fix: independent check (2026-12-08)

Verdict: no defect found. No code was changed by this check. The tolerance is narrow, the caret stays valid, and no key path was opened. The new tests fail when the fix is turned off. The full suite passes on the restored source.

## Scope

- `packages/OpenComputerUseKit/Sources/OpenComputerUseKit/TypedTextReplacement.swift` (+54/-8): new pure helper `typedTextExpectedReadBacks`, and both read-backs now use it.
- `packages/OpenComputerUseKit/Tests/OpenComputerUseKitTests/TypedTextWriteSequenceTests.swift` (+144): seven new tests.
- Four docs (one clause or sentence each) and `implementation-notes.md`.
- Live evidence: `smoke/m-u6-raw-value-261208.log` shows `original="\n" sel=0,0 expected="smoke text 1\n" got="smoke text 1"`. This matches the case the fix targets.

## The rule and why it is narrow

The helper accepts the spliced value S. It also accepts S without its last UTF-16 unit, but only when all of these hold:
- the pre-write value V ends in 0x0A;
- the selection end is before the last unit (`end < n`);
- the typed text T does not end in 0x0A;
- S ends in 0x0A;
- caret <= |S| - 1.

I checked these properties by hand:

- **Cannot accept the unchanged field.** Suppose short(S) == V. Then |T| = length + 1, and V[end..<n-1] == V[end+1..<n]. So every unit from `end` to the end of V is 0x0A. T would then be the selected text followed by V[end], which is 0x0A. That contradicts the rule that T does not end in 0x0A. So the "has not shown up yet" branch is unchanged. So are the AXSelectedText no-op check (`expected.contains` runs before `current == original`) and the late-landing `afterIgnoredWrite` check.
- **Cannot drop a typed line feed.** T ending in 0x0A turns the tolerance off. The dropped unit is always V's last unit, and it lies after the selection end.
- **Cannot drop a line feed before the selection end.** The rule needs `end < n`. When the selection covers the last line feed, or the caret is after it, the helper returns the exact value only.
- **The caret stays valid.** |short| = n - length + |T| - 1, and caret = location + |T|. So caret <= |short| exactly when `end <= n - 1`. The caret guard and the `end < n` guard are therefore the same condition. Keeping both is harmless. Dropping either one alone changes nothing, so no test can catch that alone, and that is expected.
- **UTF-16, not Character.** The check and the drop work on one 0x0A unit. They do not use the `"\r\n"` grapheme, and dropping 0x0A can never split a surrogate pair.
- **No other normalization.** NBSP, CR and a value with no trailing line feed all keep exact matching. The pure test covers these.
- **No key path.** The write path still posts no keys. `deliver` in the drop-filler test asserts 0 key posts. The typed-line-feed test also asserts 0 key posts on the throw path.
- **AXSelectedText path.** The same helper is applied to `base` and to `original`. A placeholder base of `""` adds nothing. This tolerance is an inference: Chromium ignores that write in this prompt. It is consistent with the AXValue path, and it can only turn a landed write that would have thrown "could not confirm" into a success. The proof above shows that it can never hide a no-op.

## Tests fail without the fix (mutation runs)

A literal revert of the source does not compile: the pure helper test calls `typedTextExpectedReadBacks`. So the "without the fix" run is a semantic revert in which the helper returns the exact value only. I made one targeted change per run, then ran `swift test --filter TypedTextWriteSequenceTests` from the repo root (42 tests). The logs are in the scratchpad, `m1.log` to `m5.log`.

| Mutation | Failed tests | Expected |
|---|---|---|
| M1: tolerance off (semantic revert) | drop-filler, `"a\n"` field, AXSelectedText drop, pure helper | yes. The keep-filler, typed-line-feed and `"hello"` tests passed, as they guard existing behavior |
| M2: remove the `T` does not end in 0x0A guard | typed-line-feed sequence test, pure helper | yes |
| M3: remove both the "V ends in 0x0A" and "S ends in 0x0A" guards | `"hello"` exact-match test, pure helper | yes |
| M4: remove the `end < n`, `S.last` and caret guards | pure helper only (`"a\n"` (0,2) gains `""`; `"\n"` (1,0) gains `"\n"`, which is the original value) | yes. See Medium below |
| M5: AXSelectedText call site back to exact only | AXSelectedText drop test only | yes |

After each run I restored the source from a scratch copy. The `git diff -- packages/ | shasum` value was `47850ba8…` both before the mutations and after the final restore. The test file was never changed (checked with `cmp`).

## Full suite (restored source)

- `swift test` exited 0: "Executed 1126 tests, with 5 tests skipped and 0 failures". That is 1119 plus the 7 new tests.
- There were 2 compiler warnings, both in other files and not in the changed ones.
- `bash scripts/check-docs.sh` passed.

## Findings

Critical: none.

High: none.

Medium:
- **Only the pure helper test guards the "unchanged field is never accepted" invariant for the selection-end case.** M4 shows that if the `end < n`, `S.last` and caret guards were removed, `"\n"` at (1,0) typed with `X` would accept `"\n"`, which is the unchanged field. In the AXValue path that becomes a false success: the "has not shown up yet" branch is skipped and the caret is written past the end of the value. The pure test does catch it, so this is not a gap in coverage today. A sequence-level test would pin the behavior at the boundary that matters. Suggested test: field `"\n"`, selection (1,0), a no-op AXSelectedText write, an AXValue write, and a read-back that stays `"\n"`. Expect a throw with "has not shown up yet" and 0 key posts.
- **No sequence test covers a write that never lands in the empty Chromium editor.** In that test the field is `"\n"` and the read-back stays `"\n"`. The proof covers this case, but a test would make the "has not shown up yet" path explicit for the new field shape. This is a recommendation, not a defect.

Low:
- **Known tradeoff, decided by the task.** The field `"a\n"` with the caret at 1 accepts a read-back `"aX"`. If an app other than Chromium drops a real trailing newline after an AXValue write, the call reports success. This is the decided rule, the text did land, and the call never sends keys, so the risk is accepted.
- For a value ending in `"\r\n"` with the selection before it, the helper also accepts the spliced value ending in a lone `"\r"`. No editor is known to produce that, and it still proves that the text landed. It is harmless, and I note it only for completeness.
- The pure helper test was added after the implementer's red run, because the helper did not exist yet. M1 above is the red-first evidence for it.

## Rules check

- There are no plan IDs or finding codes in the source, the test names or the comments. Docs and history files use the run labels the same way they did before this change.
- Git state was not touched: no add, commit, stash or checkout. Files were restored by copy.
- No GUI app was driven and no keys were sent.
- The agent-memory file and `pipeline-progress.md` were not edited.

Status: DONE
Summary: The filler line break tolerance is correct and narrow. A proof plus mutation runs show that it can never accept the unchanged field, a typed line feed, or a line feed before the selection end, and the caret always fits. Full swift test (1126 tests, 5 skipped, 0 failures) and check-docs pass on the restored source.
Concerns/Blockers: None blocking. Two optional sequence tests are recommended (see Medium). M-U6 must run again on a new signed build.
Open questions: Add the two recommended sequence-level tests before the re-smoke? (Recommended: yes. They are cheap, and they pin the no-false-success invariant at the write-path boundary.)
