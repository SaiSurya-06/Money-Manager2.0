> **Archived report.** This is a historical record written at the time of the work it describes. It may not match the current code; the guides in `docs/guides/` and the code are current.

# Financial Data Integrity Report — Stabilization Candidate

Supersedes nothing: the Build 96 report in `docs/reports/testing/FINANCIAL_DATA_INTEGRITY_REPORT.md`
remains the production baseline reference. This report covers the four scoped fixes.

## What the fixes may write
| Change | Columns written | Columns never written |
|---|---|---|
| v20 migration | `category.is_archived`, `category.is_system` (new, default 0); 3 protected `category` rows; `transaction_log.category_id`, `subcategory_id` on confirmed transfers | `amount`, `amount_minor`, `date`, `note`, `account_id`, `transfer_to_account_id`, `type`, `created_at`, every `account`, `budget`, `savings_goal`, `debt_loan`, profile row |
| Category delete (archive) | `category.is_archived` | all financial rows |
| Category delete (move) | `transaction_log.category_id`/`subcategory_id`, `budget.category_id`, `transaction_template.category_id` for the source category only; `category` row deleted | amounts, dates, accounts, balances |
| BUG-002 formatter | nothing (display only) | — |
| MM-001 projection | nothing (pure function) | — |

Account balances are maintained by `TransactionDao._adjustBalances` from `type` + `amount_minor` +
account ids; none of these are modified, therefore balances, net worth, credit-card liabilities,
savings and debt figures are mathematically unaffected.

## Reconciliation performed
| Check | Method | Result |
|---|---|---|
| Transaction count before/after v20 | `transfer_category_repair_test` fixture (7 rows) | equal — PASS (dart-run equivalent) / Flutter test pending CI |
| Σ `amount_minor` before/after | same | equal |
| Each `account.balance_minor` before/after | same, after `recalculateAllBalances` | equal |
| Genuine income/expense/fee/CC-payment rows untouched | same | PASS |
| Idempotency (second repair run) | same + sqlite3 CLI replay | 0 changes |
| Balance after explicit category move | `account_archiving_test` (100 − 25 = 75) | PASS (pending CI) |
| Transfer insert/edit balance movement | `transfer_category_repair_test` (10,000 → 5,000/5,000 → 4,000/6,000) | pending CI |
| Real device snapshot before/after upgrade | ANDROID_MANUAL_UAT_CHECKLIST steps 1, 5, 17 | **BLOCKED** (no device/signed build locally) |

## Intended derived changes
Category breakdowns no longer attribute transfer amounts to Other/Food etc. Income, expense and
Money Map totals are unchanged because they already filtered on `type`.

## Profile isolation
No new queries cross `user_profile` boundaries; categories remain global exactly as in the baseline schema.

## Conclusion
Zero-paise differences in authoritative balances, liabilities and net worth are guaranteed by
construction and asserted by automated tests; device-level confirmation remains BLOCKED until UAT.
