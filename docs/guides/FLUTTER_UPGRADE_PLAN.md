# Flutter and dependency upgrade plan

Status: **planned, not performed.** The project stays on Flutter 3.27.4 (Dart 3.6.2, January 2025) until the owner decides to start. This plan is written so the work can be done in small, testable steps.

## Why upgrade

- Flutter 3.27.4 no longer receives fixes. New Android SDK and Play Store requirements will eventually need a newer Flutter (the app targets Android SDK 35 today).
- Many packages are one or more major versions behind (`flutter pub outdated` lists them). The longer the gap, the larger each step.

## Where the version is pinned

- `.github/workflows/flutter_ci.yml`: `FLUTTER_VERSION` (used by the Linux jobs; the Windows job clones the same tag).
- `pubspec.yaml`: `environment.sdk` (`>=3.6.0 <4.0.0`) and the dependency constraints; `pubspec.lock` is enforced in CI with `--enforce-lockfile`.
- `README.md` and `docs/guides/CI_CD_GUIDE.md` name the version.
- `android/` Gradle, AGP and Kotlin versions (`android/build.gradle`, `android/settings.gradle`) must match what the new Flutter supports.

## Steps

1. **Baseline.** On a branch from the current main line, run `flutter pub outdated` and record the result. Make sure analyze and all tests pass on CI before starting.
2. **Packages that do not need a new Flutter first.** Raise each package to the newest version the current Flutter accepts, one or two packages per commit, running CI each time. Start with the low-risk ones (`intl`, `path`, `crypto`, `http`, `timezone`) and finish with the ones that touch the platform (`flutter_local_notifications`, `flutter_secure_storage`, `local_auth`, `mobile_scanner`, `file_picker`, `share_plus`, `home_widget`, `google_sign_in`).
3. **Flutter in two hops.** Move to the next stable that keeps Dart 3 (bump `FLUTTER_VERSION`, `pubspec` SDK constraint, Gradle/AGP/Kotlin as the migration notes require), fix what `flutter analyze` reports, then repeat to the latest stable. Two small hops are easier to bisect than one large one.
4. **After each hop:** `flutter analyze --no-pub --fatal-infos`, the full test suite, the perf job, the shrunk release build job, and the `node --test` sync server check.
5. **Android checks that CI cannot do** (run by the owner on a device, see `docs/reports/stabilization-2026-12/ANDROID_MANUAL_UAT_CHECKLIST.md`): in-place update from the previous build keeps data, notifications and the widget work, backup/restore, partner sync, camera scan.
6. **Update the docs** (README, CI guide) and the pinned action SHAs if the workflow changes.

## Risks to watch

- `flutter_local_notifications`, `home_widget` and `mobile_scanner` have changed their Android set-up between major versions; the notification icon and the R8 keep rules (`android/app/proguard-rules.pro`, `res/raw/keep.xml`) need rechecking.
- Material 3 changes can alter colours and text sizes; the golden test (`test/widget_golden_test.dart`) and the large-text layouts need a visual check.
- A newer Dart tightens lints; the repository already uses strict casts and inference.

## Owner decision needed

Choose when to start and which Flutter version to target (the latest stable at that time is the default). Until then this item stays open: the pin is deliberate, the unused packages are already removed, and the plan above is ready.
