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

## M-U3: INCONCLUSIVE (no regression seen)

Lark/Feishu is not installed. Antigravity (Electron) sits at its sign-in screen. The owner approved the Claude desktop app (Electron) as the stand-in. Its window was off stage in Stage Manager, so no screenshot and no pointer events were possible.

| Click | PR branch | Installed 0.3.12-vietairs.2 |
|---|---|---|
| "Activity panel" toggle button, by element index | error: "x/y coordinates cannot target this window: it is off stage in Stage Manager" | same error |
| Sidebar chat row link "MCP 2.0 and token usage", by element index | reported success; the chat did not open | reported success; the chat did not open |

Both builds behave the same, so the port adds no regression here. No click returned "may have run" or "is disabled". A real pass needs an Electron window that is on stage (Lark, or Claude desktop brought on stage).

## M-U6: NOT RUN

The only Electron text box available was the message box of another live Claude Code session in a hidden window. Typing a draft there was judged too intrusive for an inconclusive result, and M-U1 already blocks the merge, so every gate must run again after the follow-up fix.

## Verdict

PR #48 is not merge-ready. M-U1 fails with a regression against the released build. Follow-up 1 is needed, then M-U1, M-U3 and M-U6 run again on a new signed build.
