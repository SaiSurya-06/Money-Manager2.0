> **Archived report.** This is a historical record written at the time of the work it describes. It may not match the current code; the guides in `docs/guides/` and the code are current.

# Repository Baseline Audit

Date: 2026-12-12

## State found
- GitHub repository `Money-Manager2.0` was empty (no commits). The project was imported from the local
  `MoneyManager-App-1.1.3-build117` folder and committed as `83d3df3` on `main`, with 39 loose root
  markdown reports moved into `docs/` (no code changes).
- `pubspec.yaml` version `1.1.3+7`; Flutter 3.27.4 / Dart 3.6.2; schema version 19.
- Latest documented production baseline: Build 96 production candidate (see `docs/reports/release/`);
  Build 114 owner UAT sign-off; CI publishes with `GITHUB_RUN_NUMBER` as the Android version code.
- Branch `fix/financial-correctness-stabilization` created from `83d3df3`.

## Baseline checks
| Command | Result |
|---|---|
| `flutter pub get` | OK |
| `flutter analyze --fatal-infos` | No issues |
| `flutter test` | **BLOCKED** — Windows Application Control policy refuses to start `flutter_tester.exe`; all 36 test files fail to load (0 executed). Not a code failure. |
| `node --test sync-server/snapshot_v3.test.cjs` | Not run locally (unchanged code; runs in CI) |

## Defect reproduction (code inspection)
| ID | Reproducible? | Location |
|---|---|---|
| BUG-001 | Yes | `lib/core/database/daos/category_dao.dart` `deleteCategory` → `fallbackId = first root category`, bulk `UPDATE ... SET category_id = fallbackId` on three tables. Existing test `account_archiving_test.dart` asserted this behaviour. |
| BUG-002 | Yes | `lib/pages/budgets/widgets/daily_spending_calendar.dart:295` `NumberFormat.compactCurrency(locale: 'en_IN')` |
| BUG-003 | Yes, stored in DB | `transaction_form.dart:417` `categoryId = _selectedType == 'transfer' ? 8 : ...`; `bulkEditCategory` and CSV import also write categories onto transfers. `transaction_log.category_id` is `NOT NULL` with FK to `category`, so a hidden system category is the valid category-free representation. |
| MM-001 | Not present | No recovery projection existed. |

## Already implemented?
None of the four requirements had an existing implementation. Money Map already excludes non-expense rows (`DailySpendingCalculator` filters `type == 'expense'`), so no change was needed there for BUG-003.

## Risks identified
See IMPLEMENTATION_RISK_REGISTER.md.
