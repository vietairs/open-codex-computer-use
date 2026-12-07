# Pre-merge docs reconcile — click chain and type_text safety

Scope: README.md, docs/**, against diff 8b38b9f..HEAD (f06761c). No commit, no network.

## Changed (3 files)

- `docs/RELIABILITY.md` (Background-Only Operation Guarantee, keyboard bullet): was wrong. It said `type_text` "posts keys to the process when ... the write is refused". Code now throws once an accessibility write was attempted and never resends keys (`deliverTypedText` in `TypeTextDelivery.swift`, `writeTypedTextThroughAccessibility` in `TypedTextReplacement.swift`), and a password field always gets posted keys (`typeTextRoute`). Bullet rewritten to match.
- `docs/SECURITY.md` (Data handling): was missing. Added one bullet: snapshots drop `AXValue` / `AXSelectedText` of a password field (role or subrole `AXSecureTextField`, `SecureTextField.swift`), `type_text` posts only keys there, plus the two known limits (unreadable role/subrole fails open; descendant static text still shown) already recorded in the history entry.
- `docs/histories/2026-12/20261207-2105-type-text-write-path.md`: added the two docs above to Files Modified.

## No change needed (evidence)

- `docs/ARCHITECTURE.md`: already describes click stop rule and "may have run ... Call get_app_state" (`ClickOutcomeGrading.swift:63`), disabled refusal wording (`ClickOutcomeGrading.swift:108`, live `AXEnabled` read `ComputerUseService.swift:1767-1778`), `perform_secondary_action` single send + `checkSecondaryActionResult` (`ComputerUseService.swift:1182`), drag release prepared before press and posted on failure (`InputSimulation.swift:197-256`), and the type_text write path / secure-field rules.
- `docs/changes/feat-port-batch-1-click-text-safety.md`: matches code; names M-U1, M-U3, M-U6 as merge gates per owner decisions 5 and 7.
- `docs/histories/2026-12/20261207-2033-click-chain-safety.md`: matches code; M-U3 gate stated.
- `docs/histories/2026-12/20261207-2105-type-text-write-path.md` body: matches code; M-U1/M-U3/M-U6 gates and "not run yet" smoke results stated.
- `README.md`: no claim about click outcome, disabled controls, secondary action, drag release or type_text write path.
- `docs/references/macos-skylight-background-keyboard.md`: `sky_key` menu note unchanged by this PR (owner decision 5 keeps it distinct).
- Other hits (`exec-plans`, reverse-engineering references, Windows/Linux plans): stateful records or other runtimes; not affected.

## Validation

- `bash scripts/check-docs.sh` (sandboxed): exit 0.
- Swift build/test not run: docs-only change.

## Open questions

None.
