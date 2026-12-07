## [2026-12-07 20:33] | Task: Make the click chain stop on an uncertain outcome, refuse disabled controls, release the mouse on a failed drag

### 🤖 Execution Context
* **Agent ID**: `fullstack-developer`
* **Base Model**: `Claude Opus 5.5`
* **Runtime**: `local macOS repository workspace`

### 📥 User Query
> Re-implement upstream PRs #181, #182 and #173 (click chain safety) against the fork, without the upstream-only session and Locked Use code.

### 🛠 Changes Overview
**Scope:** `OpenComputerUseKit` (`ClickOutcomeGrading` (new), `ComputerUseService`, `InputSimulation`) and its tests.

**Key Actions:**
- **Click stop rule**: every AX answer of the click chain now goes through one grading. For an action (`AXPress`, `AXConfirm`, `AXOpen`, `AXShowMenu`), only `actionUnsupported`, `illegalArgument`, `notImplemented` and `invalidUIElement` prove the app ran nothing, so the chain may try its next way. `failure`, `cannotComplete`, `attributeUnsupported` and `noValue` mean the app may have acted: the click throws "... It may have run, so no other click method was tried. Call get_app_state ..." and no later rung runs. `attributeUnsupported` on `AXOpen` still counts as opened. Any other code keeps the old raw error text. For the `AXSelectedChildren` write of the list-row path, `failure` and `cannotComplete` stop; the six "not applied" codes (`attributeUnsupported`, `actionUnsupported`, `illegalArgument`, `noValue`, `notImplemented`, `invalidUIElement`) let the chain go on.
- **Multi-click**: when press 2 or 3 of a `click_count > 1` is refused after an earlier press went out, the click throws ("AXPress 2 of 3 was refused after 1 went out ...") instead of restarting through another method.
- **Behavior change**: `attributeUnsupported` on `AXPress` and `failure` on an Electron `AXPress` used to fall through to the next rung (descendants, hit-test candidates, the pid-posted mouse click). They now stop with the error. A slow button that answers `cannotComplete` while its handler runs is pressed once, not up to three times.
- **Disabled refusal**: an element-index `click` (any `click_method`, including `sky_click`) and `perform_secondary_action` read `AXEnabled` live before any input or cursor move. `false` refuses with "element N is disabled, so nothing was sent. ...". Menu items and menu-bar items are exempt (a closed menu reports stale state), an unreadable value is let through, and an unknown role is not exempt. Fixture clicks, `scroll`, `set_value` and the `sky_key` menu walk are unchanged.
- **Secondary action outcome** (review follow-up): `perform_secondary_action` sends its action once and never retries it. When `AXUIElementPerformAction` answers `failure` or `cannotComplete`, the action may already have run (a custom close-tab or delete action, for example), so the call now throws the click wording, naming the action: "click: <action> went out and ... It may have run ... Call get_app_state and check the app's state before clicking again; a repeat could act twice." A `perform_actions` batch stops there. Every other non-success answer keeps the old "AXUIElementPerformAction failed with <code>" text (`checkSecondaryActionResult` in `ClickOutcomeGrading.swift`).
- **Drag release**: `dragTargeted` and `dragGlobally` create the left-button release before pressing. If any step after the press throws, the prepared release is posted once at the last point the target received, so the button is never left held. On success the event sequence is the same as before and the prepared release is not posted.

### 🧠 Design Intent (Why)
A click must never act twice. The old chain treated every non-success answer as "try another way", but an app busy past the accessibility messaging timeout answers `cannotComplete` while its handler is still running, so one click could press a button up to three times. Only answers that prove nothing ran may fall through now.

This differs on purpose from the `sky_key` menu press (`skyMenuPressNote`), which reports a timed-out menu press as success with a note. A click with an unknown outcome is an error instead, because a `perform_actions` batch must halt there rather than go on to a later externally visible step such as Send. The wording reuses the note's "may have run" and "Call get_app_state" advice.

AppKit answers `AXPress` on a disabled button with success and runs nothing, so without the live `AXEnabled` read the click reads as delivered. The read is live, not from the snapshot, because an earlier batch step may have enabled the control.

Known risks, to be checked by hand before merge (M-U3, Lark/Feishu clicks, is a named merge gate): Electron and table clicks lose the later rungs for the codes that now stop, and AppKit may report `AXEnabled = false` on dimmed labels or rows, which would now be refused.

Upstream credit: upstream #181, #182, #173.

### 📁 Files Modified
- `packages/OpenComputerUseKit/Sources/OpenComputerUseKit/ClickOutcomeGrading.swift`
- `packages/OpenComputerUseKit/Sources/OpenComputerUseKit/ComputerUseService.swift`
- `packages/OpenComputerUseKit/Sources/OpenComputerUseKit/InputSimulation.swift`
- `packages/OpenComputerUseKit/Tests/OpenComputerUseKitTests/ClickOutcomeGradingTests.swift`
- `packages/OpenComputerUseKit/Tests/OpenComputerUseKitTests/DisabledControlRefusalTests.swift`
- `packages/OpenComputerUseKit/Tests/OpenComputerUseKitTests/MouseReleaseOnFailureTests.swift`
- `packages/OpenComputerUseKit/Tests/OpenComputerUseKitTests/ActionSafetyWiringTests.swift`
- `docs/ARCHITECTURE.md`
