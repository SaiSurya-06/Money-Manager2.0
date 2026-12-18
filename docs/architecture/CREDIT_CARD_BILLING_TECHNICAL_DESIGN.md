# Credit card billing technical design

The update derives billing estimates from the account's persisted opening balance and existing posted transactions. Account balance remains authoritative. A failed reconciliation hides the split and asks the user to review the ledger.

## Data and lifecycle

Schema 17 adds one nullable `account.billing_configuration` column. It stores the activation date, explicit initial split, first unpaid due date and effective-date schedule history. Existing billing day fields remain available as form defaults. They do not auto-enable estimates. There are no statement tables or posted statement transactions. Pausing retains configuration and rule history.

`CardBilling` groups relevant ledger movements by calendar day, applies posted credits in stable transaction order, closes cycles by rule and carries unpaid estimates forward. At close it records an in-memory estimate of the total then due. The payment FIFO uses statement order. The displayed deadline is the earliest unpaid due date. Today includes close-day entries; a new schedule becomes effective the next day. Dates preserve their recorded calendar components. Older history edits can recalculate estimates while previously generated due dates follow the historical rules.

The details screen watches ledger and account providers. Billing runs in a worker isolate and refreshes when the ledger changes. The overview and details share a calendar provider that rolls to the next local date at midnight and rechecks the date on app resume. There is no scheduled statement job, clock-triggered write or cross-device statement reconciliation. Issuer posting cutoffs and exact statement balances are beyond the feature's evidence.

## Persistence and boundaries

`AccountDao` checks the current account and recalculates the activation amount inside the save transaction before accepting a changed split. A separate, explicit account balance edit retains the existing ledger workflow. Details display uses the existing currency formatter. Billing settings are excluded from Account's JSON/share map. SQLite preserves the column. JSON stores it in an optional top-level `credit_card_billing` array so older JSON readers can still import the financial rows. CSV stays a transaction ledger.

Most implementation changes are under `lib/core/credit_cards`, `lib/providers/card_billing_provider.dart`, `lib/models/account.dart`, `lib/pages/accounts`, `lib/core/database` and `lib/core/backup/backup_service.dart`. The Money Map info widget supplies the shared accessibility pattern. The existing dashboard net-worth, budget recognition, transaction posting and Apps Script code were not changed.

[Business rules and baseline audit](../business-rules/CREDIT_CARD_BILLING_BUSINESS_RULES.md) · [Test report](../reports/testing/CREDIT_CARD_BILLING_TEST_REPORT.md)
