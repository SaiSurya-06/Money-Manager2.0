import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/core/database/database.dart';
import 'package:money_manager/core/services/data_eraser.dart';
import 'package:money_manager/core/utils/app_logger.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Audit v2 No. 18, 19, 118 (log content, erase, Android backup rules).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late File log;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('error_log_');
    log = File('${dir.path}/error_log.txt');
    AppLogger.useFile(log);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => dir.path,
    );
    FlutterSecureStorage.setMockInitialValues({});
  });

  tearDown(() async {
    AppLogger.useFile(null);
    await AppDatabase.instance.close();
    await dir.delete(recursive: true);
  });

  test('a failed database write logs its type, not the SQL or the amounts (#18)', () async {
    final db = await databaseFactory.openDatabase(inMemoryDatabasePath);
    addTearDown(db.close);
    await db.execute('CREATE TABLE t (id INTEGER PRIMARY KEY, title TEXT NOT NULL, amount INTEGER)');

    Object? failure;
    try {
      await db.insert('t', {'title': null, 'amount': 7654321});
    } catch (e) {
      failure = e;
    }
    expect(failure, isA<DatabaseException>());

    AppLogger.e('Could not save', error: failure, tag: 'Test');

    final written = log.readAsStringSync();
    expect(written, contains('Could not save'));
    expect(written, contains('Database error'));
    expect(written, isNot(contains('7654321')));
    expect(written, isNot(contains('INSERT')));
  });

  test('Erase All removes the log and later warnings do not bring it back (#118)', () async {
    AppLogger.w('before the erase', tag: 'Test');
    File('${log.path}.1').writeAsStringSync('older log');
    expect(log.existsSync(), isTrue);

    await DataEraser.eraseAll();
    AppLogger.w('after the erase', tag: 'Test');

    expect(log.existsSync(), isFalse);
    expect(File('${log.path}.1').existsSync(), isFalse);
  });

  group('Android backup and transfer rules (#18, #19)', () {
    /// The rules inside one element of the Android resource file, as (domain, path) pairs.
    Set<(String, String)> excludes(String file, {String? section}) {
      var text = File('android/app/src/main/res/xml/$file.xml').readAsStringSync();
      if (section != null) {
        text = RegExp('<$section>(.*?)</$section>', dotAll: true).firstMatch(text)!.group(1)!;
      }
      return {
        for (final m in RegExp(r'<exclude\s+domain="([^"]+)"\s+path="([^"]+)"\s*/>').allMatches(text))
          (m.group(1)!, m.group(2)!)
      };
    }

    bool leavesOut(Set<(String, String)> rules, String domain, String path) => rules.contains((domain, path));

    test('the error log and the credential store stay on the device', () {
      final scopes = {
        'full backup': excludes('backup_rules'),
        'cloud backup': excludes('data_extraction_rules', section: 'cloud-backup'),
        'device transfer': excludes('data_extraction_rules', section: 'device-transfer'),
      };
      for (final entry in scopes.entries) {
        for (final log in ['error_log.txt', 'error_log.txt.1']) {
          expect(leavesOut(entry.value, 'file', log), isTrue, reason: '${entry.key}: $log');
        }
        for (final prefs in ['FlutterSecureStorage.xml', 'FlutterSecureKeyStorage.xml']) {
          expect(leavesOut(entry.value, 'sharedpref', prefs), isTrue, reason: '${entry.key}: $prefs');
        }
      }
    });
  });
}
