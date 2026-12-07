# Click chain safety: hand-run smoke kit

The owner runs these legs on a signed build that has Accessibility access. They are a gate before merge. Record each result (pass or fail, the error text, the state-file values) in `../reports/phase-01-smoke-results.md`.

## Placeholders

The `*.calls.json` files hold placeholder element indices such as `SLOW_INDEX`, `FAST_INDEX`, `BUTTON_INDEX` and `SLIDER_INDEX`. Before each leg, run its first `get_app_state` call on its own, find the row in the tree, and replace the placeholder with that index (a string, for example `"4"`). The fixtures are small and their trees are stable, so an index stays valid between runs of the same fixture build. In `m-u7-drag.calls.json`, replace `FROM_X`, `FROM_Y`, `TO_X` and `TO_Y` with numbers (not strings) taken from the screenshot of the first call.

Every leg runs as:

```sh
open-computer-use call --calls-file <leg>.calls.json --sleep 0.5
```

## Build the fixtures

```sh
tmp="$(mktemp -d)"
swiftc -o "$tmp/SlowClickFixture" SlowClickFixture.swift
swiftc -o "$tmp/DisabledControlFixture" DisabledControlFixture.swift
```

## M-B1: baseline on the unported build (8b38b9f), run first

```sh
"$tmp/SlowClickFixture" "$tmp/slow-state.json" 2 &
open-computer-use call --calls-file m-b1-baseline-slow-click.calls.json --sleep 0.5
cat "$tmp/slow-state.json"
```

These legs use the default click method (`auto`), the path users hit. Expected on 8b38b9f: `"slow"` is greater than 1 after one click (the slow button answers `cannotComplete` and the old chain tries again). If it is 1, quit the fixture, raise the second argument (seconds the handler sleeps, for example `4`, then `6`) until it reproduces, and record the value used. Use the same value for M-B2.

## M-B2: slow and fast clicks on the ported build

Restart the fixture so the counts start at 0.

```sh
"$tmp/SlowClickFixture" "$tmp/slow-state.json" <seconds from M-B1> &
open-computer-use call --calls-file m-b2-slow-click.calls.json --sleep 0.5
cat "$tmp/slow-state.json"
open-computer-use call --calls-file m-b2-fast-click.calls.json --sleep 0.5
cat "$tmp/slow-state.json"
```

Expected:

- After the slow click: `"slow": 1`, and the click result is an error that contains `may have run` and `get_app_state`.
- After the fast leg: `"fast": 3` (one single click, then `click_count: 2` adds 2). Neither fast click is an error.

## M-B3: disabled controls are refused, and the read is live

The whole leg is one calls file, because a separate `open-computer-use call` may start with no cached snapshot; the tool then reads a fresh one (`currentSnapshot` falls back to a refresh), which would hide whether the enabled state is read live. Do not write a `command` file during this leg: the fixture applies a command file over the delayed buttons.

Placeholders: `BUTTON_INDEX` ("Disabled target"), `SLIDER_INDEX` (the slider, identifier `disabled-slider`), `ENABLE_LATER_INDEX` ("Enable in 1.5 s") and `DISABLE_LATER_INDEX` ("Disable in 1.5 s").

```sh
mkdir -p "$tmp/disabled"
"$tmp/DisabledControlFixture" "$tmp/disabled" &
open-computer-use call --calls-file m-b3-disabled-live-read.calls.json --sleep 3
cat "$tmp/disabled/state.json"
```

Expected, call by call:

1. `get_app_state`: the target button and the slider are shown disabled.
2. to 4. The `accessibility` click, the `sky_click` click and `perform_secondary_action Increment` each return an error containing `is disabled`. The state stays `"clicks": 0, "value": 20`.
5. "Enable in 1.5 s" is pressed. Its read-back runs before the delay ends, so the tool's snapshot still shows the controls disabled. The controls become enabled during the 3 s pause.
6. and 7. The click and the Increment succeed: `"clicks": 1` and `"value"` greater than 20. The snapshot said disabled, so this proves the enabled state is read live.
8. "Disable in 1.5 s" is pressed. The read-back still sees the controls enabled.
9. and 10. The click and the Increment are refused with `is disabled`, and `clicks` and `value` do not change from step 7. The snapshot said enabled, so this proves the converse.

If step 5's read-back is slower than 1.5 s on this machine (step 6 then proves nothing), raise the delay in `scheduleEnable` / `scheduleDisable` and the `--sleep` value together, and record the values used.

`m-b3-disabled-refused.calls.json`, `m-b3-after-enable.calls.json` and `m-b3-after-disable.calls.json` are superseded by the file above. Do not use them.

## M-U3: Electron clicks still work (merge gate)

In Lark/Feishu (or another Electron app; change `"app"` in the file), pick one ordinary button and one conversation row in the sidebar (the row path that presses a containing web row).

```sh
open-computer-use call --calls-file m-u3-electron-clicks.calls.json --sleep 0.5
```

Expected: both clicks succeed and have their normal effect (the button acts once; the conversation opens). Record any error containing `may have run` or `is disabled`: that is a regression of this change.

## M-U4: AppKit table clicks

In Finder list view (or Mail), pick a button inside a row and a dimmed label in a row.

```sh
open-computer-use call --calls-file m-u4-appkit-table-clicks.calls.json --sleep 0.5
```

Expected: both clicks work as they did before the port. Record any `may have run` or `is disabled` error on a click that should work.

## M-U7: drags still register

Pick a drag that has a visible effect, for example a text selection in TextEdit.

```sh
open-computer-use call --calls-file m-u7-drag.calls.json --sleep 0.5
OPEN_COMPUTER_USE_ALLOW_GLOBAL_POINTER_FALLBACKS=1 open-computer-use call --calls-file m-u7-drag.calls.json --sleep 0.5
```

For the second run on macOS 26, a window move (drag the title bar) is the better check. Expected: both drags register as before, and the mouse button is not left held afterwards.

## Clean up

Quit both fixtures (`kill %1 %2` or close their windows) and remove `$tmp` when done.
