> **Archived report.** This is a historical record written at the time of the work it describes. It may not match the current code; the guides in `docs/guides/` and the code are current.

# Historical Transfer Correction Report

## What is corrected automatically
On first launch of the candidate (schema 19 → 20), and after any JSON/CSV restore or on open of an
older restored ledger, confirmed internal transfers (see TRANSFER_CATEGORY_ROOT_CAUSE_REPORT.md for
the rule) have their stored income/expense category replaced by the protected `Transfer` category.

Guarantees (asserted by `test/unit/transfer_category_repair_test.dart`):
- transaction count unchanged, `SUM(amount_minor)` unchanged
- every `account.balance_minor` unchanged
- ids, dates, notes, accounts, destinations, created_at untouched
- genuine income, expenses, credit-card payments and fee rows untouched
- idempotent (second run: 0 corrections)
- atomic (runs inside the migration/restore transaction; failure rolls back everything)

## What is NOT corrected
| Class | Reason | Handling |
|---|---|---|
| `type = 'transfer'` rows without a stored or note-encoded destination | Cannot confirm they are internal transfers | Reported via `TransferRepairReport.ambiguousIds`; left unchanged. Exposed through `CategoryRules.repairTransferCategories` for a future diagnostics screen (not built — out of scope). |
| Transactions whose category was changed by the old BUG-001 fallback | No audit trail of previous `category_id`; original classification is not recoverable from the live DB | No automatic guess. If the owner has pre-deletion backups, a separate recovery plan can diff `category_id` by transaction id — requires explicit approval. |

## Reconciliation evidence
Fixture run (test): 7 rows, Σ amount 6,17,500 paise, balances {A1, A2, A3} identical before/after;
2 corrected, 1 ambiguous, 4 untouched. Real-device before/after snapshot: **BLOCKED** (no device /
signed build on this machine) — included in ANDROID_MANUAL_UAT_CHECKLIST.md steps 3, 8, 11.
