> **Archived report.** This is a historical record written at the time of the work it describes. It may not match the current code; the guides in `docs/guides/` and the code are current.

# Performance Regression Report — Stabilization Candidate

## Measurement status
No device or emulator was available on the build machine, and `flutter_tester.exe` is blocked by
Application Control, so **no timing measurements were taken**. The claims below are analytical only;
no performance improvement is claimed. Device measurements (cold/warm start, dashboard, Ledger and
Money Map scrolling, category deletion) must be captured during UAT on the same device/build used for
Build 96 numbers (`docs/reports/testing/PERFORMANCE_OPTIMIZATION_REPORT.md`).

## Added work per code path
| Path | Added cost | Notes |
|---|---|---|
| App start (`onOpen`) | 1 `PRAGMA table_info(category)`, ≤3 small `SELECT`/`INSERT`, 1 `UPDATE … WHERE type='transfer' AND …` with a selective predicate, 1 `COUNT`, 1 ambiguous `SELECT` — all inside one transaction | After the first run the `UPDATE` matches 0 rows. On ledgers with thousands of rows this is a single table scan on `type`; expected well under the existing startup query budget. Not on the UI thread (sqflite isolates). |
| First launch after upgrade | two `ALTER TABLE ADD COLUMN` (O(1) in SQLite) + repair above | One-off |
| Transaction insert/update | 1 `PRAGMA table_info` + 1 indexed-by-`is_system` `SELECT` only when `type == 'transfer'` | Transfers only; inside the existing transaction |
| Category delete | `getUsage` (5 counts) once for the dialog; action runs in one transaction | Replaces 4 blind `UPDATE`s with targeted ones |
| Money Map | `BudgetRecoveryProjection.project` is O(days ≤ 31) on data already computed; no DB access; built inside the existing `MoneyMapOverview` build | Indicator only mounts while overspent |
| Calendar | integer formatter replaces `NumberFormat.compactCurrency` (ICU) per cell | Cheaper than before |
| Pickers | `selectableCategories` filters an in-memory list | negligible |

## Engineering checks
- No new providers, listeners or timers; `_DeleteDialogState` is disposed with the dialog.
- No synchronous file/DB work added to `build()`.
- No arbitrary delays introduced.
- No new dependencies.

## Conclusion
No regression is expected from analysis; **PERF-001 remains NOT TESTED on device** and must be
confirmed in UAT before GO.
