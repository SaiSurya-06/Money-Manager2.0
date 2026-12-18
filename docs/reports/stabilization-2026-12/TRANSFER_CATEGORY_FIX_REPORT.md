> **Archived report.** This is a historical record written at the time of the work it describes. It may not match the current code; the guides in `docs/guides/` and the code are current.

# BUG-003 — Transfer Category Fix Report

Commit: `ea9917c` (builds on `c36802a`)

## Prevention
- `TransactionDao._withTransferCategory` — applied on insert, update and recurring posting: any row
  with `type == 'transfer'` is saved with the protected `Transfer` category and `subcategory_id = NULL`,
  regardless of what the caller passed. Covers the form, bulk add/edit, savings/debt flows, imports and sync.
- `TransactionsNotifier._resolveCategoryId` — the provider also resolves transfers before duplicate
  checks and limit alerts so no expense-category logic runs for them.
- `bulkEditCategory` skips transfers (DB update and sync queue).
- `CategoryDao` never counts or moves transfers; moving records *to* the `Transfer` category is rejected.
- Transfer form already hid the category picker; the placeholder it sends is never persisted.
- Ledger shows "Transfer" with the swap icon for these rows (via the protected category's name/icon).

## Historical correction
`CategoryRules.repairTransferCategories` runs inside the v20 upgrade transaction, after JSON and CSV
restores, and as an idempotent `onOpen` safety net (so restored older backups are corrected too).

```sql
UPDATE transaction_log SET category_id = :transfer, subcategory_id = NULL
WHERE type = 'transfer'
  AND (transfer_to_account_id IS NOT NULL OR note LIKE '%Transfer to target account ID:%')
  AND (category_id != :transfer OR subcategory_id IS NOT NULL);
```
Only `category_id`/`subcategory_id` change. Rows are not deleted or recreated; ids, amounts, dates,
notes, timestamps, account ids, `transfer_to_account_id` and profile data are preserved. Account
balances are derived from `type`/amount/accounts and are therefore unchanged (asserted in tests).

## Verification
- `test/unit/transfer_category_repair_test.dart`: v19→v20 migration on a fixture with stored-destination
  transfer, legacy-note transfer, ambiguous transfer, genuine expense, genuine income, credit-card payment
  and transfer fee → only the two confirmed transfers change; counts, amount sum and balances identical;
  second run `corrected == 0`, `ambiguousIds == [3]`; protected categories exist exactly once.
  New/edited transfers (including expense→transfer edits) end with the Transfer category and correct
  balances; deletion/reassignment cannot touch transfers; moving to `Transfer` or across income/expense is rejected.
- Pure-Dart check with `sqflite_common_ffi` and a sqlite3 CLI replay: ALL OK (same assertions).

## Derived-report impact
None expected: income, expense, category spending and Money Map calculations already filter by
`type`, so totals before/after are identical. Category breakdown views no longer list transfer amounts
under Other/Food etc. — this is the intended correction and is the only visible change.
