import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/core/backup/backup_service.dart';
import 'package:money_manager/core/database/database.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('restore_safety_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => dir.path,
    );
  });

  tearDown(() async {
    await AppDatabase.instance.close();
    await dir.delete(recursive: true);
  });

  Future<List<String>> accountNames() async => [
        for (final row in await (await AppDatabase.instance.database).query('account', orderBy: 'id'))
          row['name'] as String,
      ];

  Future<void> addAccount(String name) async =>
      (await AppDatabase.instance.database).insert('account', {
        'name': name, 'type': 'Bank', 'balance': 0.0,
        'icon': 'account_balance', 'color': '#000000', 'created_at': '2026-01-01',
      });

  test('the data replaced by a restore can be brought back (#12)', () async {
    final backup = File('${dir.path}/old.db');
    await addAccount('Old');
    await BackupService.instance.createSqliteSnapshot(backup);
    await addAccount('Current');
    final before = await accountNames();

    expect((await BackupService.instance.restoreFromFile(backup)).success, isTrue);
    expect(await accountNames(), isNot(contains('Current')));

    final previous = await BackupService.instance.preRestoreFile();
    expect((await BackupService.instance.restoreFromFile(previous)).success, isTrue);
    expect(await accountNames(), before);
    expect(dir.listSync().whereType<Directory>(), isEmpty, reason: 'no restore scratch left');
  });

  test('a failed import keeps the earlier recovery copy (#12)', () async {
    await addAccount('Current');
    final previous = await BackupService.instance.preRestoreFile();
    await previous.writeAsString('earlier copy');
    final bad = File('${dir.path}/bad.json');
    await bad.writeAsString('not json');

    final result = await BackupService.instance.restoreFromFile(bad, format: 'json');

    expect(result.success, isFalse);
    expect(await previous.readAsString(), 'earlier copy');
    expect(File('${previous.path}.pending').existsSync(), isFalse);
  });

  test('a JSON or CSV restore says how much it restored, not 0', () async {
    await addAccount('Bank');
    final db = await AppDatabase.instance.database;
    final accounts = await accountNames();
    await db.insert('transaction_log', {
      'account_id': (await db.query('account', where: "name = 'Bank'")).single['id'],
      'category_id': (await db.query('category', where: "type = 'expense'", limit: 1)).single['id'],
      'title': 'Tea', 'amount': 20.0, 'amount_minor': 2000, 'type': 'expense',
      'date': '2026-01-02', 'created_at': '2026-01-02',
    });
    final service = BackupService.instance;
    for (final (format, text) in [
      ('json', await service.exportDataToJson()),
      ('csv', await service.exportDataToCsv()),
    ]) {
      final backup = File('${dir.path}/backup.$format');
      await backup.writeAsString(text);
      final result = await service.restoreFromFile(backup, format: format);
      expect(result.success, isTrue, reason: '$format: ${result.errorMessage}');
      expect((result.restoredAccounts, result.restoredTransactions), (accounts.length, 1), reason: format);
    }
  });

  Future<RestoreResult> restoreText(String text, String format, {ConfirmNewAccounts? confirm}) async {
    final backup = File('${dir.path}/picked.$format');
    await backup.writeAsString(text);
    return BackupService.instance.restoreFromFile(backup, format: format, confirmNewAccounts: confirm);
  }

  Future<Map<String, Object?>> account(String name) async =>
      (await (await AppDatabase.instance.database).query('account', where: 'name = ?', whereArgs: [name])).single;

  test('a JSON backup from before paise were stored keeps its amounts and balances', () async {
    final db = await AppDatabase.instance.database;
    final food = (await db.query('category', where: "type = 'expense'", limit: 1)).single['id'];
    final result = await restoreText(
        jsonEncode({
          'account': [
            {'id': 1, 'name': 'Bank', 'type': 'Bank', 'balance': 900.5, 'icon': 'x', 'color': 'x', 'created_at': 'x'},
            {'id': 2, 'name': 'Cash', 'type': 'Cash', 'balance': 100.0, 'icon': 'x', 'color': 'x', 'created_at': 'x'},
          ],
          'transaction_log': [
            {'id': 1, 'account_id': 1, 'category_id': food, 'title': 'Tea', 'amount': 99.5, 'type': 'expense',
              'date': '2026-01-02', 'created_at': 'x'},
            {'id': 2, 'account_id': 1, 'category_id': food, 'title': 'Move', 'amount': 50, 'type': 'transfer',
              'transfer_to_account_id': 2, 'is_private': null, 'date': '2026-01-03', 'created_at': 'x'},
          ],
        }),
        'json');

    expect(result.success, isTrue, reason: result.errorMessage);
    expect((await db.query('transaction_log', orderBy: 'id')).map((r) => r['amount_minor']), [9950, 5000]);
    final bank = await account('Bank'), cash = await account('Cash');
    expect((bank['balance_minor'], bank['initial_balance_minor']), (90050, 105000));
    expect((cash['balance_minor'], cash['initial_balance_minor']), (10000, 5000));
  });

  test('a backup is read as what it is when the other full format was chosen', () async {
    await addAccount('Bank');
    final service = BackupService.instance;
    final json = await service.exportDataToJson();
    final sqlite = File('${dir.path}/picked.db');
    await service.createSqliteSnapshot(sqlite);
    await addAccount('Later');

    final fromSqlite = await service.restoreFromFile(sqlite, format: 'json');
    expect(fromSqlite.success, isTrue, reason: fromSqlite.errorMessage);
    expect(await accountNames(), allOf(contains('Bank'), isNot(contains('Later'))));

    await addAccount('Later');
    final fromJson = await restoreText(json, 'sqlite');
    expect(fromJson.success, isTrue, reason: fromJson.errorMessage);
    expect(await accountNames(), allOf(contains('Bank'), isNot(contains('Later'))));
  });

  test('a refused JSON backup says why, without its values, and changes nothing', () async {
    await addAccount('Current');
    final before = await accountNames();
    final full = {'id': 1, 'name': 'Secret', 'type': 'Bank', 'icon': 'x', 'color': 'x', 'created_at': 'x'};
    for (final (text, reason) in [
      ('{"account": [', 'not a complete JSON backup'),
      ('Date,Title', 'not a complete JSON backup'),
      (jsonEncode({'account': [{...full}..remove('icon')]}), 'has no "icon"'),
      (jsonEncode({'account': [full, full]}), 'repeats the "id"'),
    ]) {
      final result = await restoreText(text, 'json');
      expect(result.success, isFalse, reason: reason);
      expect(result.errorMessage, allOf(contains(reason), isNot(contains('Secret'))));
      expect(await accountNames(), before, reason: reason);
    }
    final binary = File('${dir.path}/photo.json');
    await binary.writeAsBytes([0xFF, 0xD8, 0xFF, 0xE0]);
    final result = await BackupService.instance.restoreFromFile(binary, format: 'json');
    expect(result.errorMessage, contains('not a JSON backup'));
  });

  test('a CSV with any line ending restores its transactions', () async {
    await addAccount('Bank');
    final db = await AppDatabase.instance.database;
    for (final eol in ['\r\n', '\n', '\r']) {
      final result = await restoreText(
          ['Date,Title,Amount,Type,Category,Account', '2026-01-02,Tea,20.50,expense,Food,Bank'].join(eol), 'csv');
      expect(result.success, isTrue, reason: result.errorMessage);
      expect((await db.query('transaction_log')).map((r) => r['amount_minor']), [2050]);
    }
  });

  test('a CSV creates missing accounts only when the user agrees', () async {
    await addAccount('Bank');
    final db = await AppDatabase.instance.database;
    final before = await accountNames();
    const csv = 'Date,Title,Amount,Type,Category,Account,Note,Recurrence,Recurrence End,Private,Destination\r\n'
        '2026-01-02,Pay,500,income,Salary,New Bank,,none,,no,\r\n'
        '2026-01-03,Bill,200,expense,Food,new bank,,none,,no,New Card';

    final asked = <List<String>>[];
    final refused = await restoreText(csv, 'csv', confirm: (names) async {
      asked.add(names);
      return false;
    });
    expect(refused.errorMessage, contains('not on this device'));
    expect(asked, [['New Bank', 'New Card']]);
    expect(await accountNames(), before);

    final result = await restoreText(csv, 'csv', confirm: (_) async => true);
    expect(result.success, isTrue, reason: result.errorMessage);
    expect(await accountNames(), [...before, 'New Bank', 'New Card']);
    final bank = await account('New Bank'), card = await account('New Card');
    expect((bank['type'], bank['initial_balance_minor'], bank['balance_minor']), ('Bank', 0, 30000));
    expect((card['type'], card['balance_minor']), ('Credit Card', 20000));
    expect(await db.query('transaction_log'), hasLength(2));
  });

  test('a Drive restore leaves no downloaded copy behind (#77)', () async {
    await addAccount('Current');
    final service = BackupService.instance..enableSimulatedMode();
    addTearDown(service.signOut);
    await service.createSqliteSnapshot(File('${dir.path}/simulated_money_manager_backup.db'));

    expect((await service.restoreFromGoogleDriveWithResult('sqlite')).success, isTrue);
    expect(dir.listSync().where((e) => e.path.contains('downloaded_')), isEmpty);
  });

  test('a file restore clears the picker cache (#77)', () async {
    await addAccount('Current');
    final backup = File('${dir.path}/picked.db');
    await BackupService.instance.createSqliteSnapshot(backup);
    final picker = _Picker(backup.path);
    FilePicker.platform = picker;

    expect((await BackupService.instance.restoreFromLocalWithResult('sqlite')).success, isTrue);
    expect(picker.cleared, isTrue);
  });

  test('Android backup and transfer exclude the app data folder (#78)', () {
    const exclude = '<exclude domain="root" path="app_flutter/" />';
    String read(String name) =>
        File('android/app/src/main/res/xml/$name.xml').readAsStringSync();

    expect(exclude.allMatches(read('backup_rules')), hasLength(1));
    expect(exclude.allMatches(read('data_extraction_rules')), hasLength(2));
  });
}

class _Picker extends FilePicker {
  _Picker(this.path);
  final String path;
  bool cleared = false;

  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    void Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = true,
    int compressionQuality = 30,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
  }) async =>
      FilePickerResult([PlatformFile(path: path, name: 'picked.db', size: 1)]);

  @override
  Future<bool?> clearTemporaryFiles() async => cleared = true;
}
