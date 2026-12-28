> **Archived report.** This is a historical record written at the time of the work it describes. It may not match the current code; the guides in `docs/guides/` and the code are current.

# Financial data integrity

## Build 96 native upgrade acceptance

The owner reported exact net worth reconciliation with zero-paise difference after the native Build 63 → 96 upgrade, unchanged account and opening balances, and preserved transaction counts and records. Restart passed without data loss. This is owner-executed Android evidence, separate from the automated synthetic fixtures. [Build 96 sign-off](../uat/BUILD_96_UPGRADE_UAT_SIGN_OFF.md)

## Build 92 final acceptance

The owner accepted Build 92 Android balances, net worth, transfers, credit-card reconciliation, and balance preservation through export. Zero-paise evidence remains the automated synthetic financial fixtures. No production-signed upgrade reconciliation has been executed. [Final UAT sign-off](../uat/BUILD_92_UAT_SIGN_OFF.md)

| Fixture | Operation | Observed result |
| --- | --- | --- |
| Savings account with opening balance 5,001 minor units and 10,000 credits of 1 each | Export an active WAL database and restore | One account and all 10,000 rows restored. Sum 10,000, opening balance 5,001 and current balance 15,001. |
| Device-local user with PIN verifier and a second device backup containing an account | Restore | Destination profile and verifier retained. Imported account expected balance 5,000 minor units. |
| Bank, cash and legacy credit accounts with transactions and opening balances | Run the existing v12 through v14 migration fixture and reconcile | Targeted migration fixture passed with opening balances and historical ledger retained. |
| Bank account and credit card with purchases and bill settlements | Reconcile against fixture | Bank balance 4,000,000 minor units. Credit liability −500,000 minor units. |
| Eligible and excluded expenses and deterministic daily allocations | Run calculator and budget-inclusion tests | See host-suite results in the regression report. |

The SQLite tests use the established integer minor-unit reconciliation. Signed-APK installation, restart on Android, complete product workflows and two-device transfer still need independent verification. The checks exercised synthetic data only.

## UAT regression fixtures

November spending of ₹8,000, ₹13,000 and ₹11,000 yields ₹3,000 unused, ₹2,000 overspent, and zero variance respectively. Each December fixture opens at ₹11,000 with zero carry. The 28-, 29-, 30- and 31-day calculations and year transition sum to exactly 1,100,000 paise. An edited transaction marks both affected report months outdated. A subsequent delete marks only its saved month and reconciles the account balance back to zero in the fixture. The WAL fixture still preserves 10,000 transactions and all integer balances.

## Build 80 export integrity follow-up

Deterministic host SQLite WAL fixture. The transfer and card settlement use a separate archived clearing account with ₹3,000 opening funds. The card has a signed ledger balance of −₹2,000 and a displayed liability of ₹2,000.

| Account (minor units) | Opening | Before | After SQLite | After JSON | After CSV |
| --- | ---: | ---: | ---: | ---: | ---: |
| Bank | 2,000,000 | 2,200,000 | 2,200,000 | 2,200,000 | 2,200,000 |
| Cash | 500,000 | 400,000 | 400,000 | 400,000 | 400,000 |
| Savings | 1,000,000 | 1,200,000 | 1,200,000 | 1,200,000 | 1,200,000 |
| Credit card | 0 | −200,000 | −200,000 | −200,000 | −200,000 |
| Archived clearing | 300,000 | 0 | 0 | 0 | 0 |
| Net position | 3,800,000 | 3,600,000 | 3,600,000 | 3,600,000 | 3,600,000 |

These columns reconcile the **active ledger** after each export. CSV is a transaction ledger and omits account balances by design. JSON contains the account amounts. The SQLite copy matched all table checksums outside the backup metadata table. Every active table hash matched through export, cancellation, simulated disk full, an overlapping request, and database reopen. A legitimate income of one paisa posted while the picker was pending stayed in the active ledger. The earlier snapshot still contained exactly six transactions. No real financial data was used.

## Build 86 follow-up

Partner data remains isolated from the personal ledger. The live synthetic protocol test compared exact byte payloads in both slots and preserved the prior snapshot after interruption. This test did not use the Android ledger. This change adds no database migration or installer code. Exact before/after/restart reconciliation for an Android in-place upgrade remains pending on devices and compatible signed APKs.

## Credit card billing feature

Billing separates the existing card liability using estimates. The SQLite fixture reconciles statement close, payments and purchases to zero paise. Closing a statement creates no transaction and leaves the card, payer, opening balances, net worth and available credit unchanged. [Exact reconciliation fixture](CREDIT_CARD_BILLING_TEST_REPORT.md)

## HSBC settlement regression for CC-UI-001-A

The existing SQLite DAO posted each fee-free settlement against a fresh synthetic ₹150,000 bank account and ₹90,344.01 card liability. Every assertion uses integer minor units. The combined net worth stays ₹59,655.99 through each case. The DAO creates one transfer entry, preserves both opening balances, and creates no expense. Deleting each payment restores the exact starting balances. Editing and backdating case A also reconciled to zero paise.

| Case | Payment | Billed | Unbilled | Outstanding | Remaining limit | Paying bank | Credit balance |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| A | ₹10,000.00 | ₹45,461.00 | ₹34,883.01 | ₹80,344.01 | ₹21,655.99 | ₹140,000.00 | ₹0.00 |
| B | ₹55,461.00 | ₹0.00 | ₹34,883.01 | ₹34,883.01 | ₹67,116.99 | ₹94,539.00 | ₹0.00 |
| C | ₹60,000.00 | ₹0.00 | ₹30,344.01 | ₹30,344.01 | ₹71,655.99 | ₹90,000.00 | ₹0.00 |
| D | ₹90,344.01 | ₹0.00 | ₹0.00 | ₹0.00 | ₹102,000.00 | ₹59,655.99 | ₹0.00 |
| E | ₹95,000.00 | ₹0.00 | ₹0.00 | ₹0.00 | ₹102,000.00 | ₹55,000.00 | ₹4,655.99 |

Enabling and disabling billing left account rows and transaction history identical after excluding the intended configuration column. These are host results. [Android acceptance matrix](CC_UI_001_REGRESSION_REPORT.md)
