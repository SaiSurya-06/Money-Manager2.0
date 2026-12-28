> **Archived report.** This is a historical record written at the time of the work it describes. It may not match the current code; the guides in `docs/guides/` and the code are current.

# Android upgrade compatibility

## Build 96 native upgrade acceptance

The owner completed Build 63 → production-signed Build 96 Android upgrade UAT, with eight passes, no uninstall or data clearing, and zero-paise net worth difference. Both APKs use the same independently verified production signer and valid v2 signatures. BUG-005 is closed for this tested pair and signer. Retired-signer migration and broader historical device compatibility remain separate. The sections below record the prior investigation. [Build 96 sign-off](../uat/BUILD_96_UPGRADE_UAT_SIGN_OFF.md)

The published artifacts were inspected with Android build-tools 34.0.0 using `aapt dump badging` and `apksigner verify --verbose --print-certs`. Build 63 also matched the published APK checksum.

| Field | Build 28 | Build 63 |
| --- | --- | --- |
| Application ID | `com.example.money_manager` | `com.example.money_manager` |
| Version name | 1.1.0 | 1.1.1 |
| Version code | 5 | 63 |
| Min / target SDK | 26 / 34 | 26 / 34 |
| Signature scheme verified | v2 | v2 |
| v3 or v3.1 verified | No | No |
| SHA-256 of signing certificate | `91104c4a2ce8535d81f74cf8e5a6d3dcbe99a9ee181d32932fc7164000b78ada` | `be036266d1f5fec18450e0bf3d45ae31bdb87c9ef9581e4b742933718788feea` |

The package and version values permit an upgrade, but the signing identity changed. With these artifacts, Android is expected to reject replacement of Build 28 with Build 63. An actual `adb install -r` result was not collected because no device was attached. The branch keeps the production package identifier and the separate debug suffix, accepts only the configured approved signing identity, rejects the retired certificate and enforces a version code higher than the known distributed baseline. A signed-build-only workflow mode produces an internal artifact and checksum under the protected release environment.

A signing lineage requires trusted key custody and depends on Android version and distribution channel. A supported store-managed signing path would need independent evidence. The former signing key was exposed and remains retired. The bare APK findings do not establish a secure lineage for this distribution. A v3 lineage, even if available through a trusted channel, would not give Android 26–27 the same rotation support.

## Controlled migration for release-owner approval

1. Retain the installed app and existing data. Establish which installed builds can create restorable backups, including customers who still have Build 28.
2. In a controlled pilot using test data, save a SQLite export outside app-private storage. Validate the actual saved file and restore it into an isolated target-signed installation. Compare transaction counts and opening and current balances in minor units. Verify local PIN setup, restart and offline access.
3. Proceed only once the source and target combination is proven and the release owner approves a written migration plan. Keep the original installation and external copy through validation wherever an isolated device allows it.

Do not direct users to remove their installed app until the export and independent restore have been verified. BUG-005 remains a release blocker.

## Profile APK audit and candidate signing

| Inspected APK | Package | Version | Android code | Certificate SHA-256 |
| --- | --- | --- | --- | --- |
| Profile 83 | `com.example.money_manager.profile` | 1.1.2 | 7 | `12c55b317c297a8caaf96760a93f47ee83d3b90a7760733ad708292220efcaea` |
| Profile 86 | `com.example.money_manager.profile` | 1.1.2 | 7 | `49a36095b3f276293df96f1f3ff53871ac104116239be6b49102351383b22b69` |

Both actual APKs verify with v2. Neither verifies with v3 or v3.1. Android cannot replace one with the other through its standard installer. Ordinary CI artifacts continue to use a development signer. The optional stable internal job signs both isolated packages with a single dedicated certificate. Adopting it establishes a new upgrade baseline. Preserve existing test installations and use a spare device or isolated Android user for the new baseline.

The repository owner can provision the dedicated PKCS12 keystore locally with `keytool -genkeypair -storetype PKCS12 -keyalg RSA -keysize 3072 -validity 10000 -alias money-manager-internal -keystore money-manager-internal.p12`. Keep a secure offline copy. Configure environment `android-internal` with required reviewers and restrict it to the stabilization branch. Set secrets `INTERNAL_KEYSTORE_BASE64`, `INTERNAL_STORE_PASSWORD`, `INTERNAL_KEY_PASSWORD`, and `INTERNAL_KEY_ALIAS` using secure GitHub environment settings. Pin `INTERNAL_CERT_SHA256` from `keytool -list -v -keystore money-manager-internal.p12 -alias money-manager-internal`. Set `PRODUCTION_CERT_SHA256` to the approved production fingerprint for the separation check. Dispatch the stabilization workflow with `sign_internal_apks` enabled for two successive workflow runs. Rerunning one workflow reuses its code.

For production, an authorized owner should inspect the approved keystore using `keytool -list -v -keystore <local-keystore> -alias <release-alias>` on a controlled machine. Compare its SHA-256 with Build 63's measured digest above. When they match, configure or confirm `RELEASE_CERT_SHA256` and the existing secrets in `android-release`. Keep publication disabled. With owner authorization and the candidate on the default branch, dispatch only `build_signed_apk`. Verify the exported APK metadata, signature and checksum before installing. A mismatch means production signing compatibility remains blocked. The retired Build 28 key is excluded.

## Android acceptance still required

Use both successive Profile APKs of the same approved signer, then authorized production-signed APKs. Test normal update, mismatched signer, isolated package, downgrade, cancellation, database migration, restart and a second compatible upgrade. Document exact before/after/restart ledger counts and paise values. No approved internal or production signing credentials were used, and there are no Android installation or financial reconciliation results for this candidate.

## Build 92 release audit

Verified all 30 currently attached production APK assets across 28 GitHub releases. All use `com.example.money_manager` and verify with APK v2. The checked artifacts have no verified v3 or v3.1 signing lineage. The latest public release remains Build 63. [Per-APK inventory and SHA-256 checksums](../../release-audit/production-apk-inventory.tsv)

| Published installs | Verified Android code | Certificate |
| --- | --- | --- |
| Builds 60 and 63 | 60 and 63 | Build 63 approved continuity target, `be036266d1f5fec18450e0bf3d45ae31bdb87c9ef9581e4b742933718788feea` |
| Build 29 ARMv7, ARM64 and x86_64 | 1005, 2005 and 4005, respectively | Retired signer below |
| All other audited legacy releases through Build 46 | 5 | Retired signer `91104c4a2ce8535d81f74cf8e5a6d3dcbe99a9ee181d32932fc7164000b78ada` |

Android's signer check independently blocks native replacement of retired-signer installations. The high Build 29 codes also show why release filenames cannot prove version ordering. On the Build 63 signing lineage, candidate version codes must exceed the highest previously distributed compatible code, currently 63, and each prior authorized candidate used on the test device. If the owner requires a global numeric floor above all archived releases, separately approve a workflow version-code allocation above 4005 before building. Changing only the version will not enable replacement of a retired-signer installation.

The protected `android-release` environment exists and admits main. Its certificate variable and secret listing returned HTTP 403 in this session, so access to a compatible production keystore could not be established. The environment inventory did not contain `android-internal`. Neither workflow was dispatched, and no keys were downloaded, generated, or inspected. No Android test device or upgrade execution evidence was available. [BUG-005](https://github.com/SaiSurya-06/MoneyManager-App/issues/12) · [Signing tracker](https://github.com/SaiSurya-06/MoneyManager-App/issues/15)

### Owner signing setup

1. On a controlled machine run `keytool -list -v -keystore <approved-local-keystore> -alias <alias>`. Compare the certificate SHA-256 to Build 63 above and confirm key custody. If absent, compromised or different, stop. Do not reuse a retired key. Agree a separately approved, verified backup-and-restore migration for affected installs before distributing an APK under a different signer. Keep the original installation and independently restore and reconcile a synthetic backup first.
2. In **Settings → Environments → android-release**, restrict releases to approved main and require an independent reviewer where supported. Set environment secrets `RELEASE_KEYSTORE_BASE64`, `STORE_PASSWORD`, `KEY_PASSWORD`, `KEY_ALIAS` and variables `RELEASE_CERT_SHA256`, `RELEASE_PREVIOUS_VERSION_CODE`. Use 63 as the compatible floor only if the owner confirms that no higher compatible artifact was distributed. Leave `ANDROID_RELEASE_PUBLICATION_ENABLED` unset or false.
3. For future Profile builds, provision a separate owner-held test keystore and retain a secure offline copy. The dedicated internal PKCS12 example is above. Add environment `android-internal` with required reviewers and approved deployment branches `feature/credit-card-billing-cycle` and, if needed, `fix/production-stabilization`. Add the four existing workflow secrets `INTERNAL_KEYSTORE_BASE64`, `INTERNAL_STORE_PASSWORD`, `INTERNAL_KEY_PASSWORD`, `INTERNAL_KEY_ALIAS` and the variables `INTERNAL_CERT_SHA256` and `PRODUCTION_CERT_SHA256`, using their independently verified public digests. Use encrypted environment settings only. As an alternative for the base64 payload, pipe `base64 < money-manager-internal.p12 | tr -d '\n' | gh secret set INTERNAL_KEYSTORE_BASE64 --repo SaiSurya-06/MoneyManager-App --env android-internal`. Keep key material and passwords out of chat, issue bodies, shell arguments and repository files.
4. After authorized provisioning and test approval, run **Flutter CI/CD** twice on the accepted feature ref with only `sign_internal_apks` enabled. Use separate dispatches rather than retrying a run. The resulting Profile APKs use `com.example.money_manager.profile`, the pinned internal signer and increasing version codes. Existing development-signed Build 92 cannot be assumed compatible with that internal key. Start this pair on an isolated Android user or device.
5. After approved integration and production signing confirmation, dispatch on main with only `build_signed_apk` enabled. Verify the selected SHA, actual APK package and version, signer, signature scheme and SHA-256 checksum. Retain the artifact for protected UAT. Publication is a later owner gate.

### Native upgrade test plan

1. Verify both APKs with `apksigner verify --verbose --print-certs`, inspect package and code with `aapt dump badging`, and compare downloaded SHA-256 against the workflow sidecars. Validate matching package and signer and a strictly increasing code in each compatible pair. Record both SHAs, codes, fingerprints, OS version and device model.
2. On an isolated Android user or spare device install the first stable Profile candidate. Create synthetic accounts, opening balances, income, expense, transfers and a partial card settlement. Configure billing, Money Map, PIN, settings and an authorized synthetic Partner Sharing room. Record all signed balances (including opening), credit limit and billed/unbilled/available amounts, net worth in paise, transaction counts, budget rows, settings and partner config. Save an independent test backup.
3. Open the second APK through Android's installer and capture the offered update. Install over the first and retain its app data. Confirm PIN/access, launch, recheck all fields and restart. Require zero paise difference and exact nonfinancial records. Verify cancellation, mismatched signer, lower version code, separate package identity, and a subsequent compatible update on synthetic installations.
4. Repeat with authorized production-signed copies. Test distributed Build 63 to the production candidate to exercise the historical schema migration. Mark features absent from Build 63 as not applicable at its baseline. Then use a compatible successive production-signed pair with billing enabled to verify schema-17 data persists through replacement. Conduct final production-signed Release APK UAT independently.
5. Negative and legacy migration tests use an isolated source and target. Confirm that native replacement rejects a retired signer and that an independently restored backup reconciles before any approved rollout step. Keep real data installations intact.
