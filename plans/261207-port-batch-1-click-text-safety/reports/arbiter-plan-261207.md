# Arbiter review: port batch 1 plan

Date: 2026-12-07. Reviewer: kongming (opus, effort xhigh). This is a same-family fallback (opus), not a cross-model arbiter. The run has no second model family wired in (auto-decisions entry 4).

## Verdict: APPROVE_WITH_CHANGES

Full findings are in the arbiter's StructuredOutput summary. This file is short because the disk was nearly full when it was written (ENOSPC).

Required changes:
- C1: Drop `pauseBeforeReadBack` from the phase 2 removed-names rg. It is fork code (S/ComputerUseService.swift:1224, 1344, 1665). Use `pauseBeforeReadBack\([0-9.]+\)` instead.
- C2: Change the click error wording from "may have acted" to "may have run" everywhere (owner Q1, skyMenuPressNote wording).
- C3: Q1/Q2 are binding owner answers (auto-decisions entry 5). Criterion 8 names M-U3 and M-U6 (Lark/Feishu) as merge gates.
- C4: `copySelectedText` reads role, subrole and AXSelectedText in one `AXAttributePrefetch.fetch` (new `selectedTextAttributes`). This adds no round trip (owner decision 4). Test: `calls == [.multiple: 1]` in batched mode, and no `.single(AXSelectedText)` on secure nodes in fallback mode. The fallback-mode +2 reads per AXValue read is an explicit deviation.
- C5: The `dragGlobally` 0.05 s threshold sleep runs once, after mouse-down, not inside the per-step `post` closure.
- C6: The ARCHITECTURE.md:90 edit also rewrites "a batch step re-reads AXFocused live" (single calls read live too).
- C7: For M-U5, the fixture focuses the secure field with the caret at the end, not through `click` (select-all, U4).

Status: DONE (verdict). Whether the plan edits were applied is in the StructuredOutput.

## Applied changes

Checked after the disk filled up: none of C1-C7 or the owner answers were in the plan files, so all were applied (2026-12-07). Paths are relative to `plans/261207-port-batch-1-click-text-safety/`. Line numbers are after the edits.

- C1: applied. `phase-02-text-write-path.md:229` (Acceptance rg now uses `pauseBeforeReadBack\([0-9.]+\)`).
- C2: applied. "may have acted" is now "may have run" at `plan.md:49`, `plan.md:106`, `plan.md:120`, `phase-01-click-chain-safety.md:40`, `:150`, `:205`, `:208`. No "may have acted" remains in any plan file.
- C3: applied. `plan.md:57` (Decisions intro: Q1/Q2 are binding owner answers), `plan.md:62` (Q1 row), `plan.md:74` (Q2 row), `plan.md:88` (criterion 8 names M-U3 and M-U6 as merge gates), `plan.md:108` (risk row). Phase files: `phase-01-click-chain-safety.md:207` (M-U3 merge gate), `phase-02-text-write-path.md:243` (M-U6 merge gate) and `:250` (risk row).
- C4: applied. `phase-02-text-write-path.md:60` (test: `calls == [.multiple: 1]` batched, no `.single(AXSelectedText)` on secure nodes in fallback mode, +2 fallback reads named as an explicit deviation), `:98` (`copySelectedText` uses one prefetch fetch), `:100` (new `selectedTextAttributes`), `:209` (Boundaries), `:253` (risk row). The Current behavior line for `copySelectedText` was also corrected (it read through the 2-argument `stringValue`, not the prefetch).
- C5: applied. `phase-01-click-chain-safety.md:94` (the 0.05 s threshold sleep runs once after mouse-down, before `postDragSteps`; only the delta bookkeeping is in the `post` closure).
- C6: applied. `phase-02-text-write-path.md:144` (the ARCHITECTURE.md:90 edit also rewrites "a batch step re-reads AXFocused live").
- C7: applied. `phase-02-text-write-path.md:242` (M-U5 fixture focuses the secure field with the caret at the end, not through `click`).
- Owner answer Q1 (throw, "may have run"): applied, see C2 and `plan.md:62`.
- Owner answer Q2 (follow upstream #130, M-U3 and M-U6 merge gate): applied, see C3.

Also created `implementation-notes.md` in the plan dir, seeded with Decisions.
