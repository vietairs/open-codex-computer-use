# Independent test: text write path (phase 2)

Tester re-ran everything; cook-1b.md was not relied on. No code or test edits were needed, so nothing was added to implementation-notes.md.

## Commands and results

All run from the worktree root; SwiftPM with the sandbox off per owner build rule.

| Command | Exit | Result |
|---|---|---|
| `swift build` | 0 | Build complete |
| `swift test --filter "TypeTextDeliveryTests\|SecureTextFieldTests\|SecureSnapshotRedactionTests\|TypedTextReplacementTests\|TypedTextWriteSequenceTests\|ActionSafetyWiringTests"` | 0 | 58 tests, 0 failures |
| `swift test --filter "TreeRenderReadCostTests\|AXAttributePrefetchTests\|BackgroundOperationInvariantTests\|BatchActionRunnerTests\|BackgroundFocusResolutionTests\|ClickTextEntryFocusTests\|LocalChannelGuidanceTests"` | 0 | 112 tests, 0 failures |
| `swift test` (full) | 0 | 1075 tests, 5 skipped, 0 failures. The 5 skips are pre-existing live tests (`XCTSkip` in SkyKeyboardLive, CrossSpaceLive, SkyClickLive, OcclusionKeepAliveLive, OpenComputerUseKitTests); none added by the diff. |
| `bash scripts/check-docs.sh` | 0 | passed |
| rg forbidden symbols (`requireUsableComputerUseSession`, `LockedUse`, `AgentDisplay`, `TargetedQuery`, `AXSnapshotReadCache`, `ElementIdentity`) over packages apps scripts | rg 1 (no match) | empty |
| rg removed names in `Sources` (`typeTextBySettingFocusedValueIfAvailable`, `typingTargetElement`, `focusedElement(pid:`, `requireCurrentTextFocus`, `pauseBeforeReadBack(n)`, `canTypeTextUsingKeyboardFallback`) | rg 1 (no match) | empty |
| CJK in `git diff 8b38b9f -- packages docs` added lines | rg 1 (no match) | empty |
| CJK in the 6 new source/test files and the history entry | rg 1 (no match) | empty |
| rg for plan IDs / phase numbers / finding codes / PR numbers / "upstream" in new and changed Sources and the new/changed tests | rg 1 (no match) | empty |

## Per-criterion

| Criterion | Result | Evidence |
|---|---|---|
| Secure field (role or subrole) routes to `.postKeysToProcess`, no `setValue` call | pass | `typeTextRoute` checks `focus.isSecure` first; `TypeTextDeliveryTests` secure by subrole and by role green |
| `isSecureTextElement` truth table, `isSecretTextAttribute` only AXValue/AXSelectedText | pass | `SecureTextFieldTests` 6 tests green; source matches Signature |
| Snapshot never renders secure value/selected text, batched and fallback | pass | guard in `attributeValue(of:attribute:prefetch:)` before `prefetchedOrLive`; `SecureSnapshotRedactionTests` green; `TreeRenderReadCostTests` unchanged and green (golden, 468 pin) |
| `copySelectedText` single batched read, no extra round trip; fallback +2 pinned | pass | `selectedTextAttributes` added; tests green |
| `textWalkAttributes` gains AXSubrole; `renderAttributes` untouched | pass | diff of `AccessibilityAttributePrefetch.swift`; `AXAttributePrefetchTests` green |
| `typedTextReplacement` UTF-16 semantics, differential vs reference, 100k timed | pass | `TypedTextReplacementTests` 4 tests green; implementation matches spec |
| Write sequence cases a to n (order, errors, no-resend, log booleans only) | pass | source read against spec steps 1-9; `TypedTextWriteSequenceTests` 14 tests green |
| Single `type_text` reads focus live; `typingTargetElement` and old append write removed | pass | `typeText(app:)` uses `liveFocusedElement(pinned:)`; wiring tests green; rg removed-names empty |
| Last `case .failure ... .cannotComplete` list removed | pass | wiring test green |
| Value-reader allowlist pinned | pass | `testSecretTextAttributeReadersStayOnTheAllowlist` green |
| Live-focus tests removed from `BatchActionRunnerTests` (Live focus section only), `makePinnedSnapshot` kept | pass | diff is 44 deletions; helper still used at line 432 |
| Boundaries respected (`TreeRenderReadCostTests`, `AXAttributePrefetchTests`, `BackgroundOperationInvariantTests`, `ToolDefinitions`, `setValue`, `stringValue` untouched) | pass | `git status` shows none modified |
| `BackgroundOperationInvariantTests` green | pass | in the 112-test run |
| Docs: history entry exists, English, covers fix, redaction, insert, no-resend, live focus cost, dropped append, known limits | pass | `docs/histories/2026-12/20261207-2105-type-text-write-path.md` |
| `docs/ARCHITECTURE.md` line 90 rewritten (selection write, secure keys, live focus for single calls and batch, snapshot redaction) | pass | diff read. Hunks at lines 82, 85, 92 are phase 1 click/drag/secondary-action edits, not phase 2. |
| `phase-02-red-run.md` labels each new test | pass | present, two-pass, with deviations logged |
| Port rules: no upstream-only symbols, no CJK, no plan IDs, no README/plugin/npm/go.mod/version hunks | pass | rg checks above; `git status` shows none of those files |
| Smoke legs M-U1, M-U2, M-U5, M-U6 | not run | hand-run on a signed build; M-U6 (Lark/Feishu) and M-U3 stay owner merge gates. Fixture and calls files exist in `smoke/`. The history entry marks results as not run yet. |

## Observations (no action taken)

- Differential check's "lone high surrogate" is U+FFFD, not a real lone surrogate (Swift String cannot hold one); logged by cook already. Not a defect.
- The `spliceBase` closure comment in `ComputerUseService.typeTextUsingAccessibility` ("never splice a range into descendant text that differs...") is slightly loose but behaviour matches the spec body.

## Required deletions

None from this run (earlier phase 1 notes list superseded M-B3 calls files).

## Unresolved questions

- Smoke results (M-U1 click-then-type selection behaviour, M-U6 Lark/Feishu) must still be recorded in the history entry and the PR body before merge.
