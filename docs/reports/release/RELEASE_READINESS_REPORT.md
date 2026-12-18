> **Archived report.** This is a historical record written at the time of the work it describes. It may not match the current code; the guides in `docs/guides/` and the code are current.

# Release readiness

## Build 96 native upgrade acceptance

The owner accepted the native Build 63 → Build 96 upgrade. Production signer verification and BUG-005 for the tested pair passed. Production remains on hold for final regression UAT of the exact signed artifact, merge approval and environment verification for the proposed protected promotion-only route, and explicit publication authorization. Historical checklist entries below predate this acceptance. [Sign-off](../uat/BUILD_96_UPGRADE_UAT_SIGN_OFF.md) · [Publication plan](BUILD_96_PUBLICATION_PLAN.md)

## Build 92 final acceptance

Build 92 is functionally accepted by the repository owner. Production remains on hold. The historical notes below predate sign-off. [Owner sign-off](../uat/BUILD_92_UAT_SIGN_OFF.md) · [Branch audit](BRANCH_INTEGRATION_AUDIT.md) · [Signing and upgrade](ANDROID_UPGRADE_COMPATIBILITY_REPORT.md)

**Hold production publication.** The signer mismatch between the actual Build 28 and Build 63 APKs is confirmed. Continued in-place installation from the retired signer has no verified secure path. A controlled migration requires source-side export and independent destination restore trials, plus explicit release-owner approval.

| Issue | Status | Release evidence still needed |
| --- | --- | --- |
| BUG-001 | Fixed — Awaiting Verification | Android cold, warm and PIN timing with median and P95, plus biometric and offline checks |
| BUG-002 | In Progress | Device profiling across dataset sizes and reproduction of the reported freeze paths |
| BUG-003 | Fixed — Awaiting Verification | Two isolated Android devices, production-like endpoint and supported peer versions |
| BUG-004 | Fixed — Awaiting Verification | Light/dark, dynamic text, TalkBack, and phone-width device sweeps |
| BUG-005 | Blocked | Secure migration approval and witnessed APK install and data-preservation test |
| BUG-006 | Fixed — Awaiting Verification | Android storage, backup/restore of migrated data, legacy SQLite fallback, and Drive |

The repository includes the [root cause analysis](../incident/ROOT_CAUSE_ANALYSIS.md), [performance report](../testing/PERFORMANCE_OPTIMIZATION_REPORT.md), [partner sync report](../incident/PARTNER_SYNC_REMEDIATION_REPORT.md), [Money Map captures](../migration/MONEY_MAP_UX_REDESIGN_REPORT.md), [APK inspection](ANDROID_UPGRADE_COMPATIBILITY_REPORT.md), [SQLite export evidence](../migration/DATABASE_EXPORT_RESTORE_REPORT.md), [regression matrix](../testing/REGRESSION_TEST_REPORT.md), and financial reconciliation.

The protected signing workflow is configured for an internal candidate without publication. No approval to publish or execute a migration was supplied.

## Failed Android UAT follow-up

Keep production on hold. The backup failure remains **Reopened** until Android Save and Share can be verified on the tested installation and the restored ledger reconciles. The month and daily metric updates are **Fixed — Awaiting Verification** pending phone UAT. Signing compatibility remains **Blocked** independently. [UAT remediation report](../uat/UAT_DEFECT_REMEDIATION_REPORT.md)

## Build 80 follow-up decision

**Hold production publication.** BUG-007 requires exact before/after/restart reconciliation on the affected Android installation for Save and Share. The original observed account change remains unconfirmed. Device performance targets and UX acceptance remain open. The signing incompatibility is an independent blocker. CI produces isolated debug and profile candidates for UAT.

## Build 86 follow-up

**Production publication remains on hold.** BUG-003 remains open pending the original Android incident trace and two-device acceptance. The authorized live deployment passed synthetic protocol verification. BUG-005 remains blocked on protected signer provisioning and witnessed native Android upgrades with exact financial reconciliation. CR-001 removed the app-specific update flow. Release publication additionally requires the `ANDROID_RELEASE_PUBLICATION_ENABLED` variable to be set to `true` in the protected production environment after approval. [Upgrade evidence](ANDROID_UPGRADE_COMPATIBILITY_REPORT.md)

## Credit card billing candidate

Production publication remains on hold. The isolated Profile candidate is for card creation, schedule edits, billing and settlement checks, larger text, and partner privacy UAT. The separate production signing and native Android upgrade blockers still require owner verification. [Credit card billing test report](../testing/CREDIT_CARD_BILLING_TEST_REPORT.md)

## CC-UI-001-A

Production remains on hold. Candidate Android bar rendering and the three remaining UAT scenarios require device acceptance. BUG-005 and production credential verification remain separate release blockers. [Candidate evidence and isolated UAT instructions](../testing/CC_UI_001_REGRESSION_REPORT.md)

## Production release checklist after Build 92 sign-off

- [x] Owner-executed Android functional UAT accepted. Credit-card scenarios 11/11 and application regression 15/15.
- [x] Build 92 CI green. 164 Flutter tests and three Apps Script tests.
- [x] APK inventory and native-upgrade compatibility audit. All 30 currently attached production APKs measured.
- [x] Main/stabilization/feature ancestry and non-mutating merge simulation. Accepted tree preserved.
- [ ] Owner approves the integration plan and reviewed merge to main. Refresh refs and rerun CI at the approved SHA.
- [ ] Owner confirms custody of the Build 63-compatible production certificate and protects production deployment approvals. Keep publication disabled.
- [ ] Owner provisions stable internal environment credentials or confirms its status separately.
- [ ] Restricted production-signed Release candidate generated after both integration and signing approval. Inspect package ID, increasing code, signer and checksum.
- [ ] Real-device upgrades pass on synthetic data, including Build 63 to candidate and a successive signed pair. Reconcile to zero paise before, after and after restart.
- [ ] Owner completes production-signed Release APK UAT and approves publication separately. Verify the public artifact before any distribution.

| Tracking item | Current state |
| --- | --- |
| CC-UI-001 and CC-UI-001-A | Closed as owner-verified functional UAT. [Issue #14](https://github.com/SaiSurya-06/MoneyManager-App/issues/14) |
| BUG-005 | Blocked on matching signing identity and actual Android data-preserving upgrade evidence. [Issue #12](https://github.com/SaiSurya-06/MoneyManager-App/issues/12) |
| Signing and stable internal environment | Awaiting protected owner configuration. [Issue #15](https://github.com/SaiSurya-06/MoneyManager-App/issues/15) |
| Golden screenshot | Reproducible historical host mismatch. Reference correction remains a separate review. [Issue #13](https://github.com/SaiSurya-06/MoneyManager-App/issues/13) |

## Final Build 96 production-signed regression checklist

| Gate | Status |
| --- | --- |
| Build 92 owner functional UAT | PASS, 11/11 credit-card and 15/15 application checks |
| Integration and run #96 signing on main | PASS |
| Exact package, version/code, certificate and APK checksum | PASS |
| Owner Android Build 63 → 96 replacement, data retention and restart | PASS, 8/8 |
| Final regression UAT on the exact production-signed Build 96 bytes | Pending owner execution and sign-off |
| Protected promote-existing-APK route | Prepared for dedicated PR review. Merge approval and environment checks pending |
| Final publication | Pending explicit owner approval |
| Retired-signer legacy migration | Separate. Require a validated independent restore before rollout to affected users |
| Stable internal Profile signer | Separate internal test-track item [#15](https://github.com/SaiSurya-06/MoneyManager-App/issues/15) |

- [ ] Verify the exact signed Build 96 identity and record checksum, installer source, device and Android version. Use a spare device or isolated user with synthetic data for additional tests.
- [ ] Re-run PIN/login, resume, navigation and restart. Confirm Accounts, Dashboard/Net Worth, Ledger, account editing, transactions and transfer behavior.
- [ ] Reconcile signed balances, opening balances, transaction counts, credit-card limits and billed/unbilled amounts in paise. Verify the segmented utilization bar, then exercise a synthetic payment and statement transition.
- [ ] Exercise startup, resume, tab changes and scrolling in Accounts and Ledger. Record any lag, freezes or Android responsiveness warnings on the test device.
- [ ] Check Money Map month boundaries and rollover, settings, large text, both themes and accessibility. Verify App Updates remains absent.
- [ ] Verify Partner Sharing in both directions on authorized devices, with synthetic data, privacy filtering and interruption recovery.
- [ ] Save and share SQLite, export JSON and CSV, verify no data changes during export, and restore a supported backup into an independent synthetic installation.
- [ ] Record all outcomes separately from the completed 8/8 native-upgrade UAT and automated suite. Confirm production publication stays on hold until the owner approves the exact APK and protected promotion procedure.

**Golden-test recommendation.** Keep issue [#13](https://github.com/SaiSurya-06/MoneyManager-App/issues/13) open. The pinned standalone host difference was already reproduced on Build 91 and Build 92. Preserve the assertion, reference and CI settings. Treat it as a documented historical exception for this release only if the owner accepts the scoped evidence and final signed UAT shows no related visual regression. Any new or enlarged difference needs review before sign-off. [Investigation](../testing/GOLDEN_TEST_INVESTIGATION.md)

[Exact artifact verification and publication procedure](BUILD_96_PUBLICATION_PLAN.md) · [Production release notes](../../../RELEASE_NOTES.md)
