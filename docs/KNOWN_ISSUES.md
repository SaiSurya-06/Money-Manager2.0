# Known Issues & Future Enhancements

## 1. Known Non-Critical Issues

1. **Local Windows Development Environment Execution**:
   - The developer's local Windows workstation enforces an Application Control policy (Device Guard / WDAC) that prevents local execution of unsigned developer binaries (`dart.exe`). All test verification and builds are automated on GitHub Actions (`ubuntu-latest`).
2. **Inexact Background Alarms**:
   - The app always schedules notifications and reminders as inexact alarms (`inexactAllowWhileIdle`) and does not request the exact-alarm permission, so Android may deliver them later than the scheduled time. There is no exact-alarm fallback.
3. **Large Database PDF Page Layout**:
   - In cases where a single month contains over 5,000 transactions, generating the full transaction register within Report 1 can take several seconds. A pagination limit of top 1,000 items is recommended for high-volume accounts in future updates.

---

## 2. Planned Future Enhancements

- **Biometric Prompt on PDF Open**: Optional biometric check before opening or exporting monthly financial reports.
- **Direct Google Drive Backup for Monthly PDFs**: Automatic cloud mirroring of generated monthly report PDFs to Google Drive.
- **Customizable Billing Cycle Dates**: Multi-card statement calendar widget aggregating payment due dates across all credit cards on the home dashboard.
