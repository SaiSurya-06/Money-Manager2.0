> **Archived report.** This is a historical record written at the time of the work it describes. It may not match the current code; the guides in `docs/guides/` and the code are current.

# Database export and restore

The candidate creates a private temporary SQLite snapshot using `VACUUM INTO` with SQLite 3.27 or newer. On older engines it requires a rollback-journal mode and protects a single-file copy with an exclusive SQLite transaction, restoring the previous WAL mode if it was changed. Metadata is written to the isolated copy. Structural and foreign-key checks, essential-table and schema checks, row counts, file size and SHA-256 run before export handoff.

Settings offers Save File, Share File and Google Drive. Save File passes bytes to the Android document picker, which writes through the selected content provider. The pre-wipe action uses the same Save File path and requires successful save before proceeding to PIN confirmation. Share completion indicates platform handoff. The receiving app controls whether to persist its copy. The service removes its temporary workspace after handoff. SQLite exports contain unencrypted financial data.

Five backup/migration tests passed in the targeted Flutter FFI run. The WAL round trip preserved 10,000 one-minor-unit transactions, 5,001 minor units of opening balance and 15,001 minor units of current balance. It also proved that export did not write metadata to the active database. The existing restore test preserved the destination profile ID and PIN verifier. The existing migration, credit settlement, and corrupt/newer-file validation tests also passed.

The original Android error and stack trace, older Android SQLite fallback, fresh and migrated device exports, destination cancellation and failure, and live Google Drive and sharing remain unverified on Android. A structurally invalid ledger is rejected. Any existing foreign-key inconsistency requires its own data-preserving remediation.

## Reopened after Android UAT

The screenshot records the failure toast. It cannot supply the original exception, stage, Android API level, SQLite version, storage, or picker result. The Cloud session had no attached Android device or appropriate emulator. Live Save, Share and Drive remain blocked for verification.

The candidate reports workspace, snapshot, integrity, picker, share and Drive failures by stage. Debug logs record the exception class and stack without exception payloads or financial data. A SQLite engine failure on the preferred snapshot path can fall back to a locked standalone copy. The share plugin copies input into its own FileProvider cache and grants the receiver access, so disposing the export workspace after handoff does not remove the receiver's file. The system document picker owns the destination write. Cancellation is separate from error.

A fixture reproduced missing category references with real transaction and account values. Export reconstructs missing category IDs on the copy and then validates the copy. Unresolved account references still fail. This avoids inventing financial accounts or discarding rows. The new fixture also checks that a failed export leaves the active transaction and balance intact.

## Build 80 export side-effect report

SQLite, JSON and CSV take a point-in-time copy before formatting or handing off to the destination. A distinct read-only connection performs the preferred SQLite snapshot. No normal database open, initialization, migration, restore, or reconciliation is called by the export. On older engines, the fallback uses the existing open ledger for a locked file copy and restores WAL mode where applicable. It stops if the ledger has yet to be opened. Backup metadata and the previously authorized missing-category reconstruction run on the isolated copy. JSON and CSV serialize a separate read-only snapshot, with formatting off the UI isolate.

The cold synthetic legacy fixture remained schema version 15 after JSON export. The WAL and integrity fixture covered the three formats, mocked picker save and cancellation, mocked share cancellation, simulated Drive upload and disk full, concurrency and database reopen. Existing tests cover restore and a 10,000-row WAL snapshot. Actual Android write/share behavior, original balance change, older-device fallback and live Drive remain pending. See the exact reconciliation.
