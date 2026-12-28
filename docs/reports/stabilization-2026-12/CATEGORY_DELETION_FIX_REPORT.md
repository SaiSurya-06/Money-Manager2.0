> **Archived report.** This is a historical record written at the time of the work it describes. It may not match the current code; the guides in `docs/guides/` and the code are current.

# BUG-001 — Category Deletion Fix Report

Commit: `c36802a`

## Behaviour now
| Situation | Result |
|---|---|
| Category with no dependents | Simple confirmation → hard delete (children detached) |
| Category in use | Dialog lists transaction count + total, budgets, templates; user chooses **Archive (default)**, **Move to Uncategorized**, **Move to another category**, or **Cancel** |
| Archive | `category.is_archived = 1`; every record keeps its classification; hidden from new-entry pickers; "Show archived" toggle + **Restore** in Manage Categories |
| Move to Uncategorized | Each transaction moves to the protected `Uncategorized` of its own direction (expense/income); budgets/templates → expense Uncategorized |
| Move to category | Type compatibility enforced (expense rows cannot go to an income category; nothing can go to `Transfer`); budgets refuse to silently merge when the target already has a budget for the same month |
| Any failure | Whole `db.transaction` rolls back; provider surfaces the message; tile is not dismissed |
| Protected categories | `Transfer`, `Uncategorized` cannot be deleted/archived (`StateError`) |

Transfers are never counted or moved by any action (they carry the `Transfer` category, see BUG-003).

## Schema (additive, v19 → v20)
```
ALTER TABLE category ADD COLUMN is_archived INTEGER NOT NULL DEFAULT 0;
ALTER TABLE category ADD COLUMN is_system   INTEGER NOT NULL DEFAULT 0;
```
Protected categories are inserted once per (name, type) and re-ensured on open, after JSON/CSV restore,
and on the v20 upgrade. Existing ids, amounts, dates, notes, account ids and balances are untouched.

## Files
- `lib/core/database/category_rules.dart` (new) — protected categories, repair
- `lib/core/database/database.dart` — v20 migration, `onOpen` safety net, seed
- `lib/core/database/daos/category_dao.dart` — `getUsage`, `deleteCategory(action, targetId)`, `restoreCategory`, `CategoryDeleteAction`, `CategoryUsage`
- `lib/models/category.dart` (+generated) — `isArchived`, `isSystem`
- `lib/providers/categories_provider.dart` — `selectableCategories`, explicit action API
- `lib/pages/categories/category_delete_dialog.dart` (new), `categories_page.dart`
- Pickers hide archived/system categories but keep the already-saved category of an edited transaction selectable: `transaction_form.dart`, `bulk_transaction_screen.dart`, `budget_form.dart`, `plan_tab.dart`

## Acceptance criteria mapping
- Never first-available reassignment — no fallback path remains in code.
- Counts/balances/net worth/liabilities unchanged — only `category_id` is written; verified in `transfer_category_repair_test.dart` and `account_archiving_test.dart` (balance 75 preserved after move).
- Cancel leaves records unchanged — dialog returns null before any DAO call.
- Rollback — simulated trigger failure test.
- Profile isolation — categories remain global as in the baseline schema; no cross-profile queries added.
- Backup/restore — new columns are plain integers with defaults; restores re-ensure protected categories.

## Limitation
Categories deleted on earlier builds cannot be reconstructed; see HISTORICAL_TRANSFER_CORRECTION_REPORT.md.
