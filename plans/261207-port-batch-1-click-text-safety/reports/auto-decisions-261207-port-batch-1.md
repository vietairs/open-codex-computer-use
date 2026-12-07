# Auto decisions — port batch 1

**RISK: HIGH — ran unattended**

## 1. Scope of "continue"
- What: the R14 research run was complete; "continue" taken as its implementation tail, limited to steps 1a + 1b (#181, #182, #173, #164, #130).
- Why: PR #47 is still OPEN (checked 2026-12-07); counsel says only 1a/1b can go on current main without #47 conflicts.
- Risk: user may have meant all batches. Alternatives rejected: stacking later batches on unmerged #47 (conflict + rework).
- Reversibility: high — later batches start after #47 merges.

## 2. Outcome lock (auto, no interview)
- Outcome: fork main gains (a) no second press when AX returns cannotComplete (#181, reuse skyMenuPressNote wording), (b) refusal to press disabled controls in click/perform_secondary_action/sky_click/perform_actions but NOT the sky_key menu path (#182), (c) mouse-up in a defer on drag failure (#173), (d) type_text no longer wipes password fields and secure values are dropped from snapshots after classification (#164, owner option: drop after check; role OR subrole; protect AXSelectedText) together with #130's text write rewrite.
- Constraints: re-implement, never cherry-pick; no requireUsableComputerUseSession / LockedUse* / AXSnapshotReadCache / ElementIdentity / TargetedQuery / AgentDisplay; no Chinese docs, README, plugin, npm, go.mod, version hunks; instructions-budget test stays green; check upstream follow-up fixes.
- Non-goals: anything needing #47; Locked Use; agent display.

## 3. Risk tier
- What: HIGH (R19 + R7 tail). Why: password-field handling and destructive double press. Consequence: no auto-merge; run stops at a merge-ready PR.

## 4. Cross-model arbiter
- What: same-family fallback (kongming, opus) instead of a cross-model arbiter. Why: no second model family wired into this unattended run. Disclosed, not passed off as cross-model.

## 5. Owner answers to delegate questions (asked, not auto-resolved) — 2026-12-07
- Q1 uncertain click outcome: THROW an error (upstream #181), reuse skyMenuPressNote wording ("may have run", call get_app_state). Batch stops before a later Send step.
- Q2 AXValue set but no selection range: follow upstream #130 — no AXValue append; fall back to pid-posted keys. Lark/Feishu manual smoke (M-U3, M-U6) is a merge gate.
- Workflow resumed from wf_54259869-46a with these answers passed as args; arbiter applies them to the plan.

## 6. Swift build sandbox (owner answer, delegate question) — 2026-12-07
- What: implementer and tester run plain `swift build` / `swift test` with the Bash sandbox off; never SwiftPM's `--disable-sandbox`; all else sandboxed.
- Why: SwiftPM fails in the agent sandbox (module cache, nested sandbox-exec); a controller check showed a plain unsandboxed build succeeds.
- Applied: build rule added to the implementer, tester, fixer and ship-gate prompts; Workflow wf_4c963fe2-005 resumed (arbiter-apply stays cached, cook 1a reruns).

## 7. Review follow-up answers (owner, delegate questions) — 2026-12-07
- H1: M-U1 is a merge gate next to M-U3 and M-U6. If M-U1 shows select-all, a follow-up moves the caret to the end after click focus (only when the field was not focused before).
- L3: fix in this PR. Decide the placeholder case from the first value read; a failed re-read throws, never counts as an empty field.
- Security M (perform_secondary_action): fix in this PR. failure/cannotComplete map to the click "may have run, call get_app_state" wording; no retry.
- Follow-up list (not this PR): sanitizedValue single AXValue read; harder password detection (live role/subrole re-read, AXRoleDescription); invalidUIElement self-closing-sheet smoke before any rule change.

## 8. Ship-gate attestation (auto-adjudicated under --auto) — 2026-12-07
- What: ship-gate --hard verdict PASS_WITH_MANUAL_GATES (reports/ship-gate-261207.md); the owner-fix stage after it was verified green (reports/owner-fixes-verify-261207.md: swift build 0, swift test 0, 1089 tests, 5 skipped, 0 failures). Controller wrote PASSED to ship-gate.state so the branch can be committed, pushed and opened as a PR.
- Why: --auto auto-adjudicates question gates and logs them; the attestation covers opening the PR only.
- Not covered: merge. HIGH risk, so no auto-merge; manual merge gates M-U1, M-U3, M-U6 (owner, signed build) stay binding.

## 9. Pre-merge review answers (owner) — 2026-12-07
- Low items: file the drag timestamp override, the secondary-action descriptor wording and the settable-check throw in follow-ups.md (items 7-9); accept L4-L6.
- Commit split: keep one commit; the PR body says rollback reverts the whole PR.
- Plan folder: commit it with the PR (without ship-gate.state and the three outdated m-b3 smoke files) so the doc links resolve.

## 10. Merge-gate hand checks and follow-up 1 (owner) — 2026-12-07
- Hand checks run on a signed release build of 31c24b2 (reports/merge-gate-smoke-261207.md). M-U1 FAIL (select-all, "hello" -> "X"; released build gives "helloX"). M-U3 inconclusive (Claude desktop stand-in, window off stage, same as released build). M-U6 not run.
- Owner: allowed `!dist` in the engineer .ckignore; approved Claude desktop as the Electron stand-in; chose to implement follow-up 1 in PR #48.
- Next: caret-to-end fix, tests, push, rebuild, rerun M-U1. M-U3/M-U6 still need an on-stage Electron window.
