# Credit card billing rules and baseline audit

The stabilization head matched manually accepted Build 88, commit `5b70bddbfd151b3fc35567ea59d385c48fbf7edc`. The feature uses its own branch.

## Existing ledger

- SQLite `account.balance_minor` is the signed current balance. Opening balance and posted transaction effects establish it. Credit limit, minimum due and the legacy cycle and due day fields already exist. The latter two are display hints with no historic effective dates or statement allocation.
- TransactionDao updates both accounts atomically for transfers. Legacy settlement notes can identify a destination for older rows. A settlement decreases the paying account and credits the card. Money Map already excludes settlements as spending. Split children are allocations and only the parent affects balances. Refunds have no explicit link to a purchase and use posted credit semantics. Recorded recurring entries affect the ledger once. Forecast occurrences are separate.
- The accounts provider supplies current balances. Account details, the dashboard and net worth already consume the ledger. Archiving preserves accounts, configuration and history. Existing reminder and minimum-due behavior is independent.
- SQLite backs up all tables, JSON exports raw selected rows, and CSV exports the transaction ledger. SQLite and JSON restore flow through their existing routines. Partner Sharing applies existing account consent and transaction privacy filters. Billing metadata has no role in the shared view.

## Estimates

- A month closes on the configured statement day, clamped to its last calendar day. The close includes all transactions on that date. The next cycle begins the day after close. Due day uses the following calendar month, also clamped.
- Initial activation takes an explicit split as of the activation date. Enter the oldest known due date when billed liability is positive. Zero opening liability needs no split. Pre-activation corrections adjust that initial position. New transactions dated after activation are replayed from the existing ledger.
- Credits and settlements first reduce the oldest unpaid billed estimate, then unbilled, then become credit. There is no explicit purchase link for refunds. Charges use any available credit before increasing unbilled. Future-dated entries already posted in the ledger are included in the current unbilled/credit allocation after today's closes.
- Schedule edits take effect the next local calendar day. Previously closed estimates keep their original due dates. Disabling hides the estimate and retains its history. Re-enabling resumes that history. Estimates use recorded local calendar dates and reflect corrections to underlying transactions. They can differ from issuer statements.
- Payment allocation is a presentation rule. Only the ledger can change balances, net worth, credit limit, available credit and budget expenses. A billing calculation never posts or writes a financial transaction.
