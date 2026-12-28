> **Archived report.** This is a historical record written at the time of the work it describes. It may not match the current code; the guides in `docs/guides/` and the code are current.

# Credit card billing test report

## Build 92 final acceptance

Owner-executed Android UAT accepted Build 92 and passed all 11 consolidated credit-card scenarios. Build 92 CI passed 164 Flutter and three Apps Script tests. The production-signed and in-place upgrade acceptance remain separate. [Final UAT sign-off](../uat/BUILD_92_UAT_SIGN_OFF.md)

The accepted Build 88 baseline at `5b70bddbfd151b3fc35567ea59d385c48fbf7edc` passed locked dependency validation, fatal-info analysis and all 127 Flutter tests.

| Evidence | Result |
| --- | --- |
| CC-001–025 | Host engine, SQLite and widget fixtures cover optional configuration, independent schedules, cutoff inclusivity, month and year boundaries, unpaid carry-forward, credit and payments, posted refunds, historic changes and archive preservation. |
| RG-001–009, RG-012, RG-016 | Host coverage includes migration, unchanged ledger and account openings, net worth and available credit, purchase and settlement classification, backup round trips, and the existing Money Map tests. |
| RG-010–011 | The existing Apps Script and Flutter partner tests run on the feature. The card's private billing metadata is absent from the share map. Repeat two-device Android UAT is pending. |
| RG-013 | Host widgets checked dark mode at 390 logical pixels and light mode at 320 logical pixels and 2× text scale. |
| RG-014 | Four cards over 10,000 entries reconciled in 79,181 µs total in one local host test run. Billing is off the UI isolate. Device frame time and startup performance remain unmeasured. |
| RG-015 | Existing authentication automated tests run on the feature. Device authentication and TalkBack are pending. |

## Reconciliation through the existing DAO

Amounts are in INR. Recorded purchases and transfers use the existing transaction DAO. The statement-close scenario is independent of the payment sequence.

| Scenario | Billed | Unbilled | Outstanding | Available credit | Bank balance | Combined net worth |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Initial | 10,000 | 10,000 | 20,000 | 80,000 | 50,000 | 30,000 |
| A · Statement close | 20,000 | 0 | 20,000 | 80,000 | 50,000 | 30,000 |
| B · Partial payment | 6,000 | 10,000 | 16,000 | 84,000 | 46,000 | 30,000 |
| C · New purchase | 6,000 | 13,000 | 19,000 | 81,000 | 46,000 | 27,000 |
| D · Advance payment | 0 | 9,000 | 9,000 | 91,000 | 36,000 | 27,000 |

All assertions use exact minor units. At close, the fixture compares all original ledger account columns and confirms no transaction was added.

[Dark host screenshot](../../credit-card/detail-dark.png) · [Light host screenshot at 2× text](../../credit-card/detail-light-large-text.png)

Production publication, device billing UAT, TalkBack, launch and frame profiling, live Google Drive, live two-device partner regression and native upgrade acceptance remain pending.

## Build 89 evidence

Candidate commit `f82a3ad4bbdd833a4a5b13652a87cfc6d8efc32a` passed locked dependency validation, fatal-info static analysis, 139 Flutter tests, and three Apps Script tests. A separate host smoke test exercised the card creation form, including the initial ₹10,000 billed and ₹10,000 unbilled split and the separate statement and due days.

| APK | Application ID | Version | Android code | APK SHA-256 |
| --- | --- | --- | ---: | --- |
| Profile | `com.example.money_manager.profile` | 1.1.2 | 89 | `5062fa0881e53063d0eb3cb018f94fda32bc436a3d6d1caaa2b8cd9809cb21a1` |
| Debug | `com.example.money_manager.debug` | 1.1.2 | 89 | `f3e6c59dc4feefc5ec6c4b12deb95ba4ca63b5155acf19369179502e62913148` |

Both downloaded APKs verified with v2 and used development certificate SHA-256 `1e08b05927a7ae15454e38c6d2beba830cea0a5f68c9a394ce28d929ad089167`. The APK checksums matched their artifact sidecars and the bundled Apps Script matched the Build 88 source. Profile 89 cannot update Profile 88 in place because their signing certificates differ.

[GitHub Actions run](https://github.com/SaiSurya-06/MoneyManager-App/actions/runs/46711229847) · [Profile artifact](https://github.com/SaiSurya-06/MoneyManager-App/actions/runs/46711229847/artifacts/15523641907) · [Debug artifact](https://github.com/SaiSurya-06/MoneyManager-App/actions/runs/46711229847/artifacts/15523826870)

## Build 91 rendering follow-up

The CC-UI-001-A host widget tests now sample actual painted pixels, including both themes, 2× text, each single-segment case, fully utilized and exceeded limits, credit, invalid limits and mounted repaint after a purchase, settlement, refund and close. The SQLite suite checks five HSBC settlement amounts, edit/backdate/delete, and exact legacy balance preservation when billing is enabled and disabled. [UAT matrix and before/after evidence](CC_UI_001_REGRESSION_REPORT.md)
