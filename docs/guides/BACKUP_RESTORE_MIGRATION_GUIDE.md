# Feature F08: Backup, Restore, Database Migration & Financial Balance Integrity

## Current SQLite export

In Settings, select **SQLite Database (.db)**, then **Save File**, **Share File** or **Google Drive**. The app validates a consistent snapshot (a read-only copy that includes committed write-ahead-log data and passes `quick_check` and `foreign_key_check`) before it is handed to your selected destination. Save File uses the Android system picker. The exported database is unencrypted. Keep it in private storage and confirm it can be restored before an Android signing migration. See the [export and restore report](../reports/migration/DATABASE_EXPORT_RESTORE_REPORT.md).


## 1. Executive Summary & Root Cause Analysis

### The Problem
When users exported a database backup from an existing Money Manager installation, upgraded their APK, and imported the `.db` file, account balances displayed incorrect values. In severe cases, opening balances were reset to ₹0 or reduced to only the net sum of logged transactions.

### Root Cause Identification
1. **Erasure of Opening Balances during Recalculation**:
   In legacy migrations and balance recalculation logic, `recalculateAllBalances` initialized every account's balance to `0` (`accountBalancesMinor[accId] = 0`), assuming that all balances derived exclusively from rows in `transaction_log`. However, accounts in Money Manager are created with an initial opening balance that is stored directly on the `account` record without creating an artificial transaction. When an imported database underwent migration, this function erased all historical opening balances.
2. **SQLite Write-Ahead Logging (WAL) Mode Consistency on Export**:
   SQLite on mobile platforms operates in WAL mode. Active transactions and balance updates reside in `money_manager.db-wal` until a checkpoint occurs. The legacy export simply copied `money_manager.db` without executing `PRAGMA wal_checkpoint(TRUNCATE)`, resulting in exported backups missing recent transactions and updated balances.
3. **Stale WAL Contamination on Restore**:
   The legacy restore copied the imported `.db` file directly over `money_manager.db` without deleting pre-existing `money_manager.db-wal` and `money_manager.db-shm` files. Upon database initialization, SQLite attempted to recover and replay stale WAL frames over the newly imported database, corrupting balances.
4. **Lack of Staging, Pre-Validation, and Safety Rollback**:
   The legacy restore overwrote the active database immediately before verifying SQLite integrity, schema compatibility, or foreign key validity. If the file was corrupted or from an incompatible schema, user data was irreversibly destroyed.

---

## 2. The staged SQLite restore (`BackupService.restoreFromFile`)

A SQLite (`.db`) restore never touches the active ledger until a migrated, checked copy is ready:

```mermaid
flowchart TD
    A["Backup file (.db)"] --> B["1. Validate (read-only)<br/>header, quick_check, user_version, core tables"]
    B -->|Failed| F["Rejected with a message<br/>(active ledger untouched)"]
    B -->|Passed| C["2. Stage<br/>copy to a restore_ folder, run the migrations, quick_check"]
    C --> D["3. Keep this device's profiles and PIN data,<br/>recalculate and audit balances, checkpoint"]
    D --> E["4. Replace<br/>refuse if the active WAL has data, copy the active file aside,<br/>rename the staged file into place, check it, undo on failure"]
    E --> G["5. Keep the previous ledger as pre_restore_backup.db<br/>and refresh the app state"]
```

1. **Validate.** The file must exist, start with the `SQLite format 3` header, pass `PRAGMA quick_check` when opened read-only, contain `account`, `transaction_log` and `category`, and have a `user_version` no higher than the app's schema version (`AppDatabase.schemaVersion`). A backup from a newer app is rejected with a message asking you to update.
2. **Stage.** The file is copied into a temporary `restore_*` folder next to the ledger and opened there with the real upgrade path, so older backups are migrated in the copy. The staged copy must pass `quick_check` again.
3. **Device data and balances.** The staged `user_profile` rows are replaced by this device's own rows, so PIN hashes stay paired with the salts in this device's secure storage (a restore never changes who can log in). Diagnostic profiles follow their owners. Balances are then recalculated from opening balances and transactions, with entries written to `balance_audit_log`, and the staged database is checkpointed.
4. **Replace.** The ledger is closed, the restore stops if the active write-ahead log still holds data, stale `-wal` and `-shm` files are removed, the active file is copied to `previous.db` in the restore folder, and the staged file is renamed over the ledger. The new file must pass an integrity check; if it does not, the previous file is put back.
5. **Keep a way back.** After success the previous ledger is kept as `pre_restore_backup.db`. If that final move fails, the previous data stays in the `restore_*` folder and the error message names the path.

**JSON and CSV restores** are different: they import the records into the existing ledger instead of replacing the file. Before importing, the current ledger is copied to `pre_restore_backup.db.pending`, which replaces `pre_restore_backup.db` only after the import succeeds.

**Where backups go.** Settings offers SQLite, JSON and CSV, each as a file you save with the system picker, as a share to another app, or as an upload to the hidden app-data folder of your Google Drive (the app asks Google only for the app-data permission). These files are not encrypted by the app.

**Daily Google Drive backup.** Settings, Google Drive Connection. Once connected, the app stores a database backup when it is unlocked or left and the data changed, and at least once a day when it is used. A phone that is not opened sends nothing. Each phone has one file a day and the last 7 files are kept. An empty phone loads the newest backup as soon as it connects. A phone with other data is asked first, and stores nothing until the user chooses; so two phones can be used in turn, but not at the same time: their entries are not merged.

**Google setup (developer).** Google sign-in works only for an app that is registered: in one Google Cloud project, enable the Google Drive API, set up the consent screen with the scope `.../auth/drive.appdata` and publish it, then create an OAuth client of type Android for every application ID and signing certificate (SHA-1) that is installed. All clients must be in the same project, or they do not share the backups.

**Profiles and PINs.** Do not rely on a backup to carry PINs between devices: restoring keeps the profiles of the device you restore on.

---

## 3. Financial Balance Reconciliation Formulas

All monetary calculations adhere strictly to integer minor units (paise for INR).

### Regular Accounts (Bank, Cash, Savings, Wallet)
$$\text{Current Balance} = \text{Opening Balance} + \sum \text{Income} - \sum \text{Expense} - \sum \text{Outgoing Transfers} + \sum \text{Incoming Transfers} + \sum \text{Received Credit Card Payments}$$

- **Opening Balance**: Maintained explicitly in `initial_balance_minor`. For legacy databases where this column was absent, it is mathematically derived during migration:
  $$\text{initial\_balance\_minor} = \text{balance\_minor} - \text{net\_transactions\_minor}$$
- **Invariant**:
  $$\text{balance\_minor} == \text{initial\_balance\_minor} + \text{net\_transactions\_minor}$$

### Credit Card Accounts
$$\text{Current Balance} = \text{Opening Balance} - \sum \text{Card Purchases} + \sum \text{Settlement Payments Received}$$
$$\text{Available Credit} = \text{Credit Limit} - |\text{Current Balance (when negative)}|$$

- **Debt / Liability**: When `balance_minor < 0`, the outstanding debt is `|balance_minor|`.
- **Settlement**: When an expense transaction is logged from a bank account with `transfer_to_account_id` pointing to the Credit Card, the bank is debited and the credit card liability is credited by the exact same minor units without double-counting expenses in monthly budgets.

---

## 4. Database Schema Evolution (introduced in v14)

These columns and tables were added in schema 14. The current version is `AppDatabase.schemaVersion`; the later upgrade steps are in `lib/core/database/database.dart`.

### Added to `account` Table
- `initial_balance REAL NOT NULL DEFAULT 0.0`: Opening balance in major units.
- `initial_balance_minor INTEGER NOT NULL DEFAULT 0`: Opening balance in integer minor units (paise).

### Added Tables
1. **`backup_metadata`**:
   - `key TEXT PRIMARY KEY`: Attribute name (`backup_created_at`, `app_version`, `db_schema_version`, `backup_format_version`, `preferred_currency`).
   - `value TEXT NOT NULL`: Metadata value.
2. **`balance_audit_log`**:
   - `id INTEGER PRIMARY KEY AUTOINCREMENT`
   - `account_id INTEGER NOT NULL`
   - `timestamp TEXT NOT NULL`
   - `event_type TEXT NOT NULL`
   - `opening_balance_minor INTEGER NOT NULL`
   - `net_transactions_minor INTEGER NOT NULL`
   - `calculated_balance_minor INTEGER NOT NULL`
   - `stored_balance_minor INTEGER NOT NULL`
   - `reconciliation_status TEXT NOT NULL` (`EXACT_MATCH` | `MISMATCH`)

---

## 5. Non-Negotiable Data Protection Rules
1. Never overwrite an active database without first creating a verified safety backup.
2. Never delete the user's original backup file during import.
3. Never execute balance recalculation starting from `0` when opening balances exist.
4. Always delete stale `-wal` and `-shm` files during database replacement.
5. Safely reject any backup whose `user_version` exceeds the application's supported version (`AppDatabase.schemaVersion`).
6. Never expose sensitive financial amounts or balances in application log files.
