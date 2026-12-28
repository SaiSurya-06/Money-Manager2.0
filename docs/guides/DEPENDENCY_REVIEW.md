# Dependency review

Reviewed on 18 December 2026 with `flutter pub outdated` and the pub.dev advisory
list for each of the 164 packages in `pubspec.lock`.

## Toolchain

- Flutter 3.27.4 (Dart 3.6), pinned in `.github/workflows/flutter_ci.yml`.
- Android build: Android Gradle Plugin 8.7.3, Gradle 8.10.2, compile and target SDK 35.
- The Flutter version is deliberately not changed together with the application ID change.
  Move it in its own change, with the full test run and a device check.

## Advisories

| Package | Locked version | Advisory | Affected versions | Applies |
|---|---|---|---|---|
| archive | 3.6.1 | Path traversal; filename spoofing | before 3.3.8 | No |
| http | 1.6.0 | Header injection | before 0.13.3 | No |

No advisory applies to a locked version.

## Older lines

Many direct packages are one or more major versions behind (for example `go_router` 14,
`flutter_riverpod` 2, `fl_chart` 0.68, `share_plus` 7, `flutter_local_notifications` 17).
None has an applicable advisory, so they are left as they are. Upgrade them in small groups,
each with the full test run and a check on a device. Notification and widget packages
(`flutter_local_notifications`, `home_widget`) come first, because they affect the target SDK.

Re-run this review before each release.
