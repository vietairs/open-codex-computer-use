## [2026-12-07 21:05] | Task: Stop type_text from wiping passwords and resending text, insert at the caret, keep secure values out of snapshots

### 🤖 Execution Context
* **Agent ID**: `fullstack-developer`
* **Base Model**: `Claude Opus 5.5`
* **Runtime**: `local macOS repository workspace`

### 📥 User Query
> Re-implement upstream PRs #164 and #130 (the type_text write path and secure-field redaction) against the fork, without the upstream-only session, Locked Use and read-cache code.

### 🛠 Changes Overview
**Scope:** `OpenComputerUseKit` (`SecureTextField` (new), `TypedTextReplacement` (new), `TypeTextDelivery`, `AccessibilitySnapshot`, `AccessibilityAttributePrefetch`, `ComputerUseService`) and its tests.

**Key Actions:**
- **Password wipe fixed**: a focused password field (role `AXSecureTextField` or subrole `AXSecureTextField`) always gets keys posted to the app's process. AppKit answers `""` for its value, and the old write of "current value + text" replaced the whole password with the typed text.
- **Snapshot redaction**: the snapshot accessor that every `AXValue` / `AXSelectedText` read goes through returns nothing for a secure element, classified by role or subrole. The batched per-node read still carries `AXValue`; the accessor drops it after the check, and role and subrole ride in the same batch (the text-walk batch gained `AXSubrole`; the focused selection is now read in one batch of role, subrole and selected text), so the batched path makes no extra round trip. When the batch call fails, the check costs two extra single reads (role and subrole) per value read. The renderer reads `AXValue` more than once per node, so a rendered node pays 4 extra single reads, and a settable node without a value pays 6 (`SecureSnapshotRedactionTests.testFallbackRenderReadCostPerNodeIsPinned` pins the counts). On a slow app each of these reads can wait out the accessibility messaging timeout.
- **Insert, not append**: when `AXSelectedText` is settable, the text is written there, which replaces the selection and keeps the caret and rich text. The value and selection are read first (unreadable: keys instead) and the value is read back after the write, re-checked a few times over about 160 ms; a value and selection exactly as before mean the app ignored the write, so keys are posted once focus is confirmed still on the field (focus that moved throws), and any other unexpected result throws. Otherwise the text is spliced into `AXValue` at the selection (UTF-16 ranges, never splitting a surrogate pair), the value is read back, and the caret is moved to the end of the inserted text and read back.
- **No resend**: the accessibility path returns "not written" only when nothing was written: it attempted no write, or an `AXSelectedText` write was read back and changed neither the value nor the selection; then the text goes as keys. Once a write was attempted, any refusal (including `failure` and `cannotComplete`), a value that changed before or after the write, a focus change, or a caret that cannot be restored throws an error ending in "Read the current text before retrying." or "Read the app state and try again.", and nothing is typed a second time.
- **Live focus for single calls**: a single `type_text` call now reads the focus live (`liveFocusedElement(pinned:)`), as a batch step already did, because a key sent since the last state (one that opened a sheet, for example) may have moved it. This reverses the earlier rule that a single call keeps the focus its snapshot recorded. On a background app, the live read can cost about 12 to 20 accessibility calls in the worst case (the app-level read plus one `AXFocused` probe per text-entry element). The write sequence re-checks the focus with the same live read before each write (once on the selected-text path, twice on the value path), so a background-app call on the value path can make up to three such probes. It also changes the focus that the `sky_key` text gate checks, which is intended.
- **Dropped append**: when the selection range is unavailable or not settable, the old "editable base value + text" `AXValue` write is gone. The text goes as pid-posted keys instead.
- **Splice base from the first read** (review follow-up): whether the field shows only a placeholder is now decided from the value the selection was read against (`typedTextSpliceBase` in `TypedTextReplacement.swift`), never from a second `AXValue` read. The old helper re-read the value, and a failed re-read counted as an empty field, so typing `X` with the caret at the start of `hello world` could write just `X` over the whole field. Now a value read that fails before the write throws "type_text text or selection changed before input. Read the app state and try again." and nothing is written. The placeholder attributes are read only for a non-blank value, and the static text under the field only when the value matches a placeholder; real text there keeps the value.

### 🧠 Design Intent (Why)
A failed or timed-out accessibility write may already have changed the control, so falling back to keys after it could type the text twice. The write therefore checks everything that can fail without writing first, and after the first write it only throws.

Upstream credit: upstream #164 and #130. The fork keeps its own live-focus fallback (an `AXFocused` probe, because a background app has no app-level focus) instead of upstream's app-level focus read, which is nil for background apps.

Known limits:
- When neither role nor subrole can be read, a field is not treated as secure (fail open).
- A custom secure field that exposes its text in a descendant static text still shows that text.
- An `AXSelectedText` write that the app accepts but ignores used to be reported as success with no read-back. M-U6 on a signed build showed it: Chromium's contenteditable (Claude desktop's prompt box) answered `.success` and inserted nothing, where the released build's posted keys worked. Fixed on this branch with the read-back above. Residual risk: an app that applies the write later than the re-check window gets the text again as keys.
- Pid-posted keys may not reach a secure field in a background app.
- Electron rich-text inputs (Lark/Feishu) lose the append path; whether `type_text` lands there is a manual merge gate (M-U6).
- A field whose real text equals its placeholder attribute, with no static text below it, still counts as empty, so typed text replaces it.
- After `click` on a background text field, the click's `AXFocused` write may make AppKit select the whole value. `type_text` then replaces that selection, so a field holding `hello` can end up holding only the typed text, where the old append left `helloX`. The first M-U1 run on a signed build showed exactly this. Fixed on this branch: after the click's focus write, a single primary click on a non-password field that was not focused before the click moves the caret to the end of the value (`AXSelectedTextRange` = `{length, 0}`, UTF-16). M-U1 must run again on a new signed build.

Manual smoke results (fixture `plans/261207-port-batch-1-click-text-safety/smoke/TextInputFixture.swift`; M-U1, M-U3 and M-U6 are merge gates): first run before the caret fix, M-U1 failed (`click` then `type_text X` on `hello` left `X`, for the default click and for `click_method: accessibility`; the released build left `helloX`). M-U3 was inconclusive and M-U6 not run. All three run again after the fix.

### 📁 Files Modified
- `packages/OpenComputerUseKit/Sources/OpenComputerUseKit/SecureTextField.swift`
- `packages/OpenComputerUseKit/Sources/OpenComputerUseKit/TypedTextReplacement.swift`
- `packages/OpenComputerUseKit/Sources/OpenComputerUseKit/TypeTextDelivery.swift`
- `packages/OpenComputerUseKit/Sources/OpenComputerUseKit/AccessibilitySnapshot.swift`
- `packages/OpenComputerUseKit/Sources/OpenComputerUseKit/AccessibilityAttributePrefetch.swift`
- `packages/OpenComputerUseKit/Sources/OpenComputerUseKit/ComputerUseService.swift`
- `packages/OpenComputerUseKit/Sources/OpenComputerUseKit/ClickTextEntryFocus.swift`
- `packages/OpenComputerUseKit/Tests/OpenComputerUseKitTests/ClickTextEntryFocusTests.swift`
- `packages/OpenComputerUseKit/Tests/OpenComputerUseKitTests/SecureTextFieldTests.swift`
- `packages/OpenComputerUseKit/Tests/OpenComputerUseKitTests/SecureSnapshotRedactionTests.swift`
- `packages/OpenComputerUseKit/Tests/OpenComputerUseKitTests/TypedTextReplacementTests.swift`
- `packages/OpenComputerUseKit/Tests/OpenComputerUseKitTests/TypedTextWriteSequenceTests.swift`
- `packages/OpenComputerUseKit/Tests/OpenComputerUseKitTests/TypeTextDeliveryTests.swift`
- `packages/OpenComputerUseKit/Tests/OpenComputerUseKitTests/ActionSafetyWiringTests.swift`
- `packages/OpenComputerUseKit/Tests/OpenComputerUseKitTests/BatchActionRunnerTests.swift`
- `docs/ARCHITECTURE.md`
- `docs/RELIABILITY.md`
- `docs/SECURITY.md`
