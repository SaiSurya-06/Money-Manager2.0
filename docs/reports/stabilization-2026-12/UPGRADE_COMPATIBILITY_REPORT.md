> **Archived report.** This is a historical record written at the time of the work it describes. It may not match the current code; the guides in `docs/guides/` and the code are current.

# Android In-Place Upgrade Compatibility Report — 1.1.4 candidate

Baseline reference: `docs/reports/release/ANDROID_UPGRADE_COMPATIBILITY_REPORT.md` (Build 63 → 96).

## Identity preserved
| Item | Value | Source |
|---|---|---|
| Application ID | `com.example.money_manager` | `android/app/build.gradle:63` (unchanged) |
| Signing | release config from CI secrets; certificate pinned to Build 63 fingerprint in `flutter_ci.yml` (unchanged) | CI |
| Version name | `1.1.4` (pubspec bumped from 1.1.3) | `pubspec.yaml` |
| Version code | `GITHUB_RUN_NUMBER`, CI asserts `> RELEASE_PREVIOUS_VERSION_CODE` | CI (unchanged) |
| minSdk / targetSdk / Gradle / Kotlin / Flutter 3.27.4 | unchanged | — |

## Database upgrade path
- `schemaVersion` 19 → 20. `_upgradeDB` is cumulative, so devices on any version ≤19 (Build 63 is ≤18)
  run their pending steps then `_migrateToV20`.
- `_migrateToV20` is additive and guarded (`PRAGMA table_info` before each `ALTER TABLE`), inserts the
  three protected categories once, and repairs confirmed transfers. It runs inside sqflite's upgrade
  transaction — any failure rolls back and the app would fail to open rather than corrupt data
  (same contract as v13–v19).
- `onOpen` safety net is wrapped in try/catch and never prevents opening.
- No table is dropped, renamed or rebuilt; no row deleted; ids stable. Backups written by older
  builds restore into the v20 schema (restore inserts into existing tables, then re-ensures categories).
- Downgrade: a v20 ledger opened by an older build would still work (extra columns ignored); the
  `Transfer` category would appear as a normal category there. Not a supported path.

## Verification status
| Step | Status |
|---|---|
| Debug APK compiles | PASS (local) |
| Signed release APK, cert fingerprint, badging check | **BLOCKED** locally — requires CI `build_signed_apk` dispatch with `android-release` secrets |
| Install production baseline → create records → install candidate over it → verify | **BLOCKED** — no device/emulator on this machine; see ANDROID_MANUAL_UAT_CHECKLIST.md |
| Migration logic on representative v19 database | PASS in `transfer_category_repair_test` fixture (pending CI run) + pure-Dart/sqlite3 replay |
| Restart & re-verify | UAT step 17 |

REL-001 therefore remains **BLOCKED** pending the signed candidate and device UAT.
