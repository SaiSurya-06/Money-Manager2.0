# Android CI and releases

The workflow is `.github/workflows/flutter_ci.yml` (**Flutter CI/CD**). It pins Flutter 3.27.4 (Dart 3.6.2), enforces the checked-in lockfile (`flutter pub get --enforce-lockfile`) and uses third-party actions pinned to full commit SHAs, including `gradle/actions/setup-gradle`.

## What runs and when

Triggers: every push to `main`, `master`, `develop`, `feature/**`, `fix/**` and `av2/**`; every pull request into `main`, `master`, `develop` and `fix/**`; and manual runs (`workflow_dispatch`).

| Job | Runs on | What it checks |
|---|---|---|
| `ci` (Flutter and Apps Script validation) | every run | Android identity gate (only approved uses of `com.example.money_manager`), `flutter analyze --fatal-infos`, all tests except the `perf` tag, the sync server Node test, and on pushes (not pull requests, not `main`) debug and profile APK builds with metadata, permission and certificate checks, plus a debug build with the Build 117 compatible identity |
| `shrunk-release` | every run | Builds a release APK with R8 code shrinking, signed with a throwaway key made inside the run (no secrets), and checks that R8 produced its mapping file. Nothing from this job is ever published. |
| `perf` | every run | The 50,000-row ledger timing test (`test/perf`, tag `perf`) with thresholds roughly ten times a CI runner's normal time, so only a real regression fails |
| `windows-paths` | every run | Path-sensitive tests on Windows |
| `internal-signing` | manual, non-main branches, input `sign_internal_apks` | Signs the debug and profile APKs with the internal key (environment `android-internal`) |
| `release` | manual, only on `main`, input `build_signed_apk` or `publish_release` | Builds and verifies the signed release APK (environment `android-release`), uploads it as a 7-day artifact or publishes it |

Debug and profile APK artifacts are kept for 3 days (they are debuggable builds). Signed internal artifacts are kept for 14 days and signed release candidates for 7.

## Application IDs

The default identity is `com.saisurya.moneymanager`. Build 117 users have `com.example.money_manager`, and only an APK with that ID signed by Build 117's original certificate updates them in place. The release workflow therefore has **no default**: the input `release_application_id` must be set to one of the two IDs, and the step fails when it is left at `choose-explicitly`. See `RELEASE_NOTES.md` for what users are told.

## Configure production signing

Create the GitHub Actions environment `android-release`, restrict deployments to the default branch, and require a reviewer. Configure these environment secrets:

- `RELEASE_KEYSTORE_BASE64`
- `STORE_PASSWORD`
- `KEY_PASSWORD`
- `KEY_ALIAS`

Set the environment variables `RELEASE_CERT_SHA256` (the approved certificate fingerprint, obtained independently of the build output), `RETIRED_CERT_SHA256` (fingerprints that must never be accepted, comma separated), `RELEASE_PREVIOUS_VERSION_CODE` (the highest version code already distributed; the workflow defaults to 63, or 117 when updating Build 117) and `ANDROID_RELEASE_PUBLICATION_ENABLED` (`true` to allow publishing). The internal key uses the `android-internal` environment (`INTERNAL_KEYSTORE_BASE64`, `INTERNAL_STORE_PASSWORD`, `INTERNAL_KEY_PASSWORD`, `INTERNAL_KEY_ALIAS` and the variable `INTERNAL_CERT_SHA256`).

Who holds the key, where the offline copies are and what to do when it is lost or exposed: [SIGNING_KEY_CUSTODY.md](SIGNING_KEY_CUSTODY.md). Existing installations need a compatible signing identity; when that is unavailable, arrange a verified export and restore migration before telling users to replace an install. The previously tracked signing material must be treated as exposed.

## Publish

Run **Flutter CI/CD** manually from `main`, choose `release_application_id`, and select **Build and verify a signed APK for internal testing** to create a private workflow artifact. To publish after release-owner approval, also select **Publish a signed APK from the default branch**. The workflow verifies the certificate, application ID, version, application label and APK checksum, and creates a draft release that is then published.

Release version names come from `pubspec.yaml`. For version 1.1.2 and workflow run 70, the release is named **Money Manager 1.1.2 (Build 70)** and the asset is `Money-Manager-1.1.2-build70.apk`. The Android version code is the workflow run number plus `VERSION_CODE_OFFSET` (120, because this repository's run counter restarted when the project moved), and must exceed the previous production version code.

## Owner action: protected main (branch protection)

Branch protection is a repository setting, so it cannot be changed from a pull request. Until it is on, the release job can run from an unprotected `main`. Do this once in **Settings, Branches, Add rule** for `main`:

1. Require a pull request before merging, with at least one approval, and dismiss stale approvals.
2. Require status checks to pass before merging: `Flutter and Apps Script validation`, `Shrunk (R8) release build with a throwaway key`, `Ledger performance thresholds (50,000 rows)` and `Path-sensitive tests on Windows`.
3. Require branches to be up to date, block force pushes and deletion, and include administrators.
4. Merge the audit branch (`fix/audit-v2`) into `main` through a pull request so that every change has been built as a shrunk release before it can ship. `main` is an ancestor of `fix/audit-v2` (161 commits behind, none ahead at the time of writing), so the pull request is a plain fast-forward of history; do not push to `main` directly.

Instead of the clicks above, the same rule can be created in one step from a ready file: `gh api -X POST repos/SaiSurya-06/Money-Manager2.0/rulesets --input docs/guides/main_branch_ruleset.json` (run by the repository owner; it needs the owner's own sign-in). The file requires a pull request with 0 approvals because a single owner cannot approve their own pull request and would be locked out; raise `required_approving_review_count` to 1 once a second reviewer exists (see SIGNING_KEY_CUSTODY.md). The four required check names in the file are the exact job names in `.github/workflows/flutter_ci.yml`; if a job is renamed, change the file too.
