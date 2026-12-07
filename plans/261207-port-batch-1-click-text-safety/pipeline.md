# Pipeline: port batch 1 (click safety + text write path) from upstream

Task: Re-implement upstream iFurySt/open-codex-computer-use PRs #181, #182, #173 (step 1a, click chain safety) and #164 + #130 (step 1b, text write path) on the fork's current main.
Task source: free text (/hvn:cortex continue --auto --counsel), 2026-12-07. Implementation tail of plans/261207-upstream-pr-feature-review (main checkout; R14 run complete), route card v2.

ROUTE CARD v2 — port upstream batch 1 into the fork
Classification: R19 (port from another repo) + R7 tail (HIGH-risk ported surface: password fields, double-press of destructive controls)
Complexity: medium — 5 PRs, 4 Swift files, no #47 overlap (counsel)
Risk: high — password field handling + click-chain behavior; conservative bias        Familiarity: high        Scope: medium
Payoff: high — stops double presses of Send/Delete and password wipe by type_text
Change set: packages/*/ComputerUseService.swift, AccessibilitySnapshot.swift, AccessibilityAttributePrefetch.swift, InputSimulation.swift (+ their tests)
Spend: balanced (default)        Fable: off
Advise: --counsel → kongming on plan and red checks (--advice to /ak-plan only)
Autonomy: --auto → no stops, decisions logged to reports/auto-decisions-261207-port-batch-1.md; HIGH risk → never auto-merge
Worktree: .claude/worktrees/port-batch-1-click-text-safety, branch feat/port-batch-1-click-text-safety from origin/main 8b38b9f
Route:
  0. Worktree create — main-loop (sandbox: git worktree needs unsandboxed run) — done
  1. /ak-xia extract — sonnet high: upstream diffs of the 5 PRs vs fork code → port spec
  2. /ak-predict — opus high, 5 personas → reports/predict-261207-port-batch-1.md
  3. /ak-plan --tdd --advice — planner opus high (red-team + validate inside; kongming on red checks)
  4. Cross-model arbiter on plan — same-family fallback (kongming opus xhigh), disclosed
  5. /hvn:impl-notes init
  6. /ak-cook — phase 1a then 1b, sequential (both edit ComputerUseService.swift); fullstack-developer opus medium; tester separate
  7. (/hvn:impl-notes review ‖ /ak-code-review opus xhigh ‖ /ak-security security-auditor) 
  8. /hvn:ship-gate --hard (attestation auto-adjudicated, logged)
  9. /ak-ship (no --merge) — commit/push/PR from main loop (network needs unsandboxed gh)
  10. Pre-merge PR review & fix (/ak-review-pr --fix --reply, no --merge), ≤2 rounds; docs stage
Skips: brainstorm — direction fixed by counsel + owner decisions; merge — HIGH risk never auto-merges
Inputs: ../../../../plans/261207-upstream-pr-feature-review/reports/{counsel-kongming.md,upstream-pr-recommendation.md,owner-decisions.md,pr-data/pr-{181,182,173,164,130}.json/.diff}
