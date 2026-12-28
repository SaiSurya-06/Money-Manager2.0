> **Archived report.** This is a historical record written at the time of the work it describes. It may not match the current code; the guides in `docs/guides/` and the code are current.

# Regression test report

## Build 96 native upgrade acceptance

Build 96 CI passed 164 Flutter tests and three Apps Script tests. Separately, the owner reported 8/8 native Android upgrade checks passed from Build 63 to Build 96. These checks verified restart and data persistence. Final production-signed regression UAT awaits owner acceptance. [Build 96 sign-off](../uat/BUILD_96_UPGRADE_UAT_SIGN_OFF.md)

## Build 92 final acceptance

The owner reported 15/15 application regression checks passed in manual Build 92 Android UAT, including sharing in both directions and privacy, backup/export/restore, and removal of App Updates. Build 92 CI passed 164 Flutter tests and three Apps Script tests. The standalone error-screen golden mismatch is a separate, reproducible baseline discrepancy. [Final sign-off](../uat/BUILD_92_UAT_SIGN_OFF.md) · [Golden investigation](GOLDEN_TEST_INVESTIGATION.md)

Host checks ran with Flutter 3.27.4 and Linux SQLite through sqflite FFI. The baseline was main at `032b424`. The candidate application revision was `065bc42`. See the automation summary below for suite outcomes. The Android cases require an isolated installation and synthetic data. For blocked cases, no device or Android build was tested and the actual result is unobserved.

| Case | Module | Preconditions and action | Expected result | Status |
| --- | --- | --- | --- | --- |
| R01 | Startup | Cold and warm starts on Android with a seeded database | First frame and lock screen render, launch targets met | Blocked |
| R02 | PIN | Run legacy verifier, upgrade, incorrect PIN and lockout fixtures on host | Correct PIN works and lockout survives notifier restart | Pass, host PIN tests |
| R03 | Biometric | Enroll supported biometrics, open login and confirm or cancel | Secure verification and usable cancellation | Blocked |
| R04 | Profile | Create, edit, switch and restart with multiple profiles | Correct profile and settings persist | Blocked |
| R05 | Dashboard | Open dashboard with 0 through 10,000 transactions | Totals are correct and navigation stays responsive | Blocked |
| R06 | Accounts | Create and edit accounts with opening balances in app | Balance updates without ledger loss | Blocked |
| R07 | Archive | Run archive/restore and history-retention fixtures | Archived entries leave active calculations and retain history | Pass, host account archive tests |
| R08 | Credit cards | Run purchases and settlement fixture | Liability and bank balance reconcile | Pass, host migration and credit card tests |
| R09 | Income | Run integer ledger fixtures with income rows | Credit increases balance exactly | Pass, host ledger fixtures |
| R10 | Expenses | Run ledger and budget tests with eligible and excluded expenses | Debit is exact and eligibility is respected | Pass, host ledger and budget tests |
| R11 | Transfers | Run between-account and card settlement fixtures | The two sides balance without double counting | Pass, host transfer tests |
| R12 | Edit/delete | Run transfer edit and deletion fixtures | Old posting is reversed exactly | Pass, host transfer tests |
| R13 | Recurrence | Set daily, weekly and monthly recurrence, restart and advance device date | Due rows appear once | Blocked |
| R14 | Quick-add | Resolve active, archived or deleted template accounts in fixture | Correct account shown or unavailable | Pass, host template tests |
| R15 | Categories | Create and edit parent and child categories on Android | Category display and assigned transactions agree | Blocked |
| R16 | Money Map | Render seeded Track at 390 × 844 in dark mode and 320 × 844 in light mode with 2× text | Monthly figures render with no overflow | Pass, host widget capture |
| R17 | Rollover | Run daily allowance and carry fixtures | Exact minor-unit carry and deterministic daily allocation | Pass, host rollover tests |
| R18 | Budget eligibility | Run included and excluded expense fixtures | Excluded spending does not reduce available budget | Pass, host inclusion tests |
| R19 | Savings | Create and fund a savings goal in the app | Correct balances and progress | Blocked |
| R20 | Debt | Create and pay down a loan in the app | Schedule and balances reconcile | Blocked |
| R21 | Analytics | Generate and switch months on 10,000-row Android dataset | Correct current result and acceptable frame times | Blocked |
| R22 | Reports | Build report from synthetic ledger in host tests | Expected report content and valid PDF | Pass, host PDF tests |
| R23 | Sharing | Run mocked signed host and guest snapshot exchange | Incomplete transfers fail; only authorized payload applies | Pass, host mock. Two-device workflow blocked. |
| R24 | AI assistant | Run existing agent planner and pipeline tests | Supported prompts produce expected results and approval gates | Pass, host agent tests |
| R25 | Local export | Export active WAL fixture and separately test device document picker | Valid standalone snapshot and confirmed destination write | Pass for host snapshot. Android picker and sharing blocked. |
| R26 | Drive | Sign in and upload/download SQLite from Android | The correct private backup restores | Blocked |
| R27 | Restore | Restore seeded export on host | Exact counts and balances, with local credentials retained | Pass, host SQLite FFI |
| R28 | Migrations | Upgrade existing v12 fixture alongside v13/v14 tests | Opening balances, history and precision retained | Pass, host migration tests |
| R29 | Notifications | Grant Android permissions and exercise daily, weekly and month-end schedules | Expected notifications arrive | Blocked |
| R30 | Settings/themes | Change density, theme and dynamic text in Android app | No clipping, settings persist | Blocked |
| R31 | Fresh Android install | Install a candidate APK on an empty device | Application starts and can create first profile | Blocked |
| R32 | Android upgrade | Inspect both APKs and run replacement with seeded data | Same signer or approved compatible signing lineage with data retained | Fail for published APK signer compatibility. Device install blocked. P0. |
| R33 | Offline | Disable network and exercise auth, ledger and restore | Local workflows remain available | Blocked |
| R34 | Large database | Seed 100 through 10,000 rows and profile core interactions | Performance targets and absence of ANRs verified | Blocked. Host 10,000-row export/restore passed without device profiling. |
| R35 | Security/privacy | Run PIN, snapshot authentication, privacy and corruption fixtures | Lockouts and private data boundaries hold in tested paths | Pass for automated cases. Full Android security and privacy verification blocked. |

Automated checks use synthetic ledgers. Passing host cases above have host evidence only. Android device cases cover physical hardware and OS behavior separately.

## Automation summary

- Lockfile-enforced dependency installation passed.
- `flutter analyze --no-pub --fatal-infos` passed on the baseline and candidate.
- The host baseline recorded 105 passed and one failed. The candidate recorded 106 passed and one failed.
- The same existing `PremiumErrorWidget` golden mismatch occurred on both revisions. The pixel comparison reported 1,497 pixels (0.29%). The candidate did not replace the existing golden.
- Local Android debug assembly reached Gradle with Android SDK 34 and JDK 17. Gradle exhausted the Cloud filesystem during dependency transforms and produced no APK.
- No real Android installation, in-place install, or approved signing workflow execution was available in the Cloud run.
- The final category-card layout passed the separate 320 × 844 light-mode widget render with 2× text.

## Failed UAT rerun

The focused host suite passed 28 tests covering the calendar boundaries, future dates, excluded spending, revised report path, damaged category references, and the 10,000-row WAL round trip.

| Requested export coverage | Result |
| --- | --- |
| DB-02, DB-05, DB-06, DB-08, DB-12, DB-18 | Host fixtures pass for populated snapshots, WAL, standalone validation, exact counts and balances, rejection of unresolved accounts, and active database usability. |
| DB-01, DB-03, DB-04, DB-07, DB-09 through DB-11, DB-13 through DB-17 | Dedicated Android acceptance scenarios remain blocked. Legacy migration and host restore tests are partial evidence only. |

The original Android error has not been reproduced in this environment. Device-specific metadata and manual verification remain pending.

## Build 80 follow-up

Host checks use Flutter 3.27.4 and SQLite FFI on Linux. Android device and API fields are unavailable in this environment.

| Case | Preconditions and action | Expected | Actual and status |
| --- | --- | --- | --- |
| EXP-01 | Synthetic five-account WAL fixture. Export SQLite, JSON and CSV to the simulated Drive destination. | Accounts, ledger and all active table checksums unchanged. | Pass. All active hashes match, JSON records exact balances, and CSV has six ledger rows. |
| EXP-02 | Mock Android file and share interfaces. Save SQLite, cancel picker/share, simulate disk full and overlap. Reopen the DB. | No balance or data change, valid saved SQLite, safe failure. | Pass, host mocks. Active hash and every paise match. Real Android Save and Share blocked. |
| EXP-03 | Open a mocked picker after snapshot capture. Post a legitimate one-paisa income while it waits. | Active ledger contains that income and the snapshot contains its earlier state. | Pass. Account increases by one paisa due to the transaction, and the exported transaction count stays six. |
| EXP-04 | Cold version-15 test database, export JSON. | Export does not initialize or migrate the ledger. | Pass. Source stays version 15 without the version-16 column. This is a synthetic schema fixture. |
| EXP-05 | Existing 10,000-row WAL and restore tests. | Counts, exact financial values, and credentials survive where intended. | Host tests provide evidence. Android and live Drive are blocked. Additional host fixtures generated by the Build 28 and Build 63 code migrated and exported with exact balances and both ledger rows preserved. Installed Android tests are pending. |
| UX-01 | Open seven-step walkthrough on a themed host widget. Navigate Next, Back, Get Started and Skip. | Guide controls close and reopen correctly. | Pass. Host screenshot linked in the guide. |
| UX-02 | Open the available-spending explanation in dark mode and light mode at 320 px / 2× text. | Minimum 48 px target and text readable without layout errors. | Pass on host. Android accessibility and TalkBack are blocked. |
| PERF-01 | Profile APK with a representative Android device and 0–10,000 rows. | Compare frame timing, CPU, RAM and navigation to Build 80. | Blocked. No attached test device. |

The repository workflow runs the full suite, including the authentication, ledger, partner sharing and budgeting regression tests. The debug and isolated profile artifacts use synthetic or isolated installations for UAT. Follow-up commits

## Build 83 follow-up

| Coverage | Automated evidence | Android status |
| --- | --- | --- |
| PS-01, 02, 09–16, 18, 19, 22 | Invite gating and exact read-back, signed-envelope tests, synthetic v3 host and guest slots, ordered assembly, duplicate and interrupted requests, digest validation and isolation. Full per-case Android acceptance remains open. | Blocked. No authorized live deployment or Android device pair. |
| PS-03–08, 17, 20, 21 | Flutter retains the verified room on initial failure, keeps old peer data, uses a shared code entry for QR, and applies verified partner view state without a personal ledger merge. | Blocked. QR, bidirectional display, restart and device data preservation unexecuted. |
| Build 83 regression suite | CI re-runs the existing Riverpod, SQLite, widget and security tests. The owner reported the preceding Build 83 workflows passed except the two defects in this brief. | Follow-up APK UAT pending. |

## Build 86 follow-up

Host regressions verify the ContentService redirect, Google sign-in detection, the credential-only v3 preflight request and sanitized spreadsheet failures. Apps Script tests cover integrity and staging as well as the case where capability succeeds while spreadsheet access fails. The authorized live experiment exercised both slots and an incomplete upload. Device-level sync, authentication, Settings, performance, Drive and native Android upgrade acceptance remain pending. Older host fixtures and previous owner UAT remain historical evidence.

## Credit card billing feature

The isolated feature branch starts at accepted Build 88. Host tests cover schema migration, ledger effects, backup and restore, private metadata, boundary dates and accessible widget layouts. Native Android and live service regression cases remain pending. [Credit card billing test report](CREDIT_CARD_BILLING_TEST_REPORT.md)

## CC-UI-001-A

The Build 91 failure was independently reproduced at the host pixel level. The production source patch is restricted to the Accounts bar layout and color tokens. The [consolidated matrix](CC_UI_001_REGRESSION_REPORT.md) distinguishes Build 91 device evidence, candidate host regressions, and device work still pending against the accepted Build 88 baseline.

The standalone host run with the legacy golden pixel comparison enabled reproduced the same pre-existing PremiumErrorWidget difference on the Build 91 source and the candidate, at 1,497 pixels (0.29%). The widget, golden image and test configuration were left as-is. CI retains its existing golden settings. The new bar pixel checks run in both environments.
