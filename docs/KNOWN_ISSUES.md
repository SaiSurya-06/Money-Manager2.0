# Known Issues & Future Enhancements

Defects from Project Audit v2.0 that are fixed are recorded in `CHANGELOG.md`. This page lists what is still open or limited and is known to the build, test and documentation owners; functional defects found by the audit that remain open are tracked in the audit's own status document held by the repository owner.

## 1. Known issues and limits

1. **Tests cannot run on the owner's Windows workstation.**
   - An Application Control policy blocks the Flutter test host (`flutter_tester`) and unsigned developer binaries. The analyzer runs locally; tests, builds and the performance job run on GitHub Actions (`ubuntu-latest`, plus a Windows job for path-sensitive tests).
2. **Inexact background alarms.**
   - Notifications and reminders are scheduled as inexact alarms (`inexactAllowWhileIdle`) and the exact-alarm permission is not requested, so Android may deliver them later than the scheduled time. There is no exact-alarm fallback.
3. **Large monthly PDF reports.**
   - A month with over 5,000 transactions can take several seconds to generate. Limiting the register to the top 1,000 items is a possible later change.
4. **PDF report contents are not asserted by tests.**
   - Tests check that both monthly reports are well-formed PDFs and that the figures come from the shared ledger rules, but there is no PDF text extractor in the test setup, so the printed figures are checked by eye in manual UAT.
5. **Shrunk release builds are built but not run in CI.**
   - CI builds the R8-shrunk release APK with a throwaway key and checks that shrinking ran. Running that APK (notifications, the widget, partner sync, backup) is a manual check on a device.
6. **Flutter 3.27.4 and most packages are behind current releases.**
   - The pin is deliberate. The upgrade plan is `docs/guides/FLUTTER_UPGRADE_PLAN.md`; the owner decides when to start.
7. **`main` is not protected and is behind the working branch.**
   - Branch protection and the merge route are an owner action, see `docs/guides/CI_CD_GUIDE.md`.
8. **Release key custody needs the owner's confirmation.**
   - The custody rules are in `docs/guides/SIGNING_KEY_CUSTODY.md`; naming the custodians and creating the offline copies cannot be done from the repository.
9. **Diagnostic advisory code is not reachable from the app.**
   - `diagnostic_provider.dart` and `diagnostic_pdf_service.dart` have no caller in the screens. They are kept because the diagnostic data model and DAO are tested; remove or connect them when the owner decides.

---

## 2. Planned future enhancements

- **Biometric Prompt on PDF Open**: Optional biometric check before opening or exporting monthly financial reports.
- **Direct Google Drive Backup for Monthly PDFs**: Automatic cloud mirroring of generated monthly report PDFs to Google Drive.
- **Billing calendar**: Multi-card statement calendar widget aggregating payment due dates across all credit cards on the home dashboard.
