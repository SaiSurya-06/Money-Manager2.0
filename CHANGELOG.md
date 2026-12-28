# Money Manager — Production Changelog

All notable changes to the Money Manager application are documented in this file.
The project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

Entries are newest first. Headings use the application version from `pubspec.yaml` (currently 1.1.4) or a build number. The entry labelled `2.0.0-prod` below is the November 2026 feature release (F01 to F08); its label predates the 1.1.x numbering, and the version in `pubspec.yaml` is the one that counts.

---

## Unreleased: daily Google Drive backup

- **Changed**: net worth is the total of the account balances without credit cards, as in Build 117; goals and debts are not added or subtracted. The amount left after card dues is shown under it.
- **Changed**: release builds allow screenshots, screen recording and screen sharing. The recent-apps card stays blank on Android 13 and newer.
- **Changed**: the Privacy page now describes the AI assistant and what it sends (effective 28 December 2026), and the release notes list the new features.
- **Added**: connect Google Drive once in Settings and the data is stored there when it changes and at least once a day when the app is used. The last 7 files are kept. A new phone loads the data as soon as it connects.
- **Added**: when another phone stored newer data, the app asks whether to load it or to keep this phone's data. Nothing is overwritten before that.
- **Fixed**: the Google connection was forgotten at every start of the app.
- **Fixed**: a restore brings the currency of the data with it, so rupees restored on a new phone are not shown as dollars.

## Unreleased: new look

- **Changed**: the confidence and model lines under an AI answer are hidden behind a Details button.
- **Changed**: every screen in dark and light, the start screen and the home screen widget have one new look: a full-width top with the page's lead figure, frosted glass, soft light, one set of text sizes and even spacing. What the app does and how it calculates is unchanged.
- **Changed**: on low screens (a phone on its side, a small phone, large text) the top of the Ledger, Partner Sharing, Advanced Analytics and the User Guide scrolls away with the list. The list could not be reached there before, or hardly.
- **Changed**: destructive actions are red, charts of the Trends and Category Timeline tabs start at zero, and icon buttons without a name got one for screen readers.

## Unreleased: audit v2.0 remediation

- **Changed**: the Android release workflow has no default application ID; `RELEASE_NOTES.md` says which build updates Build 117 in place.
- **Added**: CI builds a shrunk (R8) release APK with a throwaway key on every push, runs the 50,000-row ledger timing test in its own job, and keeps debug artifacts for 3 days.
- **Changed**: the Privacy page, README, in-app guide, backup and CI guides and the known-issues list now describe what the code does. Historical reports under `docs/reports/` are marked archived.
- **Fixed**: notifications use a monochrome icon and show amounts with the currency symbol; the permission is asked once after sign-in even when the daily reminder is off.
- **Fixed**: date range pickers are readable in the light theme; More cards, toasts and counters are announced by screen readers; form dropdowns fit large text.
- **Removed**: unused packages (`cupertino_icons`, `animations`), eleven unused source files and the unused bank statement import.
- **Changed**: stricter lints (strict casts and inference, curly braces).

---

## 1.1.4 — financial correctness stabilization (candidate)

- **Fixed**: deleting a category no longer silently moves its transactions to the first category. Deleting an in-use category now asks to archive it (default), move records to a protected Uncategorized category, or move them to a compatible category; archived categories can be restored.
- **Fixed**: Money Map calendar showed `1.3T` for ₹1,300; amounts now use Indian compact units (₹1.3K, ₹1.5L, ₹1Cr) and expose the full amount to accessibility.
- **Fixed**: internal account transfers no longer carry an income or expense category. Existing confirmed transfers are corrected once on upgrade or restore; balances, amounts and dates are unchanged.
- **Added**: Money Map shows how many days of allowance are needed to recover an overspent balance, and when it cannot recover within the month.
- **Schema**: version 20 (additive `category.is_archived`, `category.is_system`).
- Reports: `docs/reports/stabilization-2026-12/`.

## Build 96 production candidate

- Verified Build 63-compatible production signing and the owner’s native Android upgrade, including 8/8 checks and zero-paise net worth reconciliation.
- Final production-signed regression and owner publication approval remain pending.

## Build 92 functional acceptance

- The repository owner passed all 11 consolidated credit-card scenarios and all 15 application checks on Android. Build 92 is the frozen functional baseline.
- The production release remains on hold for integration approval, signing continuity and native Android upgrade verification.

## Accounts utilization rendering

- Give the billed and unbilled utilization fills the full track height so both colors paint.

## Credit card billing cycle

- Configure estimated statements and following-month due days per card.
- See billed, unbilled and overdue amounts alongside the existing outstanding and available credit.
- Preserve unpaid statement dates and allocate posted credits to the oldest statement first.
- Preserve the billing setup in SQLite and JSON backups.

## Partner Sharing and native Android upgrades

- Verify staged partner snapshots by room and sender, and require legacy upload read-back before confirming success.
- Keep retryable partner errors and previously verified snapshots visible without changing personal ledger records.
- Validate Partner Sharing host setup before sending financial data. Report actionable deployment and snapshot failure stages.
- Remove the App Updates settings panel and custom APK installer. Android handles installation of manually downloaded, compatible APKs.
- Set explicit version codes, verify APK package metadata and checksums, and support protected, dedicated internal signing.

## Build 80 UAT follow-up

- Separate export from application database initialization and reconciliation. SQLite, JSON and CSV now read stable copies of the ledger.
- Use lighter scrolling cards, lazy category budget rows and off-isolate processing for large recurrence projections.
- Add a reusable budget guide and accessible financial explanations in Money Map.
- Build an isolated Android profile APK for performance UAT.

## Failed UAT follow-up

- Separate SQLite snapshot, validation and Android handoff errors. Recover legacy missing category IDs on the export copy while preserving the active ledger.
- Keep rollover within its calendar month. Show available spending today separately from planned and unallocated income.
- Distinguish future projections from recorded spending and mark edited historical reports outdated.

## Earlier stabilization candidate (undated)

- Defer reminder scheduling and report catch-up outside initial app launch.
- Reduce repeated Money Map reads and refreshes, and show spending, remaining amounts, and daily details together.
- Keep partner sync pending or failed when the other snapshot is missing, and verify legacy upload assembly.
- Save, share and upload validated SQLite snapshots that include committed WAL transactions.
- Verify signed internal Android candidates and enforce a release version code above the distributed baseline.

## [2.0.0-prod] - 2026-11-14

### CRITICAL: Financial Precision & Database Migration (F01)
- **Added**: Centralized `Money` utility class (`lib/core/utils/money.dart`) implementing exact integer minor-unit financial arithmetic (paise/cents/sats) to eliminate IEEE 754 floating-point inaccuracies.
- **Added**: Support for ISO currency exponents (e.g. JPY=0, USD/INR=2, BHD=3), deterministic half-up rounding, percentage calculations, Martin Fowler remainder-preserving allocation, and exchange rate conversion.
- **Added**: Database Schema Migration v13 (`lib/core/database/database.dart`) with `balance_minor`, `amount_minor`, `limit_amount_minor`, `target_amount_minor`, `spending_limit_minor`, `is_archived`, `archived_at`, `billing_cycle_start_day`, `statement_due_day`, `minimum_due`, `minimum_due_minor`, `is_budget_included`.
- **Added**: `migration_audit` table verifying record count parity before and after schema upgrades.
- **Added**: Pre- and post-migration balance validation routines ensuring zero data loss.
- **Updated**: Models (`Account`, `Transaction`, `Budget`, `SavingsGoal`, `DebtLoan`, `TransactionTemplate`) with exact minor-unit getters and backward-compatible mapping.
- **Updated**: `CurrencyFormatter` to format directly from integer minor units.

### CRITICAL: Account Archiving & Safe Deletion (F02)
- **Added**: Safe account lifecycle management (`is_archived: 0 | 1`, `archived_at`).
- **Added**: Guarded deletion in `AccountDao`: accounts with existing transactions cannot be deleted; attempting deletion throws `StateError` and prompts the user to archive instead.
- **Added**: Active vs Archived account filter chips and banners in `AccountsPage` (`lib/pages/accounts/accounts_page.dart`).
- **Added**: Dedicated `[ARCHIVED]` status badge on `AccountCard`.
- **Added**: Archive and restore toggle buttons with transaction safety warnings in `AccountForm`.

### HIGH: Credit Card Management & Non-Duplicate Accounting (F03)
- **Added**: Full Credit Card account attributes: `limitAmount` / `limitAmountMinor`, `availableCredit` / `availableCreditMinor`, `billingCycleStartDay` (1–31), `statementDueDay` (1–31), and `minimumDue` / `minimumDueMinor`.
- **Added**: Credit limit, available credit gauge, billing cycle start day, due day, and minimum due form fields in `AccountForm`.
- **Added**: Two-tab ledger view in `AccountTransactionsPage`: `All Activity` vs `Payment History`.
- **Added**: Non-duplicate settlement accounting: credit card bill payments use `is_budget_included = 0` (or `type == 'transfer'`), extinguishing credit card liability without duplicating monthly budget expense deductions.

### HIGH: Ledger Quick Templates with Account Name (F04)
- **Updated**: Quick-Add Template cards in Ledger (`lib/pages/transactions/transactions_page.dart`) displaying template title, formatted amount, category with icon and color, transaction type badge, and associated account name.
- **Added**: Two-step tap workflow: tapping a template opens `TransactionForm` pre-filled with title, amount, category, account, type, and current timestamp for user verification before persisting.
- **Added**: Dedicated `Quick Log` action for one-tap entry with instant confirmation toast showing account name and amount.
- **Added**: Graceful fallback: warning banner and prompt if the associated account has been archived or deleted.

### HIGH: Money Map Daily Spending Calendar with Rollover (F05)
- **Added**: `DailySpendingCalculator` engine (`lib/core/analytics/daily_budget_calculator.dart`) computing base daily allowances, chronological rollover accumulation/reduction, and daily spending using exact minor units.
- **Added**: Remainder distribution algorithm ensuring sum of daily allowances exactly equals monthly budget.
- **Added**: Interactive `DailySpendingCalendar` widget (`lib/pages/budgets/widgets/daily_spending_calendar.dart`) with Month selector, Category filter chips, Monthly Summary card, 7-column Calendar Grid, and Agenda List view toggle.
- **Added**: Day detail bottom sheet displaying Base Allowance, Carried In, Total Available, Eligible Spent, Carried Out, and associated transaction logs.
- **Added**: Integration into Money Map tab (`BudgetsPage`) and `TrackTab`.

### HIGH: Yes/No Budget Deduction During Transaction Entry (F06)
- **Added**: `is_budget_included` toggle ("Deduct from Budget") in `TransactionForm` with subtitle explanation, default `true`, visible exclusively for expense transactions.
- **Updated**: `BudgetsNotifier` SQL queries selecting only expenses where `COALESCE(is_budget_included, 1) = 1` for category budgets, thresholds, and rollovers.
- **Added**: `[NO BUDGET]` visual badge in `TransactionListItem` (`lib/pages/transactions/transaction_list_item.dart`).
- **Ensured**: Excluded expenses remain fully tracked in account balances, total financial spending, net income, and cash flow.

### HIGH: Automated Monthly PDF Reports (F07)
- **Added**: `MonthlyPdfReportService` (`lib/core/services/monthly_pdf_report_service.dart`) generating exactly two A4 PDF documents on the 1st of every month:
  1. `Money_Manager_Income_Expense_Report_YYYY-MM.pdf` (Executive Summary, Category/Account Income Analysis, Category/Top 5 Expense Analysis, Account Summary, Observations).
  2. `Money_Manager_Budget_Report_YYYY-MM.pdf` (Budget Summary, Category Adherence Table, Daily Rollover Analysis, Adherence Recommendations).
- **Added**: SQLite tracking table `report_history` recording report type, month, file path, size, SHA-256 checksum, and auto vs manual status.
- **Added**: Background catch-up check on app launch generating missed previous-month reports.
- **Added**: Notification alert (`showMonthlyReportAlert`) upon report generation.
- **Added**: `MonthlyReportsPage` (`lib/pages/more/monthly_reports_page.dart`) in More navigation for viewing, sharing, and manual historical regeneration.

### CRITICAL: Backup, Restore, Database Migration & Financial Balance Integrity (F08)
- **Resolved**: Critical defect where importing database backups on newer APKs erased opening balances and altered financial positions.
- **Added**: Full mathematical balance reconciliation in `AppDatabase.recalculateAllBalances` and `_migrateToV14`:
  $$\text{balance\_minor} == \text{initial\_balance\_minor} + \text{net\_transactions\_minor}$$
  Ensures opening balances and un-transacted initial balances are never reset to ₹0.
- **Added**: Database Schema v14 introducing `initial_balance` (REAL) and `initial_balance_minor` (INTEGER) to `account` table, `backup_metadata` table, and `balance_audit_log` table.
- **Added**: 5-step staged restoration pipeline in `BackupService` (`lib/core/backup/backup_service.dart`):
  1. Pre-validation: SQLite header check, `PRAGMA quick_check`, schema version verification (rejecting unsupported newer versions `> 14`), and core tables check.
  2. Active safety backup: Checkpoints active database (`PRAGMA wal_checkpoint(TRUNCATE)`) and preserves `money_manager_pre_restore_safety_backup.db` with rollback capability.
  3. Staged isolated restoration: Restores candidate backup in `temp_restore_stage.db`, applies migrations, reconciles balances, and audits integrity.
  4. Atomic replacement: Closes active database, purges active `-wal` and `-shm` residue to prevent stale WAL replay, atomically replaces `money_manager.db`, and reconnects.
  5. Confirmation: Returns detailed `RestoreResult` and triggers Riverpod provider reloads (`accountsProvider`, `transactionsProvider`, `budgetsProvider`, `authProvider`, etc.).
- **Added**: Safe WAL checkpointing before local and Google Drive database exports ensuring exported backups capture all uncheckpointed transactions and balances.
- **Added**: SHA-256 checksum generation and validation on export and restore.
- **Added**: `BACKUP_RESTORE_MIGRATION_GUIDE.md` detailing operational procedures, reconciliation formulas, and zero-loss guarantees.

### Quality Assurance & Testing
- **Added**: Comprehensive test suites in `test/unit/`:
  - `money_precision_test.dart`
  - `migration_v13_test.dart`
  - `account_archiving_test.dart`
  - `credit_card_management_test.dart`
  - `quick_templates_test.dart`
  - `daily_budget_rollover_test.dart`
  - `budget_inclusion_test.dart`
  - `monthly_pdf_reports_test.dart`
