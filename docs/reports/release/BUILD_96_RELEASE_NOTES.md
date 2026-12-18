> **Archived report.** This is a historical record written at the time of the work it describes. It may not match the current code; the guides in `docs/guides/` and the code are current.

# Money Manager 1.1.2 — Build 96

## Credit cards and Money Map

- Configure statement and payment due days per card. See billed and unbilled amounts, oldest unpaid due date and segmented utilization on Accounts.
- Track spending and forecasts within each budget month, see daily rollover and open contextual guidance.
- Card payments adjust liability through the existing settlement flow without counting as new spending.

## Sharing and backups

- Partner Sharing verifies snapshot completeness before publishing and keeps the last verified snapshot if a transfer is interrupted.
- SQLite and JSON backups preserve billing configuration. CSV remains a ledger export. Store exported financial records privately.

## Updating from Build 63

Build 96 was verified by the owner as an Android in-place upgrade from published Build 63. Login, balances, transaction history and net worth were preserved after upgrade and restart. Install the official APK using Android’s installer. Keep an independent backup of your financial records before updating.

Installations using the retired signing certificate need a separately verified backup-and-restore migration. Keep the original installation and its data while verifying that migration. [Compatibility and legacy migration guide](ANDROID_UPGRADE_COMPATIBILITY_REPORT.md)
