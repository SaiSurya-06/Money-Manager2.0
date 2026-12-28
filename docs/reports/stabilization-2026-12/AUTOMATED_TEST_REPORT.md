> **Archived report.** This is a historical record written at the time of the work it describes. It may not match the current code; the guides in `docs/guides/` and the code are current.

# Automated Test Report — Stabilization Candidate

Date: 2026-12-12 · Branch `fix/financial-correctness-stabilization`

## Quality gates (local machine)
| Gate | Result |
|---|---|
| `flutter pub get --enforce-lockfile` | PASS (lockfile unchanged) |
| `flutter analyze --fatal-infos` | PASS — 0 issues (lib + test) |
| `flutter test` | **BLOCKED** — Windows Application Control refuses `flutter_tester.exe`; 0 of 36+5 test files executed. Pre-existing environment issue, present on the untouched baseline too. |
| `flutter build apk --debug --no-pub` | PASS — `app-debug.apk` built (compile evidence only; pre-dates version bump to 1.1.4+8) |
| `node --test sync-server/snapshot_v3.test.cjs` | NOT TESTED locally (code unchanged; runs in CI) |

## GitHub Actions (authoritative) — run #5, commit `00775ca`
https://github.com/SaiSurya-06/Money-Manager2.0/actions/runs/48865197626

| Step | Result |
|---|---|
| `flutter pub get --enforce-lockfile` | PASS |
| `flutter analyze --no-pub --fatal-infos` | PASS |
| `flutter test --no-pub` | **PASS — 209 passed, 0 failed** |
| `node --test sync-server/snapshot_v3.test.cjs` | PASS |
| Debug APK build + `verify-android-apk.sh` (package `com.example.money_manager.debug`, 1.1.4, code 125) | PASS |
| Artifact | `MoneyManager-debug-5` (≈118 MB) |

Earlier runs: #1/#3 failed in my own new tests (fixture errors: missing `parent_id` column, remainder
allocation, exact label), #4 failed because the new `account_archiving_test` fixture hard-coded ids
that the v20 upgrade now seeds, and the leap-year recovery fixture ignored rollover. Run #2 (`main`)
failed only the APK version-code guard (run counter restarted at 1). All corrected; no production code
regressions were found by the suite at any point.

## Pure-Dart verification (run locally with `dart run`, outside flutter_tester)
| Script | Scope | Result |
|---|---|---|
| compact formatter check | 20 INR boundary cases + USD | 20/20 PASS |
| recovery projection check | 9 scenarios incl. example, exact-zero, no-recovery, last day, remainder, past month | 9/9 PASS |
| `CategoryRules` repair via `sqflite_common_ffi` | corrected 2, ambiguous [3], idempotent, 3 protected rows | PASS |
| sqlite3 CLI replay of repair SQL | same fixture | PASS (second run: 0 changes) |

## Flutter test inventory (to be executed by GitHub Actions `flutter_ci.yml` on push)
| File | New/Changed | Covers |
|---|---|---|
| `test/unit/account_archiving_test.dart` | changed | archive default, rollback on failure, explicit move, balance preserved, child detach |
| `test/unit/transfer_category_repair_test.dart` | new | v19→v20 migration, confirmed vs ambiguous, counts/sums/balances equal, idempotency, protected uniqueness, new/edited transfers, deletion cannot touch transfers, incompatible moves rejected |
| `test/unit/compact_currency_test.dart` | new | all BUG-002 table rows, rounding/promotion, USD, no "T" |
| `test/unit/budget_recovery_test.dart` | new | all MM-001 edge cases |
| `test/widget/budget_recovery_indicator_test.dart` | new | indicator visibility, texts, info dialog, light/dark, 320 px |
| existing 36 files | unchanged | regression (daily rollover, card billing, backup/restore, migrations v13/v14, PIN, templates…) |

Status: all 209 Flutter tests **PASS in CI run #5**; locally still BLOCKED by Application Control.

## Pre-existing failures
None — every unchanged test file passed in CI runs #1–#5.

## Requirement coverage matrix
| Req | Unit | Widget | Integration/device |
|---|---|---|---|
| BUG-001 | ✔ | — (dialog exercised via UAT 8–11) | UAT |
| BUG-002 | ✔ | existing overview layout test | UAT 12 |
| BUG-003 | ✔ | — | UAT 6–7, 15 |
| MM-001 | ✔ | ✔ | UAT 13–14 |
