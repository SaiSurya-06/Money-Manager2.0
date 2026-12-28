# Controlled legacy migration

1. Identify the installed production app ID, Android version code and certificate using its APK and Android tools. Build 28 and Build 63 have different signers with no verified lineage. Build 28 cannot be assumed eligible for an in-place update.
2. Keep the current installation and data intact. Create a supported SQLite backup externally and verify its schema and file integrity. If that installation cannot export a valid backup, stop and resolve recovery first.
3. On an isolated device or Android user, install the authorized destination build, set up its local credentials, and restore the verified backup.
4. Reconcile all ledger counts, opening and current balances, liabilities, budgets, and other applicable records in integer minor units. Verify startup, PIN, settings and partner configuration separately. Device-bound credentials and room secrets may require verified reconfiguration. Keep the original data and backup until acceptance is complete.
5. Obtain explicit owner approval for any destructive migration step. The app has no automatic uninstall, clear-data, or legacy-signature bypass.
6. Once both the installed and next APKs use the approved compatible signer and the same production package with increasing version codes, test an actual in-place update with synthetic data and retain evidence before release.

The installed-device matrix and approval remain pending. [APK signing evidence](../reports/release/ANDROID_UPGRADE_COMPATIBILITY_REPORT.md)

Profile 83 and 86 are isolated test installations with different signers and the same version code. Keep either existing installation intact while establishing a new internal baseline on a separate device or Android user. Apply the same backup, restore and reconciliation process if historical test data must be migrated.
