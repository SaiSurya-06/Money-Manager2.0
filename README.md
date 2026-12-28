# Money Manager

A personal finance app for Android that keeps your money records on your phone and works without an internet connection. Google Drive backup, partner sharing and the AI assistant are optional and use the network only when you turn them on. There is no analytics or advertising. See the [privacy page](PRIVACY.md).

**[Download the latest version](https://github.com/SaiSurya-06/MoneyManager-App/releases/latest)** (Android 8.0 or newer). Already have the app? Make a backup first, then install over it. Do not uninstall it.

---

## New in version 1.1.4

- **Assistant.** Ask about your own money, or add a record by typing it. It works on the phone without any key; connect your own AI service key for fuller answers. You can give it a name.
- **New look** on every screen, in dark and light, and on the home screen widget.
- **Google Drive backup.** Connect once; your data is saved to your own Google Drive and comes back on a new phone.
- **Screenshots and screen sharing** are allowed.
- **Restore** from JSON and CSV keeps old amounts and says what happened.
- **Net worth** also shows what is left after credit card dues.
- **Partner Sharing:** filter your partner's transactions.

**Totals may look different after updating.** Expenses no longer counts a credit card bill payment on top of the purchases it pays for, so Expenses and Net Flow can change. None of your entries are removed.

The `web` and `windows` folders are unmodified Flutter templates that are not built, tested or supported.

---

## Technical Stack & Libraries

- **Framework:** Flutter & Dart (sound null-safety)
- **Local Storage:** SQLite via `sqflite` (utilizing the DAO design pattern)
- **State Management:** Riverpod (`flutter_riverpod`)
- **Routing & Navigation:** `go_router` (incorporating automatic auth state redirection)
- **Local Push Notifications:** `flutter_local_notifications` (with timezone-aware scheduling)
- **Charts & Visualizations:** `fl_chart` (interactive charts)
- **Animations:** Curved animations, animated counters and staggered overlays.
- **Biometric Security:** `local_auth` (Fingerprint/Face unlock integration)

---

## Features

### 1. Authentication & Security
- **PIN Setup & Login:** First launch prompts for name, currency, and a 4-digit PIN. The PIN is stored only as a salted PBKDF2-HMAC-SHA256 hash, with the salt kept in Android secure storage. Five wrong attempts lock the profile for 30 minutes.
- **Biometrics:** Enable biometric unlocking from settings. Uses `local_auth` to authenticate biometrically when launching the application.
- **Protected Routes:** Automatic checks redirect unauthenticated sessions to `/login` and unconfigured sessions to `/pin-setup`.

### 2. Multi-Account Management
- Create, read, update, and delete accounts (types: *Bank, Cash, Credit Card, Savings, Investment*).
- Grid layout with account summaries, balances and credit card billing details.
- Per-account privacy switch to include/exclude the account from data sharing packages.

### 3. Local Ledgers (Transactions)
- CRUD operations for expense, income, and transfer logs.
- Transfers debit the source account and credit the target account.
- **Recurrence engine:** Set recurrence frequency (daily, weekly, monthly, yearly) and end dates to dynamically project future transactions up to a 12-month horizon.
- **Privacy switches:** Hide individual transactions by marking them private.

### 4. Budgets & Notifications
- Set category budget limits for the current month.
- **Real-Time 80% and 100% Alerts:** Adding/modifying expenses checks limits. Crossing 80% or 100% of a budget category fires an immediate local push notification and an in-app warning.
- **Daily Reminders:** Timezone-aware alarms schedule a daily logging reminder (default: 8 PM, configurable in Settings).

### 5. Analytics Dashboard
- **Net Worth Line Chart:** Visualizes net worth trend line over 30 days.
- **Monthly Bars Chart:** Side-by-side comparisons of monthly income vs expenses.
- **Donut Chart:** Expense percentage breakdown by category.
- **Calendar View:** Highlights dates with recorded transactions and pops up daily transaction summaries.

### 6. Portable Partner Sharing
- **Partner sync (optional):** Encrypted snapshots of shared accounts are exchanged through a sync server that you run yourself: a Google Apps Script web app (`assets/gas_sync_template.js`) or the Node.js server in `sync-server/` (see `sync-server/README.md`). The partner's snapshot is read-only. Accounts and transactions marked private are never included.
- **Invite code:** Creating a room produces an invite code (the server address, room, slot and encryption secret, gzipped and Base64Url encoded) that is shown as text and as a QR code. Your partner joins by pasting or scanning it. Treat the code as a secret. The app can test the connection to a server address and can disconnect from a room.
- There is no offline snapshot export or import: both phones need to reach the same sync server.

### 7. Assistant
- Ask about balances, spending, budgets, goals, bills and debts from your own records, and open a note on how sure the answer is.
- Add a record by typing it, for example the amount and what it was for; the category is suggested, it asks about anything missing, and you can change or undo the record after it is saved.
- Keeps separate chats. Works without a key; with your own AI service key, answers are fuller and you control whether your figures are shared.

### 8. Backup and Restore
- **Google Drive (optional):** saved automatically after changes and at least once a day when you use the app. The last 7 copies are kept.
- Manual backups and exports: SQLite, JSON and CSV.

### 9. Planning
- **Money Map:** a monthly plan with a daily safe-to-spend figure.
- Savings goals, debts and loans, credit card statement and due dates, and monthly reports.

---

## Database Schema (SQLite)

The SQLite database (`money_manager.db`, schema version 25) is shared by all profiles on the device. Core tables:
- **`user_profile`**: Holds user settings, preferred currency, theme preference, PIN hashes, biometrics configs, and reminder configurations.
- **`account`**: Holds financial accounts metadata, color tags, icons, balances, and public sharing permissions.
- **`category`**: Custom and seeded default transaction categories (Food, Rent, Salary, Transport, etc.).
- **`transaction_log`**: Contains the transaction history list with recurrence rules, amounts, types, and privacy flags.
- **`budget`**: Tracks monthly category spending limit amounts.
- **`partner_snapshot`**: Holds imported partner snapshots labeled by custom name and theme color.

Other tables include `savings_goal`, `debt_loan`, `filter_preset`, `transaction_template`, `health_score_history`, `sync_queue`, `diagnostic_profile`, `intelligence_report_history`, `weekly_checkins`, `planning_meta`, `monthly_report_catalog`, `report_history`, `backup_metadata`, `balance_audit_log` and `migration_audit`. See `lib/core/database/database.dart` for the authoritative schema.

---

## Build & Run Instructions

Ensure your local Android development environment is configured. You need the Android SDK platform 35 and OpenJDK 17 installed.

The Android application ID is `com.saisurya.moneymanager` (debug builds add `.debug`, internal builds add `.internal`). Earlier public builds (Build 117 and before) used `com.example.money_manager`. An APK with the new ID cannot update them in place: use Backup in the old app, install the new app, then use Restore and set your PIN again. To update Build 117 in place, build with `-PreleaseApplicationId=com.example.money_manager` and sign with the original release key (the CI release job requires you to choose this explicitly with its `release_application_id` input; there is no default). The Android class package stays `com.example.money_manager` for that reason.

### Pre-requisites (Environment Setup)
- Flutter **3.27.4** (stable; the version CI uses, see `FLUTTER_VERSION` in `.github/workflows/flutter_ci.yml`) with Dart 3.6 or newer.
- OpenJDK 17 and the Android SDK (platform 35, build tools 34.0.0, NDK 27.0.12077973).
- For the tests on Linux: `sudo apt-get install libsqlite3-dev`. For the sync server tests: a current Node.js LTS.

1. Add Flutter to your path:
   ```powershell
   $env:PATH = "<flutter-sdk>\bin;" + $env:PATH
   $env:JAVA_HOME = "<path-to-jdk-17>"
   ```

2. Accept Android licenses:
   ```powershell
   flutter doctor --android-licenses
   ```

### Compile commands

#### 1. Resolve Dependencies
```powershell
flutter pub get
```

#### 2. Run Debug Mode
```powershell
flutter run
```

#### 3. Build Debug APK
```powershell
flutter build apk --debug
```
*Output file path: `build/app/outputs/flutter-apk/app-debug.apk`*

#### 4. Build Production Release APK
A release build is signed and fails without a keystore. Debug builds do not need one.

Provide the release signing key in one of two ways (never commit it; `key.properties` and keystores are git-ignored):
- a file `android/key.properties` with `storeFile`, `storePassword`, `keyAlias` and `keyPassword`, or
- the environment variables `RELEASE_KEYSTORE_PATH`, `RELEASE_STORE_PASSWORD`, `RELEASE_KEY_PASSWORD` and `RELEASE_KEY_ALIAS`.

```powershell
flutter build apk --release
```
*Output file path: `build/app/outputs/flutter-apk/app-release.apk`*

For a throwaway local check of the shrunk (R8) release build, create a temporary keystore with `keytool -genkeypair` and point the variables above at it. CI does this on every push. APKs made that way must never be distributed. Who may sign real releases, and how the key is kept, is in [docs/guides/SIGNING_KEY_CUSTODY.md](docs/guides/SIGNING_KEY_CUSTODY.md).

---

## Tests and checks

```powershell
flutter analyze --no-pub --fatal-infos
flutter test --no-pub --exclude-tags perf
flutter test --no-pub --tags perf test/perf    # 50,000-row ledger timings with thresholds
node --test sync-server/snapshot_v3.test.cjs   # sync server
```

CI (`.github/workflows/flutter_ci.yml`) runs the analyzer, the tests, a shrunk release build with a throwaway key, the performance thresholds and debug/profile builds on every push and pull request.

---

## License

MIT, see [LICENSE](LICENSE).
