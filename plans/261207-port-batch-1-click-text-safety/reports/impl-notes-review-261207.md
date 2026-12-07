# impl-notes review 261207

Diff reviewed: git diff 8b38b9f (8 modified, 11 untracked source/test/doc files, plans/ ignored) vs implementation-notes.md and plan.

Result: notes matched the diff except 4 unlogged items, now added. Learnings filled (8 bullets). Only implementation-notes.md edited.

Added:
- Decision: owner rule, SwiftPM runs with sandbox off (auto-decisions entry 6); final test counts 1038 (phase 1) and 1075 (phase 2), 0 failures.
- Deviation: copySelectedText private -> internal, own prefetch.
- Deviation: spliceBase closure keeps placeholder handling via editableBaseValue.
- Deviation: history entries credit Claude Opus 5.5; smoke results not yet recorded.

Checked clean:
- No CJK text in new source/tests; no plan IDs, phase numbers or finding codes in code comments/tests (rg).
- Doc edits touch only the planned ARCHITECTURE lines plus two histories.
- Removed BatchActionRunnerTests live-focus tests and typingTargetElement are planned (phase 2).
- No upstream-only symbols found in the diff.
- Test reports: 0 failures; BackgroundOperationInvariantTests and instructions-budget green.

Required deletions: the three superseded M-B3 calls files under plans/.../smoke/ (per notes; four m-b3-* files exist and the README names the live one; names not verified by me). Not deleted.

Open questions: none new. Manual smoke M-U3/M-U6 (Lark/Feishu) remain the merge gate.
