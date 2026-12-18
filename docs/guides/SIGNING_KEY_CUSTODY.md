# Release signing key custody

Every installed copy of Money Manager is tied to one signing certificate. Android refuses to update an installed app with an APK signed by a different certificate. If the release key is lost, nobody can update in place any more: users must back up, uninstall, install a new app and restore. This page says who holds what, where the copies are, and what to do when something goes wrong.

**This page contains no keys, passwords or key material and must never be given any.** The certificate fingerprint (SHA-256) is public by design and is kept in the GitHub environment variable `RELEASE_CERT_SHA256`.

## What exists

| Item | Purpose | Where it lives |
|---|---|---|
| Release keystore | Signs production APKs, including the in-place update of Build 117 (application ID `com.example.money_manager`) | GitHub environment `android-release` as secrets, plus the offline copies below |
| Internal keystore | Signs debug and profile APKs for testing only; a different certificate | GitHub environment `android-internal` |
| Retired certificates | An earlier key was exposed in the repository history and must never be trusted again | Their fingerprints are listed in the variable `RETIRED_CERT_SHA256`; the workflows refuse them |

The workflows (`.github/workflows/flutter_ci.yml`) compare the certificate of every signed APK with `RELEASE_CERT_SHA256` and stop on a mismatch. An in-place update of Build 117 is additionally allowed only with Build 117's original certificate.

## Custody rules

1. **Two named custodians** hold the release key: the repository owner and one trusted second person. Their names are kept by the owner outside the repository. Losing one person or one device must not lose the key.
2. **Two offline copies** of the keystore file, each encrypted, on separate physical media (for example two USB drives) stored in two different places. Neither copy is kept on a machine that is online, in the repository, in chat, or in an unencrypted cloud folder.
3. **The passwords are stored separately from the keystore files** (a password manager with an emergency-access contact, or sealed written copies in a different place from the media). A copy of the file without its passwords, or the passwords without the file, is useless, so both must be recoverable.
4. **Two copies of the certificate fingerprint** are recorded, one in `RELEASE_CERT_SHA256` and one in the owner's own records, so a tampered variable is noticed.
5. **GitHub access.** The `android-release` environment restricts deployments to the default branch and needs a reviewer other than the person who started the run. Only the owner can edit its secrets.
6. **Nobody signs on a laptop** for a published release. Releases are signed by the workflow so that every signature is logged.

## Checks that must pass before any release

- The signed APK's certificate fingerprint equals the fingerprint recorded for the release key, and is not in the retired list.
- The application ID, version name and version code in the APK are the intended ones (the workflow checks them).
- Both offline copies were last verified within the last 12 months (see below).

## Yearly verification

Once a year, and after any change of custodian, the owner and the second custodian:

1. Retrieve one offline copy and its passwords, and confirm with `keytool -list -v` that the certificate fingerprint matches the recorded one. Do this on an offline machine and do not paste the output anywhere.
2. Return the copy, note the date and who checked it, and replace any media that is damaged.
3. Confirm the environment secrets still match: run the signing workflow without publishing and check that it reports the expected fingerprint.

## If a key is lost

- **One copy lost, another intact:** make a new encrypted copy from the intact one the same day, and record it. Nothing else changes.
- **All copies lost:** in-place updates are over for existing installs. Plan, in this order: publish a clear notice; release a new build under a new key (and application ID if needed) with the export/restore migration steps from `docs/reports/release/ANDROID_UPGRADE_COMPATIBILITY_REPORT.md`; give users time to back up from the old app; keep the old app installed until each user has restored. Never ask users to uninstall before they hold a verified backup.

## If a key may be exposed

1. Treat it as compromised immediately. Do not sign anything with it.
2. Add its fingerprint to `RETIRED_CERT_SHA256` so the workflows reject it.
3. Rotate every password in the environment, and remove the secrets from `android-release`.
4. Decide with the owner whether a new key can be introduced: Android allows a signing certificate to be rotated only through the platform's signing-lineage mechanism, which needs the old key. If the old key is exposed and also needed for the lineage, assess the risk before the next release and consider the migration route above.

## Owner actions (cannot be done from the repository)

- Name the two custodians and record the offline copy locations.
- Create the encrypted offline copies if they do not exist and run the first verification.
- Set `RELEASE_CERT_SHA256` and `RETIRED_CERT_SHA256` in the `android-release` environment.
- Enable branch protection on the default branch (see `docs/guides/CI_CD_GUIDE.md`).
