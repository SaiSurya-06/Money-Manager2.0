> **Archived report.** This is a historical record written at the time of the work it describes. It may not match the current code; the guides in `docs/guides/` and the code are current.

# Build 96 native Android upgrade sign-off

The repository owner executed the actual upgrade from published Build 63 to production-signed Build 96 and reported **8/8 PASS**. This report records the owner's evidence.

| Scenario | Owner-executed Android result |
| --- | --- |
| Android offers Update | PASS |
| Build 96 installs over Build 63 | PASS |
| PIN and login work after upgrade | PASS |
| Account and opening balances match | PASS |
| Transaction records and counts are preserved | PASS |
| Net worth matches exactly | PASS, zero-paise difference |
| Money Map and settings remain available | PASS |
| App restarts without data loss | PASS |

The owner did not uninstall the app or clear its data. Acceptance covers this tested upgrade pair on the Build 63-compatible production signing identity. Legacy installations using the retired certificate still require a verified backup-and-restore migration. Build 60 has the same signer and a lower code, with no owner-reported device test for that pair.

## Accepted candidate identity

| Field | Value |
| --- | --- |
| App ID | `com.example.money_manager` |
| Version and code | `1.1.2` and `96` |
| Build source | `main` at `5f652467f344d8af617f7a28e5f7fcb80f37a279` |
| APK | `Money-Manager-1.1.2-build96.apk` |
| APK SHA-256 | `077b2f7f6b145fa43139d8aae94c7cca9ff36b4d06a292c9bc78060d9c7942e8` |
| Certificate SHA-256 | `be036266d1f5fec18450e0bf3d45ae31bdb87c9ef9581e4b742933718788feea` |

Separate automated evidence includes 164 Flutter and three Apps Script tests passing in run #96. An independent Android build-tools comparison verified APK v2 signatures for Builds 63 and 96, the matching certificate, both sidecar checksums, and the increasing code. [Artifact 15539015197](https://github.com/SaiSurya-06/MoneyManager-App/actions/runs/46738458953/artifacts/15539015197) · [CI run](https://github.com/SaiSurya-06/MoneyManager-App/actions/runs/46738458953)

BUG-005 is verified and closed for the tested scope. Production signing verification passed. Final production-signed regression UAT and explicit owner publication approval remain separate. [BUG-005](https://github.com/SaiSurya-06/MoneyManager-App/issues/12) · Final release checklist
