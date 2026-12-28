import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:home_widget/home_widget.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../backup/backup_service.dart';
import '../database/database.dart';
import '../notifications/notification_service.dart';
import '../constants/app_constants.dart';
import '../utils/app_logger.dart';

/// The single routine that removes this app's data from the device.
/// Cloud backups in the user's own Drive are left alone.
class DataEraser {
  // An allow-list: on desktop the documents folder belongs to the user.
  static const _files = [
    'money_manager.db',
    'money_manager.db-wal',
    'money_manager.db-shm',
    'money_manager.db-journal',
    'pre_restore_backup.db',
    'pre_restore_backup.db.pending',
    'partner_sync_state.json',
    'partner_sync_state.json.tmp',
    'language.txt',
  ];

  static bool _isOurs(String name) =>
      _files.contains(name) ||
      name == 'reports' ||
      name.startsWith('restore_') ||
      name.startsWith('simulated_money_manager');

  /// Lets a test run the Android and iOS steps on the desktop test host.
  @visibleForTesting
  static bool? runMobileSteps;

  /// Attempts every step, then reports if any of them failed.
  static Future<void> eraseAll() async {
    final failed = <String>[];
    Future<void> step(String name, Future<void> Function() work) async {
      try {
        await work();
      } catch (e) {
        AppLogger.w('Erase step failed: $name', error: e, tag: 'DataEraser');
        failed.add(name);
      }
    }

    // Close the log first: warnings written while erasing would recreate the file afterwards.
    AppLogger.stopFileLogging();
    await step('database', AppDatabase.instance.close);
    await step('app files', () async {
      final documents = await getApplicationDocumentsDirectory();
      await for (final entry in documents.list()) {
        if (_isOurs(p.basename(entry.path))) await entry.delete(recursive: true);
      }
    });
    await step('credentials', () => const FlutterSecureStorage().deleteAll());

    // Cache and support folders are private to the app only on mobile.
    if (runMobileSteps ?? (Platform.isAndroid || Platform.isIOS)) {
      for (final folder in [getTemporaryDirectory, getApplicationSupportDirectory]) {
        await step('cached files', () async {
          await for (final entry in (await folder()).list()) {
            await entry.delete(recursive: true);
          }
        });
      }
      await step('reminders', NotificationService.instance.cancelAll);
      await step('home screen widget', () async {
        for (final key in ['net_worth', 'today_spend', 'today_income']) {
          await HomeWidget.saveWidgetData<String>(key, '••••••');
        }
        await HomeWidget.updateWidget(
            qualifiedAndroidName: AppConstants.widgetProviderClass);
      });
    }
    await step('Google Drive sign-out', BackupService.instance.signOut);

    if (failed.isNotEmpty) {
      throw StateError('Could not erase: ${failed.toSet().join(', ')}.');
    }
  }
}
