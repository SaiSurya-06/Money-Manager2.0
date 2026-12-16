import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/core/database/database.dart';
import 'package:money_manager/core/services/monthly_pdf_report_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final database = AppDatabase.instance;
  final service = MonthlyPdfReportService.instance;
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const paths = MethodChannel('plugins.flutter.io/path_provider');

  late Directory directory;
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('monthly_catalog_');
    messenger.setMockMethodCallHandler(paths, (_) async => directory.path);
  });
  tearDown(() async {
    await database.close();
    messenger.setMockMethodCallHandler(paths, null);
    await directory.delete(recursive: true);
  });

  test('single-flight report pairs survive restart and failed regeneration',
      () async {
    final db = await database.database;
    final accountBefore = await db.query('account');
    final ledgerBefore = await db.query('transaction_log');
    final legacy = {
      'report_type': 'income_expense',
      'reporting_month': '2026-05',
      'generated_at': '2026-06-01',
      'file_path': '/legacy/unavailable.pdf',
      'file_size_bytes': 99,
      'checksum': 'legacy',
    };
    await db.insert('report_history', legacy);
    await db.insert('report_history', legacy);

    final generated = await Future.wait([
      service.generateReportsForMonth(1, '2026-05', currency: 'INR'),
      service.generateReportsForMonth(1, '2026-05', currency: 'INR'),
    ]);
    expect(generated.first, hasLength(2));
    final first = generated.first.first;
    expect(generated.last.first.filePath, first.filePath);
    expect(await db.query('monthly_report_catalog'), hasLength(1));
    expect(await service.getReportHistory(2), isEmpty);
    await expectLater(service.readReport(2, first), throwsFormatException);

    await db.execute('''
      CREATE TRIGGER reject_catalog_update BEFORE UPDATE ON monthly_report_catalog
      BEGIN SELECT RAISE(ABORT, 'simulated failure'); END
    ''');
    await expectLater(
      service.generateReportsForMonth(1, '2026-05', forceRegenerate: true, currency: 'INR'),
      throwsA(isA<DatabaseException>()),
    );

    await database.close();
    final restored = await service.getReportHistory(1);
    expect(restored, hasLength(2));
    expect(restored.first.filePath, first.filePath);
    expect(await service.readReport(1, restored.first), isNotEmpty);
    final reopened = await database.database;
    expect(await reopened.query('report_history'), hasLength(2));
    expect(await reopened.query('account'), accountBefore);
    expect(await reopened.query('transaction_log'), ledgerBefore);

    final file = File('${directory.path}/reports/monthly/${first.filePath}');
    await file.writeAsBytes([0, 1, 2]);
    expect(await service.getReportHistory(1), isEmpty);
  });

  test('regeneration removes the superseded report folder (#77)', () async {
    final first = (await service.generateReportsForMonth(1, '2026-05', currency: 'INR')).first;
    final second = (await service.generateReportsForMonth(1, '2026-05', forceRegenerate: true, currency: 'INR')).first;

    expect(second.filePath, isNot(first.filePath));
    expect(File('${directory.path}/reports/monthly/${first.filePath}').existsSync(), isFalse);
    expect(await service.readReport(1, second), isNotEmpty);
  });

  test('#31 reports are made in the chosen currency and a cached pair in another one is replaced', () async {
    final startup = await service.generateReportsForMonth(1, '2026-05', isAuto: true, currency: 'USD');
    expect(startup.map((r) => r.currency), ['USD', 'USD']);
    final same = await service.generateReportsForMonth(1, '2026-05', currency: 'USD');
    expect(same.first.filePath, startup.first.filePath);
    final changed = await service.generateReportsForMonth(1, '2026-05', currency: 'JPY');
    expect(changed.first.filePath, isNot(startup.first.filePath));
    expect(changed.map((r) => r.currency), ['JPY', 'JPY']);
  });

  test('v17 migration is additive and catalog key is unique', () async {
    final db = await databaseFactory.openDatabase(inMemoryDatabasePath);
    addTearDown(db.close);
    await db.execute(
        'CREATE TABLE account (id INTEGER PRIMARY KEY, balance_minor INTEGER)');
    await db.execute(
        'CREATE TABLE report_history (id INTEGER PRIMARY KEY, file_path TEXT)');
    await db.insert('account', {'id': 1, 'balance_minor': 12345});
    await db.insert('report_history', {'id': 1, 'file_path': '/untouched.pdf'});

    await database.upgradeDatabase(db, 17, AppDatabase.schemaVersion);
    expect((await db.query('account')).single['balance_minor'], 12345);
    expect((await db.query('report_history')).single['file_path'],
        '/untouched.pdf');
    final entry = {
      'profile_id': 1,
      'reporting_month': '2026-05',
      'assets_json': '[]'
    };
    await db.insert('monthly_report_catalog', entry);
    await expectLater(db.insert('monthly_report_catalog', entry),
        throwsA(isA<DatabaseException>()));
    await db.insert('monthly_report_catalog', {...entry, 'profile_id': 2});
  });
}
