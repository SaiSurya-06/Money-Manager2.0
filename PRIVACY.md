# Privacy

Money Manager is an Android app that keeps your financial data on your device. This page describes what the app stores, what can leave the device, and how to erase it. It is based on the app's code.

## Stored on the device

- A local SQLite database (`money_manager.db`) holding profiles, accounts, categories, transactions, budgets, savings goals, debts, reports and settings. All profiles on the device share this one database.
- PIN verifiers, PIN salts, failed-attempt counters and partner sync secrets, kept in Android secure storage.
- Scheduled local notifications (daily reminder, budget and lockout alerts).

## What leaves the device

Nothing is sent unless you start or enable one of these features.

- **Google Drive backup (optional).** If you sign in with Google and choose Backup, the backup file is uploaded to the hidden app-data folder of your own Google Drive. Restore downloads it again.
- **Partner sync (optional).** Snapshots of shared accounts are encrypted on your device and sent to a Google Apps Script web app that you deploy and control. The encryption secret is generated on your device and shared with your partner through the invitation. Accounts and transactions marked private are not included.
- **Exports and shares you start.** CSV, JSON and PDF exports, SQLite backups, and share or QR codes are written or sent only to the place you choose.

The app declares the camera permission for scanning partner QR codes and the biometric permissions for fingerprint or face unlock. Biometric data is handled by Android and is not read by the app.

## Analytics

The app has no analytics, advertising or crash-reporting service.

## Erasing your data

- In Settings, "Wipe & Uninstall App Data" offers to back up first, asks for your PIN, and then deletes the database, report files, partner sync state, saved credentials (PIN data and sync secrets), reminders and the home screen widget values, and exits the app. A Google Drive backup is left alone.
- Uninstalling the app removes its local data from the device.
- Files you exported or backed up, including a backup on Google Drive, are separate copies. Delete them yourself, and remove the Apps Script deployment if you used partner sync.
