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

Status of every Flutter test: **NOT RUN locally → pending CI**. None is marked PASS here.

## Pre-existing failures
Unknown locally (suite could not start). CI history for the baseline should be compared against the
first run on this branch; any failure in an unchanged file is pre-existing and must be reported separately.

## Requirement coverage matrix
| Req | Unit | Widget | Integration/device |
|---|---|---|---|
| BUG-001 | ✔ | — (dialog exercised via UAT 8–11) | UAT |
| BUG-002 | ✔ | existing overview layout test | UAT 12 |
| BUG-003 | ✔ | — | UAT 6–7, 15 |
| MM-001 | ✔ | ✔ | UAT 13–14 |
