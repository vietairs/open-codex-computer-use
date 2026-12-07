# Pre-merge review, round 1: PR #48 (click chain safety, type_text write path)

Date: 2026-12-07. Reviewer: code-reviewer (`/ak-review-pr --fix`, round 1 of at most 2). No commit, no push, no posting, no network.
Worktree: `/Users/hvnguyen/Projects/open-codex-computer-use/.claude/worktrees/port-batch-1-click-text-safety`, branch `feat/port-batch-1-click-text-safety`, base `8b38b9f`, head `f06761c`. The working tree matches HEAD except the untracked plan directory.

## Verdict

No new Critical, High or Medium defect. This round changed no code (`fixed_count = 0`). Five new Low items are listed below and deferred. All earlier findings are accounted for. Every High in the earlier reviews is either fixed or deferred by an owner decision.

The PR is not ready to merge yet. The owner's manual merge gates are still open: M-U1, M-U3 and M-U6, plus the other smoke legs from plan criterion 8. They need a signed build. They are owner gates, not code defects.

Paths below are relative to `packages/OpenComputerUseKit/`. `S/` is `Sources/OpenComputerUseKit/` and `T/` is `Tests/OpenComputerUseKitTests/`.

## What this round checked that earlier reviews did not

- **Fields of the prepared drag release.** `preparedMouseRelease` (`S/InputSimulation.swift`) was compared with the real final mouse-up, field by field.
  - On the targeted path, both events use the same event source, click state 1, global point and the same `postToPid` delivery. Neither sets an event number or flags, because `applyDragMotionFields` with no delta and no number changes nothing.
  - On the global path, both use a nil source, click state 1, `flags = []` and the shared gesture event number.
  - The only difference is the timestamp override (earlier L1, below). A failed drag cannot leave the target holding the button because of a missing field.
- **Readers that bypass the redaction guard.**
  - `prefetchedOrLive(` has one caller, the guarded `attributeValue(of:attribute:prefetch:)` (`S/AccessibilitySnapshot.swift:1753`).
  - The live two-argument `attributeValue(of:attribute:)` is also called by `urlValue`, but only for `kAXURLAttribute`.
  - The loops that read by a variable attribute name read child arrays or placeholder strings only (`:1541`, `:1839`).
  - No AXValue or AXSelectedText read bypasses the secure check.
- **Live focus semantics.** The snapshot resolves focus the same way as `liveFocusedElement(pinned:)` (`S/AccessibilitySnapshot.swift:684-690`): app-level focus first, then the background fallback. So the single-call change re-reads the same source. It does not pick a different window's focus.
- **Upstream parity.**
  - `clickActionRan`, `clickAttributeWasSet` and `performClickActionSequence` have the same error buckets as `reports/upstream/pr-181.diff`.
  - `typedTextSpliceBase` gives the same base as upstream #130 in every case except the failed second read. That case is the intended fix of earlier finding L3.

## Findings

### Critical

None.

### High

None new. H1 from the earlier code review is still unfixed. It is deferred by owner decision (entry 7) to merge gate M-U1. See the accounting below.

### Medium

None new.

### Low (new, all deferred, no code change)

| # | Where | Finding | Decision |
|---|---|---|---|
| N1 | `S/TypedTextReplacement.swift:171` | The "real text below" check excludes only the known Lark placeholder. It does not exclude the placeholder-attribute strings it just read. Take an editor that (a) reports its placeholder as AXValue, (b) exposes the same placeholder as `AXPlaceholderValue`, and (c) also renders it as a child `AXStaticText`. For that editor, the placeholder counts as real text, so typed text is spliced into it, for example `XType a message`. The old `editableBaseValue` and upstream #130 behave the same way. No app with all three traits is known; Chromium reports `""` for an empty contenteditable. | Deferred: same as upstream and the old code, and unverified. If fixed later, exclude descendants equal to any placeholder that was read, and keep the known residual for a field whose real text equals its placeholder. |
| N2 | `S/ComputerUseService.swift:1182` | The `perform_secondary_action` "may have run" message names `rawAction`. For an AppKit custom action, that is the full multi-line descriptor (`Name:close tab\nTarget:0x...\nSelector:...`), so the error text spans several lines and holds a pointer value. | Deferred (cosmetic). If fixed, pass the requested `action` name. The wording comes from owner decision entry 7, which this does not change. |
| N3 | `S/ComputerUseService.swift:2336` | `typeTextFocus` still uses the throwing `isSettableForSetValue(AXValue)`. Upstream #130 moved to the non-throwing `isSettable`. If `AXUIElementIsAttributeSettable(AXValue)` returns an error, type_text throws before routing. That blocks the key route for a password field and the AXSelectedText-only route that this PR adds. | Deferred: the base already behaves this way (not a regression), and the error is rare on text controls. Candidate follow-up. |
| N4 | PR history | The PR is a single commit (`f06761c`). The plan's rollback section expects one commit per phase, so phase 2 cannot be reverted alone. | Note for the controller: state in the PR body that rollback reverts the whole PR, or split the commit before merge. |
| N5 | `docs/changes/feat-port-batch-1-click-text-safety.md`, `docs/histories/2026-12/20261207-2105-type-text-write-path.md` | Both docs name files under `plans/261207-port-batch-1-click-text-safety/` (`follow-ups.md`, `smoke/TextInputFixture.swift`). Those files are not in this PR. | Land the plan directory in the usual plans PR, so the references resolve. |

## Earlier findings: accounting

| Source | Finding | Status |
|---|---|---|
| code review | H1: a click followed by type_text can replace a field that AppKit selected in full | Deferred by owner decision, entry 7. M-U1 is a merge gate. The conditional fix is follow-up 1. Unfixed High, gated on the smoke. |
| code review | M1: wiring scans checked call sites only | Fixed earlier (`review-fixes-261207.md`). Re-verified: the body scans are present and pass. |
| code review | M2: fallback read cost | Fixed earlier (docs plus a count pin). Option (a), a single AXValue read, is deferred by owner decision, entry 7 (follow-up 2). |
| code review | L1: `postPreparedRelease` overrides the timestamp (`S/InputSimulation.swift:285`) | Deferred, carried forward. It is not in `follow-ups.md` yet. Same as upstream #173, and on the failure path only. This round confirmed that every other field matches the real release. |
| code review | L2: an AX `AXEnabled` read before every element click | Accepted: latency only, same as upstream #182. Belongs in the PR body. |
| code review | L3: the splice base became `""` when the second read failed | Fixed earlier, owner decision entry 7 (`owner-fixes-261207.md`). Re-verified in source. |
| code review | L4: the disabled check runs before the action name is validated | Deferred (cosmetic); recommend accepting. Not in `follow-ups.md`. |
| code review | L5: a password field loses its `string` value-type trait | Accepted as a side effect of the redaction. Not in `follow-ups.md`. |
| code review | L6: test nits (press-failure test, lone surrogate, allowlist key) | Deferred; recommend accepting. Not in `follow-ups.md`. |
| security | M: perform_secondary_action could repeat an action | Fixed earlier, owner decision entry 7. Re-verified: `checkSecondaryActionResult` runs once, right after the single send, with no retry. |
| security | M: the AXValue splice rewrites the whole value in rich-text controls | Owner decision entry 5 (Q2: no append, follow upstream). Gated by M-U3 and M-U6. |
| security | L: password detection fails open; an undetected secure field could be wiped | Deferred by owner decision, entry 7 (follow-up 3). |
| security | L: focus is not re-checked while keys are posted | Follow-up 6. |
| security | L: `invalidUIElement` counts as "ran nothing" | Follow-up 4 (smoke first). |
| security | L/INFO: x/y clicks have no disabled check | Follow-up 5. |
| security | INFO: the release lands at the last delivered point | Accepted (the trade-off is needed). |

## Commands and exit codes

SwiftPM ran from `packages/OpenComputerUseKit` with the Bash sandbox off, per the owner rule. Each unsandboxed call ran only the SwiftPM command, with output redirected to a scratch log. Every other command ran inside the sandbox.

| Command | Exit | Result |
|---|---|---|
| `swift build` | 0 | `Build complete!` (incremental; no `warning:` lines) |
| `swift test` (full) | 0 | 1089 tests executed, 5 skipped, 0 failures (118.9 s). Same count as `owner-fixes-verify-261207.md`. |
| `git diff --check 8b38b9f..HEAD` | 0 | clean |
| forbidden-symbol `rg` over `packages apps scripts` | 1 | no match (pass) |
| CJK check on lines added under `packages docs` | 1 | no match (pass) |
| plan IDs or finding codes in lines added under `packages` | n/a | no match |
| `bash scripts/check-docs.sh` | 0 | pass |
| `git diff --stat` on README, plugins, package.json, go.mod, ToolDefinitions, version file | 0 | no change |

Not verified: plan criterion 1 ("no new warnings in the touched files"). The build was incremental, so warnings in files that were already compiled were not printed again. A clean build would settle it. This round deleted nothing, so it did not run one.

## Required deletions

None.

## Reply text

Round-1 pre-merge review found no new Critical, High or Medium defect, so this round changed no code. `swift build` exits 0. The full `swift test` exits 0: 1089 tests, 5 skipped, 0 failures.

This round also checked three things the earlier reviews did not:

- The prepared drag release carries the same event fields as the real mouse-up.
- No snapshot reader of a value or selected text bypasses the password check.
- The live focus read for single type_text calls uses the same source as the snapshot.

Five low items are noted for later. The splice can treat a placeholder rendered as child text as real text (same as upstream). The secondary-action error can name a multi-line AppKit action descriptor. `type_text` still throws when the settable check on AXValue errors. The PR is one commit, so phase 2 cannot be reverted alone. Two docs point to plan files that are not in this PR.

Merge still waits on the owner's hand-run smoke gates on a signed build: M-U1 (click, then type, on an AppKit field holding text), M-U3 (Lark/Feishu clicks) and M-U6 (Lark/Feishu type_text). Earlier review items are fixed or deferred by owner decision.

## Unresolved questions

1. Should the earlier Lows that were never filed (L1 timestamp override, L4, L5, L6) and this round's N1 to N3 be added to `follow-ups.md`? Recommended: yes, add L1, N2 and N3 as one-line items, and drop L4, L5 and L6 as accepted.
2. Should the commit be split into the two phase commits before merge, so phase 2 can be reverted alone? Recommended: no. Instead, state in the PR body that rollback reverts the whole PR.
