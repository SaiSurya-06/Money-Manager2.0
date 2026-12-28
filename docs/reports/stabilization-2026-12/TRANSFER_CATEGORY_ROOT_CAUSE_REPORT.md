> **Archived report.** This is a historical record written at the time of the work it describes. It may not match the current code; the guides in `docs/guides/` and the code are current.

# BUG-003 — Transfer Category Root Cause Report

## Finding: the categories are stored in the database, not a UI fallback
`transaction_log.category_id` is `NOT NULL REFERENCES category(id)`. Internal transfers were written with:

| Path | Category written |
|---|---|
| `transaction_form.dart:417` | hard-coded `8` ("Other", type `both`) |
| `bulk_transaction_screen.dart` | the row's selected category (defaults to the first category — e.g. Food) |
| `transactions_provider.bulkEditCategory` | any category the user picks for a multi-select, including transfers |
| CSV import (`backup_service.importDataFromCsv`) | category looked up by name, else Other |
| Recurring templates (`postDueRecurrences`) | copied the template's category |
| BUG-001 fallback | reassigned transfers along with everything else |

Because the Ledger renders `categoryMap[tx.categoryId]`, those rows displayed an income/expense
category name and icon. Analytics already filtered on `type`, so income/expense/Money Map totals were
**not** affected by the stored category; the defect is a classification/data-integrity and display issue.

## Shared cause with BUG-001
Both defects stem from the lack of a valid "no category" representation plus silent fallbacks.
The fix introduces a protected system category `Transfer` (type `transfer`, `is_system = 1`) as the
single category-free representation, and routes every write path through `TransactionDao`.

## Identification rule for historical repair
A row is a *confirmed* internal transfer when `type = 'transfer'` AND
(`transfer_to_account_id IS NOT NULL` OR note matches the legacy `Transfer to target account ID: n`).
Rows with `type = 'transfer'` and neither destination are **ambiguous**: reported, never modified.
Credit-card payments (`type = 'expense'` with `Credit Card payment to ...` note) and separately
recorded fees are expenses and are untouched.
