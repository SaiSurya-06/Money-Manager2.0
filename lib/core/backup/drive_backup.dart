import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:googleapis/drive/v3.dart' as drive;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import '../database/database.dart';
import '../utils/app_logger.dart';
import 'backup_service.dart';

/// What the Settings tile shows. [failed]: the last try did not work. [signInNeeded]: Google
/// no longer accepts the saved sign-in, so nothing is backed up until the user connects again.
class DriveBackupStatus {
  final bool connected;

  /// The Google account: a new phone has to choose the same one.
  final String? email;
  final DateTime? lastBackup;
  final bool failed;
  final bool signInNeeded;
  const DriveBackupStatus(
      {this.connected = false, this.email, this.lastBackup, this.failed = false, this.signInNeeded = false});
}

enum DriveOutcome {
  /// Not connected, or nothing new to store.
  nothing,
  uploaded,

  /// This phone was empty, so the backup was loaded.
  restored,

  /// Drive holds data of another phone that this one has not loaded. Nothing was uploaded.
  newerOnDrive,
  cancelled,
  failed,
}

/// The automatic backup to the user's own Google Drive.
///
/// Connected once, the ledger is stored whenever it changed: when the app is unlocked and when
/// it is left. Each day has its own file and the last [keptFiles] are kept. A backup of another
/// phone is never replaced before the user has loaded it or chosen this phone's data, so an
/// empty or older phone cannot destroy it.
class DriveBackup {
  DriveBackup({Future<drive.DriveApi?> Function()? api, Future<bool> Function()? signIn, DateTime Function()? clock})
      : _api = api ?? BackupService.instance.driveApi,
        _signIn = signIn ?? BackupService.instance.signIn,
        _clock = clock ?? DateTime.now;

  static final DriveBackup instance = DriveBackup();

  static const keptFiles = 7;
  static const _prefix = 'money_manager_backup';
  static const _timeout = Duration(minutes: 2);

  // Secure storage: a restore must not carry it to another phone, and Erase All clears it.
  static const _key = 'drive_auto_backup';
  static const _storage = FlutterSecureStorage();

  final Future<drive.DriveApi?> Function() _api;
  final Future<bool> Function() _signIn;
  final DateTime Function() _clock;

  final status = ValueNotifier(const DriveBackupStatus());

  // One at a time: leaving and reopening the app can ask twice within a second.
  Future<void> _last = Future.value();
  Future<T> _queued<T>(Future<T> Function() work) {
    final result = _last.then((_) => work());
    _last = result.then((_) {}, onError: (_) {});
    return result;
  }

  Future<Map<String, dynamic>> _load() async {
    final text = await _storage.read(key: _key);
    return text == null ? {} : jsonDecode(text) as Map<String, dynamic>;
  }

  Future<void> _save(Map<String, dynamic> saved) async {
    await _storage.write(key: _key, value: jsonEncode(saved));
    _show(saved);
  }

  void _show(Map<String, dynamic> saved, {bool failed = false, bool signInNeeded = false}) =>
      status.value = DriveBackupStatus(
        connected: saved['connected'] == true,
        email: saved['email'] as String?,
        lastBackup: DateTime.tryParse(saved['at'] as String? ?? ''),
        failed: failed,
        signInNeeded: signInNeeded,
      );

  /// Reads whether this phone is connected, for the Settings tile.
  Future<void> refreshStatus() async {
    try {
      final saved = await _load();
      if (status.value.connected != (saved['connected'] == true) || status.value.lastBackup == null) _show(saved);
    } catch (e) {
      AppLogger.w('Drive connection not read (${e.runtimeType})', tag: 'DriveBackup');
    }
  }

  /// Signs in and turns the daily backup on. An empty phone loads the backup straight away.
  Future<DriveOutcome> connect() => _queued(() async {
        try {
          // The old sign-in was refused, so Google has to ask again.
          if (status.value.signInNeeded) await BackupService.instance.signOut();
          if (!await _signIn()) return DriveOutcome.cancelled;
          final device = (await _load())['device'] ?? _newDeviceId();
          // Without the older marks: this can be another Google account.
          final email = BackupService.instance.currentUser?.email;
          await _save({'connected': true, 'device': device, if (email != null) 'email': email});
        } catch (e) {
          AppLogger.w('Drive connection failed (${e.runtimeType})', tag: 'DriveBackup');
          return DriveOutcome.failed;
        }
        return _run(connecting: true);
      });

  Future<void> disconnect() => _queued(() async {
        final device = (await _load())['device'];
        await BackupService.instance.signOut();
        await _save({'device': device});
      });

  /// Stores the ledger if it changed. [leaving]: the app goes to the background, where a phone
  /// allows a few seconds only, so Drive is not asked for news when there is nothing to store.
  Future<DriveOutcome> run({bool leaving = false, bool force = false}) =>
      _queued(() => _run(leaving: leaving, force: force));

  Future<DriveOutcome> _run({bool leaving = false, bool force = false, bool connecting = false}) async {
    var saved = <String, dynamic>{};
    try {
      saved = await _load();
      if (saved['connected'] != true) return DriveOutcome.nothing;
      final last = DateTime.tryParse(saved['at'] as String? ?? '');
      final due = force ||
          last == null ||
          _clock().difference(last).abs() >= const Duration(days: 1) ||
          saved['ledger'] != await _ledgerMark();
      if (leaving && !due) return DriveOutcome.nothing;

      final api = await _api();
      if (api == null) {
        _show(saved, signInNeeded: true);
        return DriveOutcome.failed;
      }
      final files = await _files(api);
      final newest = files.firstOrNull;
      final empty = await _isEmpty();
      if (newest != null) {
        if (connecting && empty) {
          return (await _restore(api, newest, saved)).success ? DriveOutcome.restored : DriveOutcome.failed;
        }
        if (_deviceOf(newest) != saved['device'] && _markOf(newest) != saved['seen']) return DriveOutcome.newerOnDrive;
      }
      if (!due || empty) {
        _show(saved);
        return DriveOutcome.nothing;
      }
      await _upload(api, files, saved);
      return DriveOutcome.uploaded;
    } catch (e) {
      // Usually no internet. The next unlock tries again.
      AppLogger.w('Drive backup failed (${e.runtimeType})', tag: 'DriveBackup');
      // While leaving, another backup or the share sheet can be the reason: not worth a warning.
      if (!leaving || _refused(e)) _show(saved, failed: true, signInNeeded: _refused(e));
      return DriveOutcome.failed;
    }
  }

  /// Google no longer lets the app in, for example because the user removed its access.
  static bool _refused(Object e) => switch (e) {
        // 403 is also a full Drive, which signing in again would not help.
        drive.DetailedApiRequestError(:final status, :final errors) => status == 401 ||
            status == 403 && errors.any((error) => error.reason == 'insufficientPermissions'),
        PlatformException(:final code) =>
          const ['sign_in_required', 'user_recoverable_auth', 'failed_to_recover_auth'].contains(code),
        _ => false,
      };

  /// Replaces this phone's data with the newest backup on Drive, whichever phone made it.
  Future<RestoreResult> restoreNewest() => _queued(() async {
        try {
          final api = await _api();
          final newest = api == null ? null : (await _files(api)).firstOrNull;
          if (newest == null) {
            return RestoreResult(
              success: false,
              message: 'No backup',
              errorMessage: api == null
                  ? 'Connect to Google Drive first.'
                  : 'There is no backup on this Google Drive yet.',
            );
          }
          return await _restore(api!, newest, await _load());
        } catch (e) {
          AppLogger.w('Drive restore failed (${e.runtimeType})', tag: 'DriveBackup');
          return const RestoreResult(
            success: false,
            message: 'Restore failed',
            errorMessage: 'Could not load the backup from Google Drive. Your data is unchanged.',
          );
        }
      });

  /// The user prefers this phone's data over the newer backup of another phone, which stays on
  /// Drive as an older file.
  Future<DriveOutcome> keepThisPhone() => _queued(() async {
        try {
          final api = await _api();
          final newest = api == null ? null : (await _files(api)).firstOrNull;
          if (newest != null) await _save({...await _load(), 'seen': _markOf(newest)});
        } catch (e) {
          AppLogger.w('Drive backup failed (${e.runtimeType})', tag: 'DriveBackup');
          return DriveOutcome.failed;
        }
        return _run(force: true);
      });

  Future<void> _upload(drive.DriveApi api, List<drive.File> files, Map<String, dynamic> saved) async {
    final now = _clock();
    final day = now.toIso8601String().substring(0, 10);
    String? mark;
    await BackupService.instance.withSqliteSnapshot((snapshot) async {
      mark = await _ledgerMark(); // a change made during the upload is stored next time
      final media = drive.Media(snapshot.openRead(), await snapshot.length());
      final today = files.where((f) => _deviceOf(f) == saved['device'] && f.appProperties?['day'] == day).firstOrNull;
      if (today != null) {
        await api.files.update(drive.File(), today.id!, uploadMedia: media).timeout(_timeout);
      } else {
        await api.files
            .create(
              drive.File()
                ..name = '${_prefix}_$day.db'
                ..parents = ['appDataFolder']
                ..appProperties = {'device': saved['device'] as String, 'day': day},
              uploadMedia: media,
            )
            .timeout(_timeout);
      }
    });
    await _save({...saved, 'at': now.toIso8601String(), 'ledger': mark});
    // Only after a good upload. A file that cannot be removed now is removed next time.
    try {
      for (final old in (await _files(api)).skip(keptFiles)) {
        await api.files.delete(old.id!).timeout(_timeout);
      }
    } catch (e) {
      AppLogger.w('Old Drive backups not removed (${e.runtimeType})', tag: 'DriveBackup');
    }
  }

  Future<RestoreResult> _restore(drive.DriveApi api, drive.File file, Map<String, dynamic> saved) async {
    final download = File(p.join((await getTemporaryDirectory()).path, 'downloaded_drive_backup.db'));
    try {
      final media = await api.files
          .get(file.id!, downloadOptions: drive.DownloadOptions.fullMedia)
          .timeout(_timeout) as drive.Media;
      await media.stream.pipe(download.openWrite()).timeout(_timeout);
      final result = await BackupService.instance.restoreFromFile(download);
      if (result.success) {
        await _save({
          ...saved,
          'seen': _markOf(file),
          'at': (file.modifiedTime ?? _clock()).toLocal().toIso8601String(),
          'ledger': await _ledgerMark(),
        });
      }
      return result;
    } finally {
      if (await download.exists()) await download.delete();
    }
  }

  /// The database backups on Drive, newest first.
  Future<List<drive.File>> _files(drive.DriveApi api) async {
    final list = await api.files
        .list(
          spaces: 'appDataFolder',
          q: 'trashed = false',
          orderBy: 'modifiedTime desc',
          pageSize: 100,
          $fields: 'files(id,name,modifiedTime,appProperties)',
        )
        .timeout(_timeout);
    return [
      for (final f in list.files ?? const <drive.File>[])
        if (f.id != null && (f.name ?? '').startsWith(_prefix) && f.name!.endsWith('.db')) f,
    ];
  }

  static String? _deviceOf(drive.File file) => file.appProperties?['device'];
  static String _markOf(drive.File file) => '${file.id}@${file.modifiedTime?.toUtc().toIso8601String()}';

  static String _newDeviceId() {
    final random = Random.secure();
    return [for (var i = 0; i < 12; i++) random.nextInt(256).toRadixString(16).padLeft(2, '0')].join();
  }

  /// Changes with every write to the ledger. The start of the file holds SQLite's own change
  /// counter, as a file time alone can miss a write within the same second.
  static Future<String> _ledgerMark() async {
    final path = await AppDatabase.instance.existingDatabasePath();
    final marks = <String>[];
    for (final file in [File(path), File('$path-wal')]) {
      final stat = await file.stat();
      if (stat.size <= 0) continue;
      final start = await file.openRead(0, 32).expand((bytes) => bytes).toList();
      marks.add('${stat.modified.millisecondsSinceEpoch}/${stat.size}/${base64Encode(start.skip(16).toList())}');
    }
    return marks.join(' ');
  }

  static Future<bool> _isEmpty() async {
    final db = await AppDatabase.instance.database;
    for (final table in const ['transaction_log', 'account', 'budget', 'savings_goal', 'debt_loan']) {
      if ((Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM $table')) ?? 0) > 0) return false;
    }
    return true;
  }
}
