# Reliability and Operability

## Current Minimum Verification Bar

- Build: `swift build`
- Unit tests: `swift test`
- End-to-end smoke: `./scripts/run-tool-smoke-tests.sh`
- macOS SkyLight live-device regression: `OPEN_COMPUTER_USE_RUN_SKY_CLICK_LIVE_TEST=1 swift test --filter SkyClickLiveTests`
- macOS covered and other-Space window regression (opt-in, isolated Chrome, run from Terminal.app with Accessibility and Screen Recording granted to it): `OPEN_COMPUTER_USE_RUN_OCCLUSION_LIVE_TEST=1 swift test --filter OcclusionKeepAliveLiveTests` needs Stage Manager off; `OPEN_COMPUTER_USE_RUN_CROSS_SPACE_LIVE_TEST=1 swift test --filter CrossSpaceLiveTests` needs a second Desktop and one manual Desktop switch when the test beeps. Procedures: `docs/references/macos-window-visibility-and-spaces.md`.
- Windows runtime: `(cd apps/OpenComputerUseWindows && go test ./...)`, `./scripts/build-open-computer-use-windows.sh --arch amd64`; screenshot-related changes also need verification on an interactive Windows desktop that a normal window returns an image and a 1x1, minimized, or cloaked window returns none.
- Linux runtime: `(cd apps/OpenComputerUseLinux && go test ./...)`, `./scripts/build-open-computer-use-linux.sh --arch arm64`
- Local diagnostics:
  - `open-computer-use doctor`
  - `open-computer-use snapshot <app>`

## Known Critical Dependencies

- On macOS, `Open Computer Use.app` must be granted `Accessibility` and `Screen Recording`; the terminal itself should no longer need to be a required authorization target.
- macOS `click_method=sky_click` additionally depends on the private SkyLight / ApplicationServices symbols `SLEventPostToPid`, `SLEventSetIntegerValueField`, `CGEventSetWindowLocation`, `SLPSPostEventRecordTo`, and `GetProcessForPID`. The runtime probes for these dynamically and fails closed, but macOS updates, signing changes, or shifts in a target app's input policy can still break background delivery. Beyond DOM, foreground PID, mouse, and z-order, controlled live-device regression must also verify foreground AppKit active state, key window, first responder, and resign/key-loss counts.
- macOS `key_method=sky_key` uses the same five symbols as `sky_click` and fails closed when any is missing. It also depends on the key-window record layout and on the target app's `AXFocusedWindow` reporting the window it made key; re-run the opt-in `OPEN_COMPUTER_USE_RUN_SKY_KEY_LIVE_TEST=1 swift test --filter SkyKeyboardLiveTests` after macOS updates.
- The macOS window keep-alive and hardware window capture depend on `SLSPackagesEnableWindowOcclusionNotifications`, `SLSCopySpacesForWindows`, `SLSCopyManagedDisplaySpaces` and `SLSHWCaptureWindowList`, resolved at runtime apart from the `sky_click` / `sky_key` symbols, so a missing one never disables those methods. The occlusion and capture calls pass pointers whose layout was read from disassembly, so they run only on verified macOS major versions (`windowServerSPIVerifiedMajorVersions`, macOS 27 today); on any other version nothing is pinned and screenshots come from ScreenCaptureKit. After a macOS update, check the layouts and re-run the two covered and other-Space live tests before adding the version.
- The smoke suite depends on a local GUI session; it cannot be treated as a headless-environment command.
- `get_app_state` results for ordinary apps depend on the AX tree and window screenshots, so output varies across complex apps; Electron/WebView apps typically have very deep AX trees, and the current implementation compresses empty wrappers and relaxes traversal depth to prioritize retaining actionable text, buttons, and input fields.
- The Linux runtime depends on a logged-in desktop user session; when `XDG_RUNTIME_DIR`, `DBUS_SESSION_BUS_ADDRESS`, or the display environment is missing, it attempts to auto-discover the current user's session env from `/run/user/<uid>` and common desktop processes. A pure SSH tty still cannot access the AT-SPI GUI tree directly if no desktop session can be found.
- GNOME Wayland screenshots may be restricted by the compositor; the current Linux bridge treats black images as invalid screenshots and omits the image block.

## Current Troubleshooting Order

1. Run `open-computer-use doctor` first to check permission status; if permissions are missing, the command launches the permission onboarding window via the `.app` app agent, and if everything is already granted it just prints status and exits.
2. Use `open-computer-use list-apps` to confirm whether the target app is discovered.
3. Use `open-computer-use snapshot <app>` to determine whether it's a transport issue or a snapshot/action issue.
4. If only `sky_click` fails, re-run `get_app_state` first to confirm the window still exists, its app is not hidden and the window is not minimized; "could not confirm that it is not minimized" means the window is off screen and accessibility did not answer for it; "target app is frontmost, but the snapshot's window is not its focused window on the current Space" means the click would have made the window key, raised it or switched Space, so use the default click method there; a lock refusal for a window on another Space (or whose Space cannot be read) means the session is locked or its state unknown (the lock-screen opt-in does not apply there); if the error mentions `missing SkyLight symbols`, do not silently switch to an implicit fallback — re-verify the private SPI against the current macOS version. If an obscured Chromium page still has no effect, use a controlled page to distinguish renderer policy changes from coordinate/window-local mapping issues. If only `sky_key` fails: a lock refusal means the screen is locked or its state unknown (the lock-screen opt-in does not apply); "could not make the snapshot's window the key window" means another window of the app, such as a separate dialog, holds key status, or the record layout no longer works on this macOS version (a minimized window is refused earlier with its own message); a command chord that reports more than one matching menu item or an unreadable menu bar pressed nothing and is safe to retry after `get_app_state`.
5. If a Chromium, Electron or CEF window's tree has no web content: a result note saying the window is covered, minimized or on another Space means the app hid its page before the agent first read it; bring the window into view once and call `get_app_state` again, after which covering it keeps working for the rest of the session. A covered window that keeps rendering after its session ended either was pinned by a process that was killed, which the next app-runtime launch (or the next pin of a plain stdio server) restores, as does closing the window; or it was released while covered, which takes effect at its next real occlusion change, such as uncovering it or switching Desktop.
6. If you only want to verify the repo baseline, run the fixture + smoke suite directly rather than troubleshooting on a complex third-party app first.
7. When troubleshooting the Linux runtime, first confirm whether the target command is being run by the desktop user, then use `open-computer-use call list_apps` and `open-computer-use snapshot <app>` to distinguish a session/env issue from an AT-SPI tree/action issue. For Codex MCP, re-run `open-computer-use install-codex-mcp` and restart Codex, confirming the config is still `open-computer-use mcp`.
8. When a Windows snapshot returns the accessibility tree but no image, first confirm the window is visible, not minimized, not cloaked, inside the virtual screen, and not a degenerate tiny window; without an image, do not call coordinate click / drag and prefer `element_index`.

## Lock Screen / Stale-Target / Status Menu Troubleshooting

**Locked session:**
- Symptom: all tools (except `tools/list`) return "Session is locked" or "Lock state unknown".
- Diagnosis: `CGSessionCopyCurrentDictionary` returns nil when the user session is locked or unavailable; this fail-closed behavior is the **default**, intended design, not a bug.
- Fix (attended): unlock the current macOS user session and retry, or use an already-logged-in desktop session.
- Fix (unattended agent needing to keep working while the screen is locked): set `OPEN_COMPUTER_USE_ALLOW_LOCKED=1` to enable best-effort lock-screen passthrough. Once enabled, actions can still drive an accessible app via process-targeted delivery (AX / `postToPid`); however **window screenshots return an empty image** (`get_app_state` only returns the AX tree), so coordinate-only paths are unreliable — use `element_index`-targeted actions instead. The first time passthrough is used, stderr prints a one-time degradation notice. Disabled by default.

**Stale target (the target window has changed):**
- Symptom: an action tool returns "Computer Use target screen changed. Call get_app_state for this app before acting again."
- Cause: the target app's pid, window ID, bounds, or screenshot dimensions changed (beyond an 8pt tolerance) since the last `get_app_state` call.
- Fix: call `get_app_state` again to get a fresh snapshot, then perform the action.

**Status menu Restart unavailable:**
- Symptom: the status menu's "Restart" item shows as disabled in direct AppKit MCP mode.
- Cause: `ControlStatusMenuController` only enables Restart in app-agent mode; direct mode requires the host to relaunch it, which cannot be triggered from inside the MCP process.
- Fix: to restart in direct mode, manually restart the `open-computer-use mcp` process on the host side. Restart only works for app-agent sessions launched via the CLI.

## Background-Only Operation Guarantee

By default, all MCP tool operations target apps by PID using accessibility APIs and targeted CGEvents — no app activation (`NSRunningApplication.activate`) is ever called on the normal path.

- `globalPointerFallbacksEnabled()` returns `false` unless `OPEN_COMPUTER_USE_ALLOW_GLOBAL_POINTER_FALLBACKS=1` is set; the global pointer paths (`clickGlobally` / `scrollGlobally` / `dragGlobally`) are never invoked without this explicit opt-in.
- Keyboard events use `CGEvent.postToPid` with the target PID; the target app need not be frontmost. `type_text` never activates the target and acts only when a text-entry control (text field, text area, combo box, search or secure field, or web text entry) holds focus: it writes the text at the selection through accessibility when the selected text or the value and selection range are settable, and posts keys to the process otherwise and always for a password field; an `AXSelectedText` write is read back (with a short bounded re-check), and a write verified to have changed neither the value nor the selection, as Chromium's contenteditable does when it answers success and ignores the write, falls through to the checked `AXValue` splice when the value and selection range are settable and readable, and to keys only when that splice cannot be attempted (a value or selection that changed in the meantime means the write landed late, which is an error); the splice's value read-back and caret read-back get the same bounded re-check, because Chromium applies `AXValue` asynchronously too; both value read-backs also accept the written value without the field's own trailing line feed, which an empty Chromium editor reports as its value and drops once it holds text, and nothing else is normalized; and a value still at its old reading after it is an error ("the AXValue write has not shown up yet; it may still appear"), never keys, since the write may still land; otherwise, once an accessibility write was attempted, a refused or unverifiable write is an error and the text is never resent as keys. It fails for any other focus, even a settable one such as a slider or list, asking the caller to focus the field or use `set_value`.
- A background app's focus is read from the per-element `AXFocused` when its app-level `AXFocusedUIElement` is nil.
- Launching a non-running target uses `NSWorkspace.OpenConfiguration.activates = false`, and snapshot window recovery only unhides a hidden app; when no window can be read, the call fails instead of activating, raising, or unminimizing.
- `click` never raises a window or makes one main or focused. An `element_index` click whose target is a window itself is refused with `invalidArguments` under `click_method` `auto` or `accessibility`, before the cursor moves or anything is pressed, because a window has no press of its own and the click would land on whichever control sits inside it; click a control inside the window instead. The explicit `app_post`, `sky_click` and `global` methods and x/y clicks are unchanged. The only focus write after a click is `AXFocused = true` on a clicked text-entry control. After that write, a single primary click on a text-entry control that did not have focus before the click (password fields excepted) also sets `AXSelectedTextRange` to `{length, 0}` (UTF-16), so AppKit's select-all on focus does not make the next `type_text` replace the text; a field that already had focus keeps its selection, and a refused caret write leaves the click result standing. When `auto` presses a descendant on the target's behalf, it never picks a window title-bar button (`AXCloseButton`, `AXMinimizeButton`, `AXZoomButton`, `AXFullScreenButton`), a tab close button (identifier containing `_closeButton`, or description `Close tab`), or a control whose frame has zero width or height or lies outside the target's frame; clicking such a button by its own `element_index` still works. When the snapshot rebuild after an action finds no readable window, the error says the action was performed and the window may have closed, been re-tabbed, or left the stage, and points to `get_app_state`.
- `BackgroundOperationInvariantTests` fails when a new `.activate(` call appears in the kit outside the gated global-pointer path, when a raise, main-window or `AXFocused` write appears outside that path and the single text-field click focus write, and when `AXMainWindow`, `AXFocusedWindow` or `AXFrontmost` is written outside that path. Write calls are read to their closing parenthesis, so an attribute on a later line still counts.
- Mouse events use `AXUIElement` `performAction` or `CGEvent.postToPid` targeted to the app's PID; no front-most requirement exists.
- This guarantees MCP tools do not steal focus, move the user's hardware cursor, or interrupt the user's active workflow.

## Future Hardening Directions

- Add structured logging and failure-reason classification.
- Continue adding failure context for screenshot capture / AX traversal and regression samples on ordinary apps.
- Add ordinary-app regression samples, rather than only covering fixtures.

The default structure for CI/CD pipelines and release automation is documented consistently in `docs/CICD.md`.
