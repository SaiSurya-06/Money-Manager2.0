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

## Baseline recorded 21 December 2026 (step 1 done)

- Pinned: Flutter 3.27.4 (Dart 3.6.2). Newest stable published: Flutter 3.50.3 (Dart 3.14.3, 10 December 2026), so the gap is large and the two-hop route above applies.
- `flutter pub outdated`: all 29 direct dependencies are behind the newest release; 38 locked versions could move inside current constraints and 23 constraints block a newer resolvable version. `crypto` and `http` can move to latest with no constraint change.
- Largest jumps among packages that touch the platform: `flutter_local_notifications` 17.2.4 to 23.2.0, `home_widget` 0.6.0 to 0.11.0, `mobile_scanner` 4.0.1 to 7.5.1, `permission_handler` 11.4.0 to 13.1.1, `share_plus` 7.2.2 to 13.3.1, `file_picker` 8.3.2 to 13.6.3, `google_sign_in` 6.2.2 to 7.2.0, `local_auth` 2.3.0 to 3.0.4, `go_router` 14.8.1 to 18.2.1, `flutter_riverpod` 2.6.1 to 3.5.0. Each of these needs its own commit and a device check (notifications, widget, QR scan, backup, sign-in).
- Discontinued transitive packages reported: `js`, `build_resolvers`, `build_runner_core` (build tooling only, nothing ships).
- `cupertino_icons` and `animations` are already removed. `json_annotation` is listed in `pubspec.yaml` but nothing in `lib/` imports it; it was left alone because removing a declared dependency changes the lockfile that the Build 117 upgrade candidate is built from.
- The upgrade itself changes every installed copy's native code, so it must come after the Build 117 in-place update has been verified on a device, not before.

## Owner decision needed

Choose when to start and which Flutter version to target (the latest stable at that time is the default). Until then this item stays open: the pin is deliberate, the unused packages are already removed, and the plan above is ready.
