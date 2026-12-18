> **Archived report.** This is a historical record written at the time of the work it describes. It may not match the current code; the guides in `docs/guides/` and the code are current.

# BUG-001 — Category Deletion Root Cause Report

## Symptom
Deleting a category with transactions moved all of them to the first available category (e.g. Shopping → Food).

## Root cause
`CategoryDao.deleteCategory(int id)` (baseline `83d3df3`):

```dart
final roots = remaining.where((row) => row['parent_id'] == null);
final fallbackId = (roots.isEmpty ? remaining.first : roots.first)['id'] as int;
for (final table in ['transaction_log', 'budget', 'transaction_template']) {
  await txn.update(table, {'category_id': fallbackId}, where: 'category_id = ?', whereArgs: [id]);
}
```

Categories are ordered by `id ASC`, so the fallback was almost always the first seeded category (`Food`).
The UI dialog text promised "transactions will become uncategorized", which was untrue. No
`Uncategorized` category existed, and `transaction_log.category_id` is `NOT NULL` with
`ON DELETE CASCADE`, so the DAO had to write *some* id before deleting.

## Contributing factors
- `Category` model had no archive/system flags, so there was no non-destructive option.
- Provider/UI exposed a single `deleteCategory(id)` with no action parameter.
- Transaction-form defaulting (`standardCategories.first`) masked the result because the dropdown always showed a valid category.
- BUG-003 shares the "a transfer must have a category" constraint; the same hard-coded fallback (`8`) was used there.

## Affected data
Any category deleted on builds up to 1.1.3+7 with dependent rows. Original classifications are not
recoverable from the live database (no audit trail of `category_id` changes). See
HISTORICAL_TRANSFER_CORRECTION_REPORT.md §"Category deletion history" — no automatic repair is attempted.
