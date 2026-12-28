> **Archived report.** This is a historical record written at the time of the work it describes. It may not match the current code; the guides in `docs/guides/` and the code are current.

# CC-UI-001 regression and release report

## Build 92 final acceptance

The repository owner accepted Build 92. All 11 consolidated credit-card scenarios across Builds 91 and 92 passed on Android, including CC-UI-001-A, legacy cards, payment updates and the application regression. Device statuses in the historical matrix below describe the pre-acceptance state. [Owner UAT sign-off](../uat/BUILD_92_UAT_SIGN_OFF.md) · [Closed acceptance issue](https://github.com/SaiSurya-06/MoneyManager-App/issues/14)

## Baselines

Accepted Build 88 is commit `5b70bddbfd151b3fc35567ea59d385c48fbf7edc`. Its 127 Flutter tests passed, and the release owner accepted Partner Sharing and App Updates removal on Android. Build 89 is commit `f82a3ad4bbdd833a4a5b13652a87cfc6d8efc32a`. Its 139 Flutter tests and three Apps Script tests passed. The release owner confirmed that billing configuration worked and reported the Accounts overview gap. [Build 88](https://github.com/SaiSurya-06/MoneyManager-App/actions/runs/46702347438) · [Build 89](CREDIT_CARD_BILLING_TEST_REPORT.md)

The follow-up changes account tile rendering, the overview layout, and the calendar boundary shared by the overview and details. Both screens use the same existing billing provider and service. Configured cards expand to a full-width row, with the original grid retained for other cards where space allows. A midnight or app-resume refresh switches the date used for estimates. The configured tile labels total liability explicitly, retains available credit and utilization, and uses the oldest unpaid due date. Each segment uses the total limit as denominator. At over-limit balances the graphic stops at the limit, while the amounts, signed remaining limit and utilization text retain their values. A missing or invalid limit leaves the billed and unbilled values visible and suppresses the ratio. Legacy and partner tiles retain their existing summary behavior.

## Consolidated status

| Status | Issue or evidence |
| --- | --- |
| Fixed and verified | The HSBC host widget fixture matches ₹11,655.99 remaining, ₹55,461.00 billed due December 5, 2026, ₹34,883.01 unbilled, ₹90,344.01 outstanding, and 89% utilization. Rendered bar widths relative to the limit are 54.37% red, 34.20% golden yellow, and 11.43% neutral. |
| Fixed and verified | The existing billing service reconciles card balances and settlement counterparties to zero paise. Provider regression covers purchases, settlements, refunds, edited transaction dates, schedule changes and statement closure. The Accounts overview and card details consume the same summary. |
| Fixed and verified | Host layout and semantics tests cover light/dark themes, 320 logical pixels, 2× text, legacy/mixed grids, zero outstanding, credit balances, invalid limits and over-limit amounts. |
| Fixed and verified | Existing regression tests cover schema upgrades, legacy backups, SQLite/JSON round trips, CSV behavior, read-only exports, balance integrity, Money Map monthly independence and spending, authentication and Partner Sharing privacy and protocol integrity. No billing engine, ledger, database, backup, Money Map or Partner Sharing code changes were made for CC-UI-001. |
| Fixed and verified | App Updates removal remains in the accepted history and the feature source has no custom installer surface. |
| Fixed awaiting UAT | CC-UI-001 on a real Android device, including overview/detail consistency after transactions and configuration changes. |
| Open | Production release readiness remains open until candidate acceptance and separate release blockers are resolved. |
| Blocked | BUG-005 native APK upgrade compatibility remains separate. Profile APK continuity requires a compatible signer, and no authorized Android upgrade evidence is available. |
| Blocked | Production signing remains separate. GitHub returned HTTP 403 on the protected production fingerprint variable, and production publication remains on hold. The protected internal signing environment could not be accessed from this session, so the ordinary development-signed Profile candidate was selected. |
| Not tested | Candidate Android launch and login timings, frame performance, TalkBack, on-device backup/restore and fresh two-device Partner Sharing including both directions. Build 88 device results are historical baseline evidence. |

[Billing rules](../../business-rules/CREDIT_CARD_BILLING_BUSINESS_RULES.md) · [Build 89 reconciliation](CREDIT_CARD_BILLING_TEST_REPORT.md)

## Build 91 candidate

Commit `c7a47871d933f7c0aad8acc97162159320c535f0` passed dependency validation, static analysis, all 151 Flutter tests, and three Apps Script tests locally and in CI. The downloaded APKs have version name `1.1.2`, Android version code `91`, and separate Profile and Debug package IDs. Their APK checksums matched the CI sidecars. Both APKs retain the Build 88 Apps Script asset and omit the custom installer permission.

| Artifact | Package | APK SHA-256 |
| --- | --- | --- |
| Profile | `com.example.money_manager.profile` | `f13e997df1425e65c90805d02accc6346ba87e6b693153fcec92b7ad17292709` |
| Debug | `com.example.money_manager.debug` | `0b04d9196769b4d036534574a362164957b9ea8cdeb7d09dd36807af782a53c0` |

Both APKs verify with v2 and share development certificate SHA-256 `0b28edd2d1f7d5226f008f19ec3f6220e7be9ed47e00edf502349ae530de4557`. Build 89 Profile used `1e08b05927a7ae15454e38c6d2beba830cea0a5f68c9a394ce28d929ad089167`, so Build 91 Profile requires an isolated test installation. Production publication remains on hold.

[Build 91 CI](https://github.com/SaiSurya-06/MoneyManager-App/actions/runs/46718958712) · [Profile APK](https://github.com/SaiSurya-06/MoneyManager-App/actions/runs/46718958712/artifacts/15526897361) · [Debug APK](https://github.com/SaiSurya-06/MoneyManager-App/actions/runs/46718958712/artifacts/15527106970)

## CC-UI-001-A — Build 91 Android UAT follow-up

Build 91 Android UAT yielded seven passes, one failure and three scenarios not tested. The failing bar was reproduced by rendering Build 91's widget with the HSBC fixture in both host themes. The track had a tight height of six logical pixels, but the row used its default centered cross-axis arrangement. A row gives its centered children loose vertical constraints. Each width-only box wrapped a childless ColoredBox, which chose the smallest permitted height, zero. Both horizontal widths and the accessibility label were correct, while only the track painted. The prior widget tests inspected width properties and never sampled the painted image. This reproduces the reported symptom without relying on an Android renderer difference.

The existing row now stretches both fills to the track's bounded height and uses the app's red and gold color tokens. Background and clipping order, the size of the outer track, the financial provider and all allocation math are unchanged. The existing rounded clipping, semantics, full-width configured tile and legacy layout remain in place.

The HSBC bar occupies 288 logical pixels or 864 pixels at 3× resolution. Its intended widths are 54.37% / 34.20% / 11.43% of the limit across red, gold and neutral. The same center scanline, trimmed three pixels at each outer end, measured these values in both themes.

| Host capture | Red pixels | Gold pixels | Neutral pixels | Transition pixels |
| --- | ---: | ---: | ---: | ---: |
| Build 91 before fix | 0 | 0 | 858 | 0 |
| Candidate after fix | 466 | 295 | 95 | 2 |

These captures are host-rendered Flutter images. The pixel test samples the raster centerline with a seven-pixel tolerance for edge trimming and antialiasing.

[Before, dark](../../credit-card/segments-before-dark.png) · [After, dark](../../credit-card/segments-after-dark.png) · [Before, light](../../credit-card/segments-before-light.png) · [After, light](../../credit-card/segments-after-light.png)

### Consolidated UAT matrix

Build 91's historical device outcomes are identified separately from this candidate. No candidate Android device was accessible.

| Test ID | Module | Scenario | Expected result | Actual result | Automated status | Android UAT status | Evidence | Severity |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| CC-01 | Accounts | Card overview | Show limit, split, date and utilization | HSBC text matches fixture | PASS | NOT TESTED on candidate; Build 91 PASS | Overview widgets | P2 |
| CC-UI-001-A | Accounts | Segmented bar | Three visible proportional fills | Zero-height fills reproduced; scanline now matches all three widths | PASS | FIXED — AWAITING ANDROID UAT; Build 91 FAIL | Before/after host images and pixel checks | P2 |
| CC-03 | Ledger | Financial totals | Zero-paise liability and payer reconciliation | Five independent HSBC settlements and reversals reconcile | PASS | NOT TESTED on candidate; Build 91 PASS | SQLite settlement fixture | P1 |
| CC-04 | Billing | Payment due date | Earliest unpaid due date, cleared on payment | December 5 before and during partial payment; absent after full billed payment | PASS | NOT TESTED on candidate; Build 91 PASS | Settlement and overview tests | P2 |
| CC-05 | Accounts | Overview and details | Both use the same financial estimate | Shared provider and date; no alternate calculation | PASS | NOT TESTED on candidate; Build 91 PASS | Provider, details and overview tests | P2 |
| UAT-PENDING-001 | Accounts | Unconfigured cards | Legacy layout and workflows persist | Grid and legacy bar pass; enabling/disabling changes metadata only | PASS for host layout and ledger cases | NOT TESTED | Widget, DAO and backup tests | P2 |
| UAT-PENDING-002 | Ledger | Payment updates | Accurate split, dues, available limit and payer | All five payment scenarios and mounted paint refresh pass | PASS for host settlement and repaint cases | NOT TESTED | HSBC settlement and pixel tests | P1 |
| CC-08 | Ledger | Purchase updates | Unbilled and available proportions refresh | Mounted bar repaints on purchase and refund | PASS | NOT TESTED on candidate; Build 91 PASS | Mounted paint and provider tests | P2 |
| CC-09 | Billing | Statement transition | Unbilled becomes billed with unchanged liability | Mounted bar repaints after close | PASS | NOT TESTED on candidate; Build 91 PASS | Mounted paint and close tests | P2 |
| UAT-PENDING-003 | App | Application regression | Preserve Build 88 functionality | Full host coverage runs; device workflows and performance still require execution | PASS for executed host checks | NOT TESTED | Regression suite and scope audit | P1 |
| CC-11 | Accessibility | Large text and labels | Distinct colors, accessible percentages and no overflow | 320 logical pixels, 2× text, both themes and semantics pass | PASS | NOT TESTED on candidate; Build 91 PASS | Widget and pixel tests | P2 |
| REG-SYNC | Partner Sharing | Bidirectional exchange, privacy and recovery | Both devices sync only permitted fields | Host protocol, staged interruption and privacy tests run; Build 88 device result is historical | PASS for executed host checks | BLOCKED by unavailable device pair | Apps Script and Flutter partner tests | P1 |
| REG-BACKUP | Backup | SQLite, JSON, legacy restore and CSV export | Exact ledger preservation | Host round trips and read-only checks run; Android file save/share unexecuted | PASS for executed host checks | NOT TESTED | Backup and migration fixtures | P1 |
| REG-PERF | App | Login, scrolling, resume and frames | Stable Android Profile timings | Host analysis and layout only; no device measurements | NOT TESTED for device timing | NOT TESTED | No Android attachment | P2 |
| BUG-005 | Release | Native package upgrade | Compatible signing with the existing install | Stable internal signing environment unavailable; production key separately protected | BLOCKED | BLOCKED | Signing environment and APK fingerprint comparison | P0 |

### Scenario coverage and isolated Android instructions

1. Use the candidate Profile APK on an isolated test device or Android user. Keep the existing installation with real data. Use synthetic Bank and Credit Card accounts. For the dated HSBC fixture, create a card with ₹102,000 limit and ₹90,344.01 outstanding, then configure the ₹55,461.00 initial billed split, oldest due December 5, 2026 and statement day 21. Keep test dates compatible with that initial split. Capture Accounts and card details in light and dark themes, at default and 2× text size, with TalkBack.
2. **UC-001–011.** Create a card with billing off, open its legacy overview, post a purchase, refund and settlement, and check zero and full utilization. Enable billing on an existing synthetic card, capture the new row beside a legacy card, then disable it. Compare the two snapshots for exact signed balance, opening balance, limit, available credit, transaction list and net worth. Restart and restore a supported backup into another isolated installation. Host checks cover new account creation, layout, financial toggle invariance and backup round trips. Restart and restoration behavior through Android remains pending.
3. **PAY-001–014.** Save an isolated baseline backup with the fixture plus a ₹150,000 paying bank balance. Reset synthetic accounts to that baseline before each independent A–E settlement in the financial report. Check the Accounts tile, card details, Ledger and bank balance immediately after payment. Edit, backdate, delete and repeat a fee-free settlement and follow one with a purchase and statement close. Compare net worth and opening balances and confirm there is exactly one ledger entry per settlement. Restart and check persistence. Host checks cover settlement outcomes, edits, deletion, classification and mounted repaint; Android workflows and restart remain pending.
4. **Application regression.** On the same Android model and comparable synthetic data, compare the accepted Build 88 with the candidate for PIN login, profile selection, cold startup, Dashboard/Accounts/Ledger scrolling, tab navigation and resume. Capture Profile timestamps/frame data and check for freezes or ANRs. Exercise account creation, edits, archive, colors, transfers, transaction income/expense/refunds/filtering/history and recurring transactions. Verify Money Map monthly independence, month-end rollover, guide, contextual help, calendar/list, spending, savings and overspend. Check Settings for App Updates removal.
5. **Backup and Sharing.** Capture pre/post signed balances, opening balances, net worth, billing split, available credit and transaction counts around SQLite/JSON/CSV exports and Android save/share. Restore SQLite/JSON in a separate synthetic installation, including a legacy backup. On two authorized Android devices with an isolated synthetic Apps Script room, exchange distinct host/guest transactions both ways, confirm private data and billing configuration stay private, then interrupt sync, retry, restart and disconnect. Recheck personal records and amounts. The bundled server need not be redeployed for this UI patch.

[HSBC financial reconciliation](FINANCIAL_DATA_INTEGRITY_REPORT.md) · [Baseline and test evidence](CREDIT_CARD_BILLING_TEST_REPORT.md)

### Build 92 verification

Commit `7bbd5f2835ba558a11bf395f0027b021c042eac8` passed locked dependency validation, static analysis, all 164 Flutter tests and three Apps Script tests in CI. A standalone host run executed the legacy PremiumErrorWidget pixel comparison and passed 163 tests, with the same 1,497-pixel difference independently reproduced on Build 91. Golden and CI settings were unchanged.

The downloaded APKs use version `1.1.2`, version code `92` and v2 signing. Both omit the custom installer permission and bundle the same Apps Script source as Build 88.

| Artifact | Application ID | APK SHA-256 |
| --- | --- | --- |
| Profile | `com.example.money_manager.profile` | `f4306011389870ef72f4fe8d8ab02c6566843ca534aa33a989986f8b97cfc03c` |
| Debug | `com.example.money_manager.debug` | `a2e85b62ac2b09ef907f2e5c4537b7e4370069fbc45ab9bb73543c20fd469071` |

The independently verified Build 92 development certificate is `75b858f82550454320e474f2d1e454486ac8aa4eec541608a0898146965bb200`. The Build 91 Profile certificate is `0b28edd2d1f7d5226f008f19ec3f6220e7be9ed47e00edf502349ae530de4557`. Build 92 Profile requires an isolated installation because the signer changed. Production signing, BUG-005 and Android UAT remain separate gates.

[Build 92 CI](https://github.com/SaiSurya-06/MoneyManager-App/actions/runs/46724077943) · [Profile APK](https://github.com/SaiSurya-06/MoneyManager-App/actions/runs/46724077943/artifacts/15529577759) · [Debug APK](https://github.com/SaiSurya-06/MoneyManager-App/actions/runs/46724077943/artifacts/15528771957)
