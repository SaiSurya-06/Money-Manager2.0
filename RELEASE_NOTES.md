# Money Manager 1.1.4

## New in this release

- **Assistant.** Ask about your own money and add a record by typing it. It works on the phone without any key; connect your own AI service key for fuller answers (see the Privacy page for what is then sent). You can give the assistant a name.
- **New look** for every screen, in dark and light, and for the home screen widget.
- **Google Drive backup (optional).** Connect once in Settings. Your data is then stored in your own Google Drive when it changes and at least once a day when you use the app, and comes back when you connect on a new phone.
- **Restore.** JSON and CSV restores keep old amounts, and say how many records they restored or why they failed.
- **Partner Sharing:** the partner's transactions can be filtered.
- **Net worth** shows what is left after credit card dues underneath it.
- **Screenshots and screen sharing** are allowed. Anything on screen, including balances, can be captured.

**Totals may look different after updating.** Expenses no longer counts a credit card bill payment on top of the purchases it pays for, so Expenses and Net Flow can change. None of your entries are removed.

**Updating from Build 117:** make a backup first, then install over your current app. Do not uninstall it.

## Which build updates your existing app in place

Android decides this from the application ID and the signing certificate, not from the app name.

- **Build 117 is installed (application ID `com.example.money_manager`):** only the APK released with the application ID `com.example.money_manager`, signed by Build 117's original certificate, installs over it and keeps your data. The release workflow has no default ID; the person running it must choose `com.example.money_manager` for this build.
- **The `com.saisurya.moneymanager` build** is a separate app. It installs next to the old one with no data. Do not uninstall the old app until you have exported a backup from it and restored that backup in the new app.
- The attached `.metadata.txt` file of each release shows the application ID (`package: name=...`); check it before installing.

## Financial correctness (1.1.4 candidate)

- Deleting a category never reassigns transactions automatically; choose Archive, Uncategorized or a specific category.
- Money Map calendar amounts read ₹1.3K, ₹1.5L and ₹1Cr correctly, and an overspent balance shows the days needed to recover.
- Account transfers are shown as Transfer with no spending category; older transfers are corrected on first launch without changing any amount or balance.

## Credit cards and Money Map

- Configure statement and payment due days per card. See billed and unbilled amounts, oldest unpaid due date and segmented utilization on Accounts.
- Track spending and forecasts within each budget month, see daily rollover and open contextual guidance.
- Card payments adjust liability through the existing settlement flow without counting as new spending.

## Sharing and backups

- Partner Sharing verifies snapshot completeness before publishing and keeps the last verified snapshot if a transfer is interrupted.
- SQLite and JSON backups preserve billing configuration. CSV remains a ledger export. Store exported financial records privately.

## Updating from Build 63

Build 96 was verified by the owner as an Android in-place upgrade from published Build 63. Login, balances, transaction history and net worth were preserved after upgrade and restart. Install the official APK using Android’s installer. Keep an independent backup of your financial records before updating.

Installations using the retired signing certificate need a separately verified backup-and-restore migration. Keep the original installation and its data while verifying that migration. [Compatibility and legacy migration guide](docs/reports/release/ANDROID_UPGRADE_COMPATIBILITY_REPORT.md)

---

## Historical v2.0 notes


**Release Date**: November 14, 2026  
**Build Target**: Android (Production Release Ready)

---

## What's New in Version 2.0

### 1. Mathematical Accuracy & Precision
- Completely overhauled core balance engine to use exact integer minor units (paise/cents).
- Rounding artifacts and fractional penny errors have been permanently eliminated.

### 2. Account Archiving & Historical Preservation
- You can now archive accounts you no longer actively use without losing your historical ledger data.
- Accounts with existing transactions are safely protected against accidental deletion.

### 3. Dedicated Credit Card Features
- Set your credit limit, track available credit in real time, and monitor your statement billing cycle and due date.
- Paying off your credit card bill no longer double-counts as an expense against your monthly budget.

### 4. Smarter Quick-Add Templates
- Quick templates in the Ledger now clearly display the destination account, amount, and category before you log them.
- Tapping a template opens the transaction form pre-filled so you can review details before confirming.

### 5. Money Map Daily Spending Calendar
- Track your safe-to-spend allowance on a daily basis.
- Under-spending rolls over automatically to future days, and over-spending adjusts your remaining daily allowance.
- Switch seamlessly between Calendar Grid and Agenda List views.

### 6. "Deduct from Budget" Toggle
- Reimbursable work expenses, capital purchases, or debt repayments can now be excluded from your monthly budget tracking with a single toggle, while remaining part of your overall financial analytics.

### 7. Automated Monthly PDF Reports
- On the 1st of every month, Money Manager automatically compiles two comprehensive PDF reports:
  1. *Monthly Income & Expense Analysis*
  2. *Monthly Budget Performance & Rollover Report*
- Browse past reports, view SHA-256 integrity checksums, and share them directly from the app.
