> **Archived report.** This is a historical record written at the time of the work it describes. It may not match the current code; the guides in `docs/guides/` and the code are current.

# Publish the exact accepted Build 96 APK

## Decision and current blocker

GitHub Releases can host the existing APK byte-for-byte. The workflow on `main` has no artifact-promotion mode. Its `publish_release` path rebuilds and signs, sets the Android version code from that run number, then publishes. Dispatching it for this release would produce a different artifact. Keep that input off.

The dedicated review PR proposes a **promotion-only workflow** for the default branch. It uploads the tested bytes as-is through the existing protected environment. The workflow awaits review and merge approval. No promotion dispatch, tag, draft, or publication has been made.

## Secure artifact retention

Run #96's artifact is available at audit time and expires **9 December 2026 at 02:10 IST** (8 December 20:40 UTC). On a controlled machine, select **MoneyManager-signed-candidate-96** in [run #96](https://github.com/SaiSurya-06/MoneyManager-App/actions/runs/46738458953) and save its original ZIP to an owner-controlled restricted location. Its SHA-256 is `a36925ebe2bc8e784be1f09c5a42b2c1297b6cd384cf77e68823c5563d2556ad`. Verify it with `sha256sum` before extracting into a clean private directory. A locally checked working copy is ephemeral. Keep a separate durable copy before expiry.

Retain the original ZIP and the three extracted files together. Preserve the APK `Money-Manager-1.1.2-build96.apk`, its `.apk.sha256` sidecar and its `.apk.metadata.txt` file. Use a read-only or versioned encrypted folder with access limited to authorized release operators and an independent encrypted backup. Keep the identification record next to the files with repository, run ID and attempt, artifact ID, source ref and commit, APK checksum and approved certificate fingerprint from this plan. Verify the files on both stores. Never include a keystore or signing credentials, and preserve the APK bytes exactly.

The proposed workflow retrieves only the pinned original Actions artifact in both dispatches. Complete both before expiry or stop. If it expires, retain the exact local copy and review a separate authorized retrieval change with the same pins and controls. The workflow has no local-upload or substitute-artifact input.

## Exact verification

Download [artifact 15539015197](https://github.com/SaiSurya-06/MoneyManager-App/actions/runs/46738458953/artifacts/15539015197) from [run 46738458953](https://github.com/SaiSurya-06/MoneyManager-App/actions/runs/46738458953). Confirm the run completed successfully, the protected signed-candidate job succeeded, and the run is on `main` at `5f652467f344d8af617f7a28e5f7fcb80f37a279`. Select `MoneyManager-signed-candidate-96`; the similarly named Debug artifact belongs to another package and signer. Extract the three files into a clean directory. Run the following checks with Android build-tools 34.0.0 on the path.

```bash
set -euo pipefail
apk=Money-Manager-1.1.2-build96.apk
sha256sum -c "$apk.sha256"
printf '%s  %s\n' '077b2f7f6b145fa43139d8aae94c7cca9ff36b4d06a292c9bc78060d9c7942e8' "$apk" | sha256sum -c -
badging=$(aapt dump badging "$apk")
grep -F "package: name='com.example.money_manager' versionCode='96' versionName='1.1.2'" <<< "$badging"
grep -Fx "application-label:'Money Manager'" <<< "$badging"
report=$(apksigner verify --verbose --print-certs "$apk")
actual=$(awk -F ': ' '/certificate SHA-256 digest:/ {print tolower($2)}' <<< "$report")
[[ "$actual" == 'be036266d1f5fec18450e0bf3d45ae31bdb87c9ef9581e4b742933718788feea' ]]
```

The independent pinned hash is required in addition to the sidecar check. Verify that code 96 is above the last released compatible code. At audit time that is 63. Also confirm no newer production APK has been distributed through another channel. [Accepted identity](../uat/BUILD_96_UPGRADE_UAT_SIGN_OFF.md)

## Security review and owner approval points

- **PR approval.** Review the dedicated workflow, Python policy, mocked tests, and Build 96-only notes before merging. PR validation uses a read-only job without deployment or release privileges. The production workflow accepts owner dispatch and triggering identity on this repository's default `main` ref only. There are no artifact IDs, tags, or source commits supplied by users.
- **Environment setup.** Keep the existing `android-release` environment restricted to main. Where supported, configure independent required reviewers, prevent self-review and disallow bypass. Confirm these settings in GitHub before either dispatch. Keep `ANDROID_RELEASE_PUBLICATION_ENABLED=false`. The workflow also requires the protected `RELEASE_CERT_SHA256` to match the approved signer and the protected previous version code to be below 96. No signing secrets are read. Production uses Actions read and contents write, and checkout credentials are not persisted. The job uses runner Android build-tools 34.0.0 and stops if they are unavailable.
- **Immutable input.** Verify the exact successful main workflow run and attempt, successful protected candidate upload, fixed artifact ID and ZIP hash, exact allowlisted filenames, APK hash and sidecar, package, code, version and sole approved signing certificate. The retired certificate is rejected. The latest public tag must still be the audited Build 63 tag. Concurrent promotion runs are serialized. Keep other release workflows idle during the promotion window and restrict write access to releases and the Build 96 tag, since GitHub does not provide a compare-and-swap publish API.

## Draft and publication procedure

1. **Draft approval.** After merge and owner authorization to prepare a draft, dispatch **Promote accepted Build 96** on `main`, select `draft` and enter the exact pinned APK SHA-256. The protected switch must remain `false`. Approve the protected job where supported. It rejects a pre-existing tag or release, creates tag `v1.1.2-build96` at the tested source commit, creates a draft with unchanged APK, sidecar and metadata, and re-downloads each draft file for exact byte comparison. Review the draft and [Build 96-only release notes](BUILD_96_RELEASE_NOTES.md). If a tag or draft is left by a failed run, stop and review with the owner before any cleanup or retry.
2. **Final UAT and publication approval.** Complete and sign off the [final signed Android checklist](RELEASE_READINESS_REPORT.md) on the exact Build 96 bytes. Give separate explicit publication approval for this SHA-256 after reviewing draft verification. Only then temporarily set the protected publication switch to `true` and dispatch `publish` with the exact SHA-256, followed by the protected reviewer gate where supported.
3. **Publish and verify.** The publish dispatch re-verifies the source and all draft assets, checks tag target and draft metadata again, publishes the existing draft, and re-downloads all public assets over HTTPS for byte comparison. If post-publication verification fails, treat it as a release incident and stop distribution pending investigation. Record the release URL, tag, checksum and approval evidence. Restore the publication switch to `false` promptly and record 96 as the highest published compatible code once confirmed.

## Legacy installation guidance

Published Builds 60 and 63 share the approved signer. Only the Build 63 → 96 device path is verified in this sign-off. Historical retired-signer APKs cannot be replaced in place with Build 96. Keep the installed app and real data intact. Verify a supported external backup and independently restore it on an authorized isolated target, then reconcile balances, opening balances, net worth and record counts before any separately approved migration. Never reuse the retired signing key. [Per-APK compatibility and migration evidence](ANDROID_UPGRADE_COMPATIBILITY_REPORT.md)
