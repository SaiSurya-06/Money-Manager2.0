> **Archived report.** This is a historical record written at the time of the work it describes. It may not match the current code; the guides in `docs/guides/` and the code are current.

# Money Manager 1.1.3 Build 114 owner UAT sign-off

The owner reported final Android UAT acceptance on December 4, 2026. All five customer requirements, all 13 consolidated regression scenarios, and all 15 Android exit-confirmation scenarios passed. The owner reported zero failed, blocked, or pending manual scenarios.

| Baseline item | Accepted value |
|---|---|
| Functional source | `3976af4fa9ccf9d2934871a73ac8e55b8f5e261d` |
| Branch and integration PR | `feature/post-release-enhancements`, PR #18 |
| Build | Money Manager 1.1.3, Android Profile 114 |
| Package | `com.example.money_manager.profile` |
| APK SHA-256 | `7ba15409ac77f690b3f21fda6d124876109b2cb3890977297391e31d7c1ca477` |
| Scope | Owner functional acceptance. Production-signed native upgrade UAT remains separate. |

The Profile APK used a CI Profile signer. The controlled Release candidate must use `com.example.money_manager` and the existing production certificate `be036266d1f5fec18450e0bf3d45ae31bdb87c9ef9581e4b742933718788feea`. Its Android version code must exceed 114 and any later distributed build. Public publication remains unauthorized.

## Native upgrade checklist

1. Verify the downloaded APK checksum, version, application ID, and production signer against the controlled candidate report.
2. On a device with production Build 96 installed, make and verify a backup. Record account and opening balances, transaction counts, and net worth, including an archived account and a credit card.
3. Install the candidate over Build 96. Android should offer an update. Retain the existing installation and its app data.
4. Reopen, authenticate, compare all recorded ledger values to zero paise, and spot-check archive history, credit-card billing, Money Map, reporting, and export.
5. Exercise Back from a main tab and a detail screen, then verify Dashboard confirmation with hardware and gesture Back. Check No, Yes, and reopening without data loss. Record device model, Android version, and results.

[Build 114 artifact](https://github.com/SaiSurya-06/MoneyManager-App/actions/runs/47159798745/artifacts/15752908091) · [Integration PR](https://github.com/SaiSurya-06/MoneyManager-App/pull/18)
