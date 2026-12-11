import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/core/backup/backup_service.dart';
import 'package:money_manager/core/database/daos/transaction_dao.dart';
import 'package:money_manager/core/database/database.dart';
import 'package:money_manager/models/transaction.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' hide Transaction;

class ExportPicker extends FilePicker {
  Future<String?> Function(Uint8List) save = (_) async => null;

  @override
  Future<String?> saveFile({
    String? dialogTitle,
    String? fileName,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Uint8List? bytes,
    bool lockParentWindow = false,
  }) =>
      save(bytes!);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const paths = MethodChannel('plugins.flutter.io/path_provider');
  const sharing = MethodChannel('dev.fluttercommunity.plus/share');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final database = AppDatabase.instance;
  final service = BackupService.instance;
  late Directory work;
  late ExportPicker picker;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });
  setUp(() async {
    work = await Directory.systemTemp.createTemp('readonly_export_');
    messenger.setMockMethodCallHandler(paths, (_) async => work.path);
    picker = ExportPicker();
    FilePicker.platform = picker;
  });
  tearDown(() async {
    await database.close();
    service.isSimulatedMode = false;
    messenger.setMockMethodCallHandler(sharing, null);
    messenger.setMockMethodCallHandler(paths, null);
    await work.delete(recursive: true);
  });

  Future<Map<String, String>> fingerprints(Database db) async {
    final tables = await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%' ORDER BY name",
    );
    return {
      for (final row in tables)
        row['name'] as String: sha256
            .convert(utf8.encode(jsonEncode(
              await db.query(row['name'] as String, orderBy: 'rowid'),
            )))
            .toString(),
    };
  }

  test(
      'Every Settings format and handoff preserves the full ledger at zero paise',
      () async {
    final db = await database.database;
    await db.rawQuery('PRAGMA journal_mode = WAL');
    final dao = TransactionDao();
    final date = DateTime(2026, 11, 30);
    Future<int> account(String name, String type, int opening) =>
        db.insert('account', {
          'name': name,
          'type': type,
          'icon': 'wallet',
          'color': '757575',
          'created_at': date.toIso8601String(),
          'initial_balance': opening / 100,
          'balance': opening / 100,
          'initial_balance_minor': opening,
          'balance_minor': opening,
        });
    final bank = await account('Bank', 'Bank', 2000000);
    final cash = await account('Cash', 'Cash', 500000);
    final savings = await account('Savings', 'Bank', 1000000);
    final card = await account('Card', 'Credit Card', 0);
    final clearing = await account('Clearing', 'Bank', 300000);
    final category = (await db.query('category')).first['id'] as int;
    Future<void> post(int from, double amount, String type,
        {int? to, String recurrence = 'none'}) async {
      await dao.insertTransaction(Transaction(
        accountId: from,
        categoryId: category,
        title: 'Synthetic fixture',
        amount: amount,
        type: type,
        date: date,
        createdAt: date,
        isPrivate: true,
        transferToAccountId: to,
        recurrence: recurrence,
      ));
    }

    await post(bank, 5000, 'income');
    await post(bank, 3000, 'expense', recurrence: 'monthly');
    await post(cash, 1000, 'expense');
    await post(clearing, 2000, 'transfer', to: savings);
    await post(card, 3000, 'expense');
    await post(clearing, 1000, 'transfer', to: card);
    await db.update('account', {'is_archived': 1},
        where: 'id = ?', whereArgs: [clearing]);

    final before = await fingerprints(db);
    final balances = {
      bank: 2200000,
      cash: 400000,
      savings: 1200000,
      card: -200000,
      clearing: 0
    };
    Future<void> verify(Database connection) async {
      expect(await fingerprints(connection), before);
      expect({
        for (final row in await connection.query('account'))
          row['id'] as int: row['balance_minor'],
      }, balances);
      expect(await connection.query('transaction_log'), hasLength(6));
    }

    service.isSimulatedMode = true;
    for (final format in ['sqlite', 'json', 'csv']) {
      expect(await service.backupToGoogleDrive(format), isTrue);
      await verify(db);
    }
    final jsonBackup = jsonDecode(
        await File('${work.path}/simulated_money_manager_backup.json')
            .readAsString()) as Map;
    expect({
      for (final row in jsonBackup['account'] as List)
        row['id']: row['balance_minor'],
    }, balances);
    expect(jsonBackup['transaction_log'], hasLength(6));
    final csv = await File('${work.path}/simulated_money_manager_backup.csv')
        .readAsString();
    expect(const LineSplitter().convert(csv), hasLength(7));

    final output = File('${work.path}/selected.db');
    picker.save = (bytes) async {
      await output.writeAsBytes(bytes);
      return output.path;
    };
    expect(await service.saveSqliteBackup(), isTrue);
    expect((await service.validateBackupFile(output)).transactionCount, 6);
    final copy = await databaseFactory.openDatabase(output.path);
    try {
      final copied = await fingerprints(copy);
      expect(Map.of(copied)..remove('backup_metadata'),
          Map.of(before)..remove('backup_metadata'));
    } finally {
      await copy.close();
    }
    await verify(db);

    picker.save = (_) async => null;
    expect(await service.saveSqliteBackup(), isFalse);
    await verify(db);
    messenger.setMockMethodCallHandler(sharing, (_) async => '');
    expect(await service.backupToLocal('sqlite'), isFalse);
    await verify(db);

    picker.save = (_) async => throw const FileSystemException(
        'Synthetic out of space', '', OSError('disk full', 28));
    await expectLater(
        service.saveSqliteBackup(), throwsA(isA<BackupExportException>()));
    await verify(db);

    final entered = Completer<void>();
    final complete = Completer<String?>();
    picker.save = (_) {
      entered.complete();
      return complete.future;
    };
    final pending = service.saveSqliteBackup();
    await entered.future;
    await expectLater(service.backupToGoogleDrive('json'),
        throwsA(isA<BackupExportException>()));
    complete.complete(null);
    expect(await pending, isFalse);
    await verify(db);
    await database.close();
    final reopened = await database.database;
    await verify(reopened);

    final captured = Completer<Uint8List>();
    final saveResult = Completer<String?>();
    picker.save = (bytes) {
      captured.complete(bytes);
      return saveResult.future;
    };
    final save = service.saveSqliteBackup();
    final beforeWrite = await captured.future;
    await post(bank, 0.01, 'income');
    saveResult.complete(output.path);
    expect(await save, isTrue);
    expect(
        (await reopened.query('account', where: 'id = ?', whereArgs: [bank]))
            .single['balance_minor'],
        2200001);
    await output.writeAsBytes(beforeWrite);
    expect((await service.validateBackupFile(output)).transactionCount, 6);
  });

  test('A cold export reads a version 15 source without running migrations',
      () async {
    final db = await database.database;
    await db.execute('ALTER TABLE account DROP COLUMN display_order');
    await db.execute('PRAGMA user_version = 15');
    await database.close();
    service.isSimulatedMode = true;
    expect(await service.backupToGoogleDrive('json'), isTrue);

    final reader = await databaseFactory.openDatabase(
        '${work.path}/money_manager.db',
        options: OpenDatabaseOptions(readOnly: true, singleInstance: false));
    try {
      expect(await reader.getVersion(), 15);
      expect(
          (await reader.rawQuery('PRAGMA table_info(account)'))
              .any((row) => row['name'] == 'display_order'),
          isFalse);
    } finally {
      await reader.close();
    }
  });
}
