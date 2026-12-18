> **Archived report.** This is a historical record written at the time of the work it describes. It may not match the current code; the guides in `docs/guides/` and the code are current.

# Bug Fix Implementation Plan — Financial Correctness Stabilization

Branch: `fix/financial-correctness-stabilization` (from baseline `83d3df3`, Build 1.1.3+7)
Date: 2026-12-12

## Implementation tracker

| ID | Requirement | Root cause | Status | Depends on | Evidence |
|---|---|---|---|---|---|
| BUG-001 | Transactions silently reassigned after category deletion | `CategoryDao.deleteCategory` picked the first root category as a fallback and rewrote `transaction_log`, `budget`, `transaction_template` | **Implemented** (`c36802a`) | schema v20 | `test/unit/account_archiving_test.dart`, `test/unit/transfer_category_repair_test.dart` |
| BUG-002 | Money Map calendar shows `1.3T` for ₹1,300 | ICU `en_IN` compact pattern used by `NumberFormat.compactCurrency` labels thousands "T" | **Implemented** (`ec418e7`) | — | `test/unit/compact_currency_test.dart`; `dart run` boundary check (20/20) |
| BUG-003 | Historical transfers carry income/expense categories | Transfer form hard-coded `categoryId = 8` (Other); bulk recategorise and CSV import also wrote categories onto transfers; the data was stored, not a UI fallback | **Implemented** (`ea9917c`) | BUG-001 (protected categories) | `test/unit/transfer_category_repair_test.dart`; `dart run` + sqlite3 CLI idempotency check |
| MM-001 | Negative budget recovery indicator | New feature | **Implemented** (`064af62`) | — | `test/unit/budget_recovery_test.dart`, `test/widget/budget_recovery_indicator_test.dart`; `dart run` check (9/9) |
| QA-001 | Financial integrity & regression | — | Partially verified — see AUTOMATED_TEST_REPORT | CI run | FINANCIAL_DATA_INTEGRITY_REPORT |
| PERF-001 | No performance regression | — | Analysed, not measured on device | device | PERFORMANCE_REGRESSION_REPORT |
| REL-001 | Android in-place upgrade | — | Migration designed additive; device test BLOCKED | signed APK, device | UPGRADE_COMPATIBILITY_REPORT |

## Gates

| Gate | State |
|---|---|
| 1 Repository audit | Done — REPOSITORY_BASELINE_AUDIT.md |
| 2 Bug fixes | Done — four commits above |
| 3 Consolidated regression | Local `flutter test` BLOCKED by Windows Application Control; delegated to GitHub Actions on push |
| 4 Android candidate + manual UAT | Candidate produced by CI (`flutter_ci.yml`, `fix/**` trigger); checklist in ANDROID_MANUAL_UAT_CHECKLIST.md |
| 5 Release readiness | NO-GO until CI green + UAT sign-off — RELEASE_READINESS_REPORT.md |

## Out of scope (not touched)
SQLite Vector, ObjectBox, AI/embedding features, semantic search, autofill, duplicate detection, redesigns.
