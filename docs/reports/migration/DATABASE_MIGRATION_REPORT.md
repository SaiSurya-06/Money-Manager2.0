> **Archived report.** This is a historical record written at the time of the work it describes. It may not match the current code; the guides in `docs/guides/` and the code are current.

# Database migration report

Schema 16 → 17 adds nullable `account.billing_configuration TEXT`. The upgrade and fresh-create paths agree. Existing account rows retain all other columns byte-for-value at SQL row level in the migration fixture. The step uses the existing SQLite upgrade transaction and fails if the alter fails. Existing opening balances, archived flags, legacy card inputs, limits and posted movements are preserved.

SQLite snapshot and restore preserve the new field. JSON keeps the account rows compatible with older readers and adds optional top-level metadata. Current restore validates metadata and joins it to existing backed-up account IDs before replacement. Legacy JSON with no metadata restores the amount and leaves billing unconfigured. CSV stays unchanged.

[Billing and backup tests](../testing/CREDIT_CARD_BILLING_TEST_REPORT.md)
