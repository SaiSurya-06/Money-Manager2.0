> **Archived report.** This is a historical record written at the time of the work it describes. It may not match the current code; the guides in `docs/guides/` and the code are current.

# Build 92 final functional UAT sign-off

## Build 96 native upgrade acceptance

Build 92 remains the accepted functional baseline. The later owner-executed Build 63 → production-signed Build 96 upgrade passed all eight Android scenarios. The earlier signing and native-upgrade gates below have been closed for that tested scope. Final production regression and publication approval remain separate. [Build 96 sign-off](BUILD_96_UPGRADE_UAT_SIGN_OFF.md)

The repository owner formally accepted Build 92 after performing manual Android UAT. This record transcribes the owner's reported results. Build 92 is the frozen functional baseline.

| Item | Accepted evidence |
| --- | --- |
| Candidate | Money Manager 1.1.2, Android code 92 |
| Source | `7bbd5f2835ba558a11bf395f0027b021c042eac8` on `feature/credit-card-billing-cycle` |
| CI | 164 Flutter tests and three Apps Script tests passed |
| Financial integrity | Automated reconciliation fixtures verified zero-paise difference |
| Android credit-card UAT | 11/11 consolidated scenarios passed across Builds 91 and 92 |
| Android application regression | 15/15 passed on owner report |
| Standalone visual baseline | Existing error-screen golden difference documented separately |

## Consolidated credit-card acceptance

| Scenario | Owner-reported result |
| --- | --- |
| Card overview | PASS |
| Segmented progress bar, CC-UI-001-A | PASS on Build 92 after Build 91 failure |
| Financial totals | PASS |
| Payment due date | PASS |
| Overview and detail consistency | PASS |
| Unconfigured credit cards | PASS |
| Payment updates | PASS |
| Purchase updates | PASS |
| Statement transition | PASS |
| Application regression | PASS |
| Accessibility | PASS |

## Application regression

Every row is owner-executed Android UAT.

| # | Scenario | Result |
| ---: | --- | --- |
| 1 | Login and PIN authentication | PASS |
| 2 | Dashboard balances and net worth | PASS |
| 3 | Account creation, editing and transfers | PASS |
| 4 | Ledger transactions, editing and deletion | PASS |
| 5 | Money Map monthly independence and daily rollover | PASS |
| 6 | Money Map guide and information icons | PASS |
| 7 | Partner Sharing host to guest | PASS |
| 8 | Partner Sharing guest to host | PASS |
| 9 | Partner Sharing private data protection | PASS |
| 10 | SQLite database export and sharing | PASS |
| 11 | JSON backup and restore | PASS |
| 12 | CSV export | PASS |
| 13 | Export preserves account balances | PASS |
| 14 | Scrolling and navigation without freezing | PASS |
| 15 | App Updates panel stays removed | PASS |

The sign-off closes functional UAT. Integration, production signer verification, native in-place upgrade testing, production-signed APK UAT and publication are separate approval gates. The reported scrolling result is a qualitative Android observation.

[Build 92 CI](https://github.com/SaiSurya-06/MoneyManager-App/actions/runs/46724077943) · [Acceptance tracker](https://github.com/SaiSurya-06/MoneyManager-App/issues/14) · Release checklist
