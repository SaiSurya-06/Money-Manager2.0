> **Archived report.** This is a historical record written at the time of the work it describes. It may not match the current code; the guides in `docs/guides/` and the code are current.

# Implementation Risk Register

| # | Risk | Likelihood | Impact | Mitigation | Status |
|---|---|---|---|---|---|
| R1 | Flutter tests cannot run on the development machine (Application Control blocks `flutter_tester.exe`) | Certain | High — no local PASS evidence | Pure-Dart `dart run` verification of formatter, recovery and repair SQL; full suite runs in GitHub Actions on push | Open — CI result pending |
| R2 | v20 migration fails mid-way on a real ledger | Low | High | Additive `ALTER TABLE` guarded by `PRAGMA table_info`; runs in sqflite's upgrade transaction (rollback on error); repair only touches `category_id` | Mitigated |
| R3 | Older backup restored over v20 ledger lacks `is_system` columns | Low | Medium | Restore paths insert rows into the existing v20 tables; `ensureSystemCategories` + repair run after restore; `onOpen` safety net | Mitigated |
| R4 | `Transfer` / `Uncategorized` appear in pickers or analytics | Medium | Low | `selectableCategories` filters; Manage Categories hides them; analytics filter by `type` | Mitigated; UAT check 9/10 |
| R5 | Users with a legacy category literally named "Transfer" or "Uncategorized" | Low | Low | Protected rows are matched on `is_system = 1`, not on name | Mitigated |
| R6 | Budget merge conflict when moving a category whose target already has a budget for a month | Medium | Low | Operation refused with a clear message; archive remains available | Mitigated |
| R7 | Ambiguous historical transfers remain mis-categorised | Low | Low | Reported, never guessed; documented | Accepted |
| R8 | Performance: extra `onOpen` transaction per app start | Low | Low | Two indexed-free but tiny queries + one `UPDATE` with selective `WHERE`; see PERFORMANCE_REGRESSION_REPORT | Accepted |
| R9 | Signed production build / in-place upgrade not verifiable locally | Certain | High for release | CI `build_signed_apk` workflow; device UAT required before GO | Open |
| R10 | Existing test rewritten (`account_archiving_test`) could mask regressions | Low | Medium | New assertions are stricter (archive default, rollback, explicit move) | Mitigated |
