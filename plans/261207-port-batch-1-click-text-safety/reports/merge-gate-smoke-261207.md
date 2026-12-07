# Merge-gate hand checks: M-U1, M-U3, M-U6

Date: 2026-12-07. Build: PR branch at 31c24b2, `./scripts/build-open-computer-use-app.sh release` with `OPEN_COMPUTER_USE_NOTARIZE=skip`. Signed with Developer ID Application (team 3HB354R355), bundle id `com.ifuryst.opencomputeruse`. Accessibility access works with this build.

## M-U1: FAIL (select-all, existing text replaced)

Fixture: `smoke/TextInputFixture.swift`, reset with `{"reset": true, "target": "view"}`, so the field (index 2, value `hello`) was not focused before the click.

| Build | Click method | Click result | Field after `type_text X` | State file |
|---|---|---|---|---|
| PR branch | default (`auto`) | `Selected text: [hello]` | `X` | `"field":"X","fieldSelection":[1,0],"valueWrites":0,"selectedWrites":0,"keyEvents":0` |
| PR branch | `accessibility` | `Selected text: [hello]` | `X` | same as above |
| Installed 0.3.12-vietairs.2 (pre-port) | default | `Selected text: [hello]` | `helloX` | not captured |

The click makes AppKit select all of the field. The pre-port build appended anyway (AXValue append). The ported write path writes into the selection, so the user's text is replaced. This is a regression against the released build. Per the merge-gate rule, follow-up 1 (move the caret to the end after a click sets focus, only when the field was not focused before) is needed before merge.

## M-U1 re-run after the caret fix: PASS

Build: 3155f37 (caret fix), same signed release script. Field reset to `hello`, not focused, before each click.

| Click method | Field before | Field after `type_text X` | State file |
|---|---|---|---|
| default (`auto`) | `hello` | `helloX` | `"fieldSelection":[6,0],"valueWrites":0,"selectedWrites":0,"keyEvents":0` |
| `accessibility` | `hello` | `helloX` | same |
| `app_post` | `hello` | `helloX` | same |

The click still selects all (AppKit), then the caret moves to the end, and the typed text is appended. This matches the released build. The posted-event timing concern (app_post) did not show on this fixture. sky_click was not run.

## M-U3: INCONCLUSIVE (no regression seen)

Lark/Feishu is not installed. Antigravity (Electron) sits at its sign-in screen. The owner approved the Claude desktop app (Electron) as the stand-in. Its window was off stage in Stage Manager, so no screenshot and no pointer events were possible.

| Click | PR branch | Installed 0.3.12-vietairs.2 |
|---|---|---|
| "Activity panel" toggle button, by element index | error: "x/y coordinates cannot target this window: it is off stage in Stage Manager" | same error |
| Sidebar chat row link "MCP 2.0 and token usage", by element index | reported success; the chat did not open | reported success; the chat did not open |

Both builds behave the same, so the port adds no regression here. No click returned "may have run" or "is disabled". A real pass needs an Electron window that is on stage (Lark, or Claude desktop brought on stage).

## M-U6: NOT RUN

The only Electron text box available was the message box of another live Claude Code session in a hidden window. Typing a draft there was judged too intrusive for an inconclusive result, and M-U1 already blocks the merge, so every gate must run again after the follow-up fix.

## M-U3 and M-U6 second attempt (2026-12-08): still INCONCLUSIVE, no regression seen

Setup: Claude desktop (Electron). The owner grouped its window into the terminal's stage, but the kit still reported "off stage in Stage Manager" on every read, and no screenshot was available. Effects of clicks reached the accessibility tree late, often one action behind, which points to a throttled background renderer.

Harness finding: the one-shot CLI (`call --calls-file`) is not a fair driver for Electron. Through the CLI, a sidebar link click did not navigate on the released build either. Driven as an MCP server (`smoke/mcp-drive.py`, the same path the released build runs in), both builds navigated on the first link click. Use MCP-server driving for Electron checks.

| Check | PR branch (3155f37, MCP) | Released 0.3.12-vietairs.2 (MCP) |
|---|---|---|
| "Hide sidebar" / "Show sidebar" button by index | toggles once per press when the tree catches up; one press showed its effect only on the next read | same lag; one press showed no effect at read time |
| Sidebar link "New session" / "Projects" by index | navigated on the first click (MCP) | navigated on the first click |
| Errors containing "may have run" or "is disabled" | none | none |
| M-U6: click the empty New session prompt, then `type_text "smoke text 1"` | click left focus on the web area; `type_text` refused: "found no focused text field". Nothing typed. | click focused the prompt; `type_text` reported success, but the prompt stayed empty |

Reading: no click regression. On M-U6 the branch fails closed (clear error, nothing typed) where the released build reports a success that did not happen. Neither result is a pass, because the window was off stage. Nothing was sent; the prompt box is empty.

A clean M-U3/M-U6 pass needs a window that the kit reports as on stage (Stage Manager off, or Lark).

## M-U3 and M-U6 third attempt (2026-12-08, Stage Manager off): M-U3 PASS, M-U6 FAIL (regression)

Setup: owner turned Stage Manager off. Claude desktop (Electron) window on screen; the kit no longer reported "off stage" and tree updates were immediate. Both builds driven as MCP servers (`smoke/mcp-drive.py`), same steps, empty New session prompt box at the start.

| Check | PR branch (3155f37) | Released 0.3.12-vietairs.2 |
|---|---|---|
| "Hide sidebar" then "Show sidebar" by index | each press toggles once | same |
| "Projects" link, then "New session" link by index | each navigates on the first click | same |
| "may have run" / "is disabled" errors | none | none |
| Click prompt, `type_text "smoke text 1"` | reports success; prompt stays empty | prompt = `smoke text 1` |
| Click a button, click prompt again, `type_text "X"` | reports success; prompt stays empty | prompt = `smoke text 1X` (appended) |

M-U3 passes. M-U6 fails: on the branch, `type_text` into a Chromium rich-text box reports success and inserts nothing.

Cause (from source, `TypedTextReplacement.swift` `writeTypedTextThroughAccessibility`): when AXSelectedText is settable the branch writes it and returns true with no read-back. Chromium's contenteditable accepts the AXSelectedText write with `.success` but the editor does not insert the text. The released build posted key events, which work. Nothing was sent; the prompt box was cleared with set_value afterwards.

## Fourth attempt (2026-12-08, build c9f3181, read-back fix): M-U1 PASS, M-U6 FAIL

Build: c9f3181 (AXSelectedText read-back, keys only on a verified no-op), signed release script. `swift test`: 1109 tests, 5 skipped, 0 failures. Stage Manager off.

M-U1 (fixture, reset to `hello`, not focused, before each click): default, `accessibility` and `app_post` all give `helloX`, caret `[6,0]`.

M-U6 (Claude desktop, `smoke/mcp-drive.py`, same steps as the third attempt, run three times):

| Step | PR branch (c9f3181) | Released 0.3.12-vietairs.2 (third attempt) |
|---|---|---|
| Click prompt, `type_text "smoke text 1"` | reports success; prompt stays empty (3 of 3 runs) | prompt = `smoke text 1` |
| Click a button, click prompt again, `type_text "X"` | prompt = `X` | prompt = `smoke text 1X` |

Instrumented run (temporary uncommitted file log, removed and rebuilt after; log in `smoke/m-u6-debug-route-261208.log`): both calls took the key fallback (`route=postKeysToProcess`, focus has AXValue and AXSelectedText settable). So the read-back worked: the AXSelectedText write changed nothing and was not trusted. But the 12 posted keys for `smoke text 1` were lost; the single key `X` landed.

Cause: the released build never posts keys to this field. Its old write path appended through AXValue (`value + text`), which Chromium applies. The branch now tries AXSelectedText, then posts keys, and pid-posted keys to the Electron prompt are not reliable. A likely fix: after a verified AXSelectedText no-op, fall back to the AXValue splice path when AXValue is settable (as the release did), and post keys only when neither accessibility write is possible. This changes the fix the owner chose, so it waits for the owner.

## Fifth attempt (2026-12-08, build c906418, AXValue fallback): M-U1 PASS, M-U6 FAIL (text lands, call reports an error)

Build: c906418 (after a verified AXSelectedText no-op, the checked AXValue splice runs; keys only when no accessibility write is possible), signed release script. `swift test`: 1114 tests, 5 skipped, 0 failures. Stage Manager off.

M-U1 (fixture, reset to `hello`, not focused, before each click): default, `accessibility` and `app_post` all give `helloX`, caret `[6,0]`.

M-U6 (Claude desktop, `smoke/mcp-drive.py`, same steps as before, one run):

| Step | Prompt after | `type_text` result |
|---|---|---|
| Click prompt, `type_text "smoke text 1"` | `smoke text 1` | isError: "type_text value changed after writing; caret was not moved. Read the current text before retrying." |
| Click a button, click prompt again, `type_text "X"` | `smoke text 1X` (no duplicate) | same error |

The text now lands correctly, and the baseline check held (no double insert on the `X` call). But Chromium applies the AXValue write asynchronously: the immediate read-back does not see it yet, so the call reports a failure for a write that landed. A caller that retries on that error would insert the text twice, so this still blocks merge. Fix: give the AXValue read-back (and the caret read-back) the same bounded re-check the AXSelectedText path has, and always throw (never post keys) when it runs out. Nothing was sent; the prompt was cleared with set_value and read back empty.

## Sixth attempt (2026-12-08, build 7e8abe9, read-back re-check): M-U1 PASS, M-U6 FAIL on the first insert only

Build: 7e8abe9 (bounded re-check on the AXValue and caret read-backs). `swift test`: 1119 tests, 5 skipped, 0 failures. Stage Manager off.

M-U1: default, `accessibility` and `app_post` all give `helloX`, caret `[6,0]`, no errors.

M-U6, three runs: `type_text "smoke text 1"` into the empty prompt lands the text but returns "value changed after writing; caret was not moved" (3 of 3). `type_text "X"` returns success and the prompt reads `smoke text 1X` (3 of 3). The prompt was cleared with set_value and read back empty each time.

Raw read (temporary uncommitted file log, reverted; `smoke/m-u6-raw-value-261208.log`): the empty Chromium prompt reports its value as `"\n"` with selection (0,0). The splice expects `"smoke text 1\n"`. After the write Chromium reports `"smoke text 1"`: the lone line break is the empty editor's filler, and it is dropped once the editor holds text. The strict read-back comparison therefore fails on the first insert into an empty Chromium editor only.

## Seventh attempt (2026-12-08, build 98b92f9, filler line break accepted): M-U1 PASS, M-U6 PASS

Build: 98b92f9 (the read-back also accepts the spliced value without the field's own trailing line feed, only when that line feed sat after the selection end and the typed text does not end in one), signed release script. Tests added in 070dae4. `swift test`: 1128 tests, 5 skipped, 0 failures. Stage Manager off.

M-U1 (fixture, reset to `hello`, not focused, before each click): default, `accessibility` and `app_post` all give `helloX`, caret `[6,0]`, no errors.

M-U6 (Claude desktop, `smoke/mcp-drive.py`, three runs; run 1 raw output in `smoke/m-u6-98b92f9-run1.json`):

| Step | Prompt after | `type_text` result |
|---|---|---|
| Click prompt, `type_text "smoke text 1"` | `smoke text 1` (3 of 3) | success (3 of 3) |
| Click a button, click prompt again, `type_text "X"` | `smoke text 1X` (3 of 3) | success (3 of 3) |
| `set_value ""` | empty, placeholder shown (3 of 3) | success |

Nothing was sent.

## Verdict

M-U1, M-U3 and M-U6 pass on 98b92f9. The hand-check gate for PR #48 is met. Merge still needs the owner's Yes/No.
