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
