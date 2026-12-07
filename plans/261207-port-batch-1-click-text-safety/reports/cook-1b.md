# Cook report: text write path

The phase is implemented. The build passes, and every Acceptance command passes. The full suite passes with exit 0. The hand-run smoke legs M-U1, M-U2, M-U5 and M-U6 have not been run. They are the owner's merge gate, and M-U6 is binding under owner answer Q2.

## Changes per file

Sources (`packages/OpenComputerUseKit/Sources/OpenComputerUseKit/`):

- `SecureTextField.swift` (new, 23 lines). It holds `isSecureTextElement(role:subrole:)` and `isSecretTextAttribute(_:)`.
  - An element is secure when its role is the literal `"AXSecureTextField"` or its subrole is `kAXSecureTextFieldSubrole`.
  - The doc comment explains the password wipe and the fail-open limit.
- `TypedTextReplacement.swift` (new, 131 lines). It holds three pure pieces:
  - `typedTextReplacement`, a UTF-16 splice that returns nil for a range that is out of bounds or splits a surrogate pair;
  - `TypedTextWriteBindings`;
  - `writeTypedTextThroughAccessibility`, which runs the 9-step sequence from the phase file.
  
  The file makes no AX calls. Every error message ends in "Read the current text before retrying." or "Read the app state and try again.", and no message includes the value or the typed text.
- `TypeTextDelivery.swift`.
  - `TypeTextFocus` gained `isSelectedTextSettable` and `isSecure`. Both default to false, so the old memberwise inits still compile.
  - `makeTypeTextFocus` gained `isSelectedTextSettable:`, with default false, and sets `isSecure`.
  - `typeTextRoute` now sends a secure focus to `.postKeysToProcess`. A settable selected text alone is now enough for `.setFocusedValue`.
  - The doc comments now state the no-resend rule.
- `AccessibilitySnapshot.swift`.
  - `attributeValue(of:attribute:prefetch:)` returns nil for a secret attribute on a secure element. It reads role and subrole through the same prefetch.
  - `copySelectedText` is now internal. It reads role, subrole and `AXSelectedText` in one batch read (`AXAttributePrefetch.fetch`).
- `AccessibilityAttributePrefetch.swift`. `textWalkAttributes` now also requests `kAXSubroleAttribute`. A new list, `selectedTextAttributes`, holds the attributes for `copySelectedText`. `renderAttributes` is unchanged.
- `ComputerUseService.swift`.
  - Deleted the free function `typingTargetElement` and `typeTextBySettingFocusedValueIfAvailable`. The deleted function held the last switch that listed `.failure` with `.cannotComplete`.
  - `typeText(app:text:keyMethod:context:)` now reads `liveFocusedElement(pinned: snapshot)` for single calls as well as batch steps. Its `setValue` closure calls the new `typeTextUsingAccessibility`.
  - `typeTextFocus(of:)` now passes `isSelectedTextSettable`.
  - New private `selectedRange(of:)`.
  - New private `typeTextUsingAccessibility(_:on:focus:snapshot:)`. It binds the sequence to `isSettable`, `stringValue`, `selectedRange`, the placeholder-aware `spliceBase`, a live focus check through `CFEqual`, three `AXUIElementSetAttributeValue` writes, and a debug log gated by `inputFallbackDebugEnabled`.

Tests (`packages/OpenComputerUseKit/Tests/OpenComputerUseKitTests/`):

- `TypeTextDeliveryTests.swift`. 4 tests added:
  - a secure field by subrole;
  - a secure field by role;
  - a route that needs only a settable selected text;
  - the no-resend throw pin.
  
  One test was renamed to `testSettableTextFieldFallsBackToKeysOnlyWhenNoWriteWasAttempted`. It and `testRefusedValueWriteOnTextControlFallsBackToProcessKeys` gained the "no write was attempted" comment.
- `SecureTextFieldTests.swift` (new, 6 tests). It covers the truth table, the fail-open case named in its test name, and the attribute set.
- `SecureSnapshotRedactionTests.swift` (new, 6 tests).
  - Render, batched and fallback: `visible-text` is shown and `hunter2` never is.
  - Batched: the secure field costs the same calls as the plain field.
  - `copySelectedText`, batched: the call log is `[.multiple: 1]` for secure and plain fields.
  - `copySelectedText`, fallback: no single `AXSelectedText` read is made for a secure field.
  - The accepted +2 single reads for a plain field in fallback mode are pinned as a named expectation.
- `TypedTextReplacementTests.swift` (new, 4 tests). It has the upstream rows in English only, the invalid-range loop, the seeded differential check (500 strings, every range from -1 to n+1), and the timed check on 100,000 units.
- `TypedTextWriteSequenceTests.swift` (new, 14 tests). They cover cases a to n. Case e pins the exact order of reads and writes.
- `ActionSafetyWiringTests.swift` (5 scans added, the 6 phase 1 scans unchanged):
  - the removed names are absent;
  - the `typeText` body reads focus live and writes through the checked sequence;
  - no switch lists `.failure` with `.cannotComplete`;
  - the accessor carries the guard, and the unguarded single read has exactly two sites: the accessor and `urlValue`, which only reads the URL attribute;
  - the allowlist of value and selected-text sites, 14 `file:function` entries.
- `BatchActionRunnerTests.swift`. The Live focus section (2 tests and its MARK) was removed. `makePinnedSnapshot` is still used, so it was kept.

Docs and plan:

- `docs/ARCHITECTURE.md`: line 90 only. It now describes the new write rules, the no-resend rule, password fields and redaction, and live focus for single calls and batch steps.
- `docs/histories/2026-12/20261207-2105-type-text-write-path.md` (new, created with `scripts/new-history.sh`).
- `plans/.../smoke/TextInputFixture.swift`. It re-implements the upstream fixture in English and adds the password field, the `exposeSecureValue` option and a window-level key-down count. The leg instructions are in its header comment.
- Five call files: `m-u1-click-then-type`, `m-u1-click-accessibility-then-type`, `m-u2-type-into-view`, `m-u5-secure-field` and `m-u6-electron-type`. The fixture passes `swiftc -typecheck`, with only deprecation warnings for the legacy accessibility overrides, which upstream also uses.
- `reports/phase-02-red-run.md` and `implementation-notes.md` (entries appended).

## Commands and exit codes

All runs were made from the worktree root. The Bash sandbox was off for SwiftPM only.

| Command | Exit | Result |
|---|---|---|
| `swift test --filter "TypeTextDeliveryTests\|SecureSnapshotRedactionTests\|ActionSafetyWiringTests\|BatchActionRunnerTests"` (red, pass A) | 1 | 81 tests, 18 failures (see the red-run report) |
| `swift build --build-tests` (red, pass B) | 1 | cannot find `isSecureTextElement` / `isSecretTextAttribute` |
| `swift build` | 0 | Build complete. The only warning is an existing one in `SoftwareCursorGlyphRenderer.swift` |
| `swift test --filter "TypeTextDeliveryTests\|SecureTextFieldTests\|SecureSnapshotRedactionTests\|TypedTextReplacementTests\|TypedTextWriteSequenceTests\|ActionSafetyWiringTests"` | 0 | 58 tests, 0 failures |
| `swift test --filter "TreeRenderReadCostTests\|AXAttributePrefetchTests\|BackgroundOperationInvariantTests\|BatchActionRunnerTests\|BackgroundFocusResolutionTests\|ClickTextEntryFocusTests\|LocalChannelGuidanceTests"` | 0 | 112 tests, 0 failures. The golden text and the 468 round-trip count are unchanged |
| `swift test` (after the last source edit) | 0 | 1075 tests, 5 skipped, 0 failures, no new warnings |
| `bash scripts/check-docs.sh` | 0 | passed |
| forbidden-symbol `rg` over packages, apps and scripts | 1 | no match (the required empty output) |
| removed-names `rg` over Sources | 1 | no match |
| `git diff 8b38b9f -- packages docs \| rg` for added CJK lines | 1 | no match |
| CJK `rg` on the new files, the history entry and `smoke/` | 1 | no match |
| `swiftc -module-cache-path "$TMPDIR/clang-mc" -typecheck TextInputFixture.swift` | 0 | deprecation warnings only |

## Deviations and edge cases

All of these are logged in `implementation-notes.md`.

- **Staged red run.** The red run had two passes, because one compile-red file stops the test target. Compile red again listed only the first failing file, `SecureTextFieldTests.swift`.
- **Equal-calls test was already green.** The phase file labels it true red, but it passed on the unfixed code. It is recorded as a regression pin.
- **Wording of the focus check after the write.** It says "focus changed after writing; caret was not moved. Read the current text before retrying." Upstream reuses the "before input / read the app state" text there. The text may already be in the field at that point, so the message must not invite a retry.
- **Debug log.** The log always carries the four booleans, as upstream does. The `AXValue` failure message names `AXValue` literally.
- **Lone surrogate input.** The "lone high surrogate" generator input decodes to U+FFFD, so the differential check never saw a real lone surrogate. Both implementations agreed on every input.
- **Smoke instructions location.** The smoke instructions are in the fixture header, not in `smoke/README.md`, because that README is a phase 1 file outside this phase's Boundaries.
- **`secretReads` not ported.** Upstream's `secretReads` assertion is not ported, as the phase file says. The fixture adds a `keyEvents` count instead, so M-U2 can prove that a refused write sent no keys.
- **`accessibilityLabels` stays unguarded.** `ComputerUseService.accessibilityLabels` reads AXValue through the unguarded service `stringValue`, which matches the plan's decision table. It is on the allowlist.
- **Phase file not updated.** I did not edit the phase file's status, because the phase file is not in Boundaries.

- **Allowlist scan label.** The allowlist scan was true red, not a regression pin as the phase file expected.
- **Post-write errors cannot trigger a resend.** I checked that the `.stateUnavailable` errors thrown after a write cannot lead to a resend. Every `ComputerUseError` is a tool error. The only special handling of `.stateUnavailable` matches the no-window prefix, which these messages never use.
- **Extra focus probes.** The focus re-checks in the write sequence add up to two more live focus probes on the value path, so a background-app call can make three in all. This is recorded in the history entry.

Required deletions: none. A copy of the pass A log that I wrote under `reports/` by mistake was moved to the session scratchpad, not deleted.

Status: DONE_WITH_CONCERNS
Summary: The text write path is implemented. The build, every Acceptance command and the full suite (1075 tests, 0 failures) pass with exit 0.
Concerns/Blockers:
- The smoke legs M-U1, M-U2, M-U5 and M-U6 have not been run. M-U6 is the binding merge gate for Q2.
- The risk that AppKit selects all text when a click focuses a field (U4) stays open until M-U1 is run.
- On a background app, single `type_text` calls can now make up to three live focus probes.
