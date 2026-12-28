# Privacy

Effective date: 28 December 2026.

Money Manager is an Android app that keeps your financial data on your device. This page describes what the app stores, what can leave the device, what is included in a backup, and how to erase it. It is written from the app's code and is updated with it.

**Contact:** questions, correction or erasure requests about this policy: open an issue at https://github.com/SaiSurya-06/Money-Manager2.0/issues (do not post financial data there). The app has no account system and the maintainer holds no copy of your data, so erasing the app's data on your device (see below) erases everything the maintainer could be asked to erase.

## Stored on the device

- A local SQLite database (`money_manager.db`) holding profiles (name, currency, theme, reminder settings and the PIN verifier), accounts, categories, transactions, budgets, savings goals, debts, reports and settings. All profiles on the device share this one database.
- **PIN verifier.** The PIN is stored only as a salted hash. The hash is a column (`pin_hash`) of the profile table in the local database, not in secure storage. The salt and the failed-attempt counters are kept in Android secure storage. Backups and exports made by the app leave the PIN hash out.
- **Partner sync secrets** (room secret and credentials) are kept in Android secure storage.
- **Error log.** Warnings and errors are appended to a private file (`error_log.txt`, about 256 KB plus one older file) so a failure can be traced. It stays on the device, is not part of any backup or export, and may contain technical error text. It is removed when you wipe the app data.
- **Home screen widget.** The widget shows today's spend and income. Net worth is shown as dots. These few values are stored in the widget's own preferences on the device, so they are visible on the home screen without unlocking the app. Remove the widget if you do not want that.
- Scheduled local notifications (daily reminder, weekly backup reminder, month-end reminder, budget, limit and lockout alerts). They are created and shown on the device; no notification service is used.

## What leaves the device

Nothing is sent unless you start or enable one of these features.

- **AI assistant (optional).** If you connect an AI service with your own key, then when you ask a question the app sends that service your question, your figures (balances, monthly totals, budgets, goals, bills, debts, recent records, what you usually spend on, and older records that match your question) and the last few questions and answers of the same chat. These include account, category and record names. Notes are never sent. Records marked Private are sent as amounts only, and earlier answers that name them are left out. Quick add sends only the words you type. You can turn sharing off: the service then gets only your message and today's date, and answers are worked out on the phone. Without a key the assistant sends nothing. The key is kept in Android secure storage and is not in backups. The service's own terms apply; free plans of some services may use what you send to improve their AI.
- **Google Drive backup (optional).** If you connect Google Drive in Settings, a copy of your data is uploaded to the hidden app-data folder of your own Google Drive: at least once a day when you use the app, and when you open or leave the app after a change. The last 7 backup files are kept and older ones are deleted. It contains your financial records and your chats with the assistant, not your PIN, AI key or partner secrets, and it is not encrypted by the app. Disconnect in Settings to stop it. The app asks Google only for the "app data folder" permission, so it cannot see your other Drive files. Restore downloads the file again.
- **Partner sync (optional).** Snapshots of shared accounts are encrypted on your device and sent to a sync server that you deploy and control: a Google Apps Script web app (from `assets/gas_sync_template.js`) or the self-hosted Node.js server in `sync-server/`. You enter its address in the app; there is no default server and none run by the maintainer. The encryption secret is generated on your device and shared with your partner through the invitation. Accounts and transactions marked private are not included. The server's operator, which is you, can see the room code, request times, network addresses and the size of the encrypted data, but not its contents.
- **Screenshots and screen sharing.** You can take screenshots, record the screen or share it, so whatever is on screen, including balances, can be captured that way. On Android 13 and newer the app's card in the recent-apps list is blank. On older versions the app covers itself when you leave it, which Android may not always capture in time.
- **Exports and shares you start.** CSV, JSON, Excel and PDF exports, SQLite backups, and share or QR codes are written or sent only to the place you choose. These files are not encrypted by the app, so keep them private.

## Permissions

- Camera: scanning a partner QR code. The camera is optional; the app works on phones without one.
- Biometrics (fingerprint or face unlock): handled by Android; the app does not read biometric data.
- Notifications: reminders and alerts. The app asks once; you can change this in Android settings.
- Internet: Google Drive backup, partner sync and the AI assistant, only when you use them.

## Backups and device transfer

- The Android automatic cloud backup and device-to-device transfer exclude the ledger, reports, partner data and widget values.
- Backups you make inside the app (SQLite, JSON) contain your financial records and profile settings. They do not contain the PIN hash, the error log or the partner secrets. Store them privately.
- A Drive backup is a separate copy under your Google account; Google's own terms apply to it. To delete it, open Google Drive on the web, then Settings, Manage apps, Money Manager, and delete the hidden app data.

## Analytics

The app has no analytics, advertising or crash-reporting service.

## Your choices and erasing your data

- In Settings, "Wipe & Uninstall App Data" offers to back up first, asks for your PIN, and then deletes the database, report files, the error log, partner sync state, saved credentials (PIN data and sync secrets), reminders and the home screen widget values, and exits the app. A Google Drive backup is left alone.
- Uninstalling the app removes its local data from the device.
- Files you exported or backed up, including a backup on Google Drive, are separate copies. Delete them yourself, and remove the Apps Script deployment or self-hosted server if you used partner sync.
- To correct data, edit it in the app. To get a copy, use the export and backup functions.

## Changes

This page carries its effective date at the top. Material changes are noted in `CHANGELOG.md`.
