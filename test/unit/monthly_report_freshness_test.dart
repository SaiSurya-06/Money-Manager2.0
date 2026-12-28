import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/core/database/daos/transaction_dao.dart';
import 'package:money_manager/core/database/database.dart';
import 'package:money_manager/core/services/monthly_pdf_report_service.dart';
import 'package:money_manager/models/transaction.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' hide Transaction;

/// A stored monthly PDF pair is only reused while it still matches its month (MR-05, MR-V1).
/// Disposable INR data.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final database = AppDatabase.instance;
  final service = MonthlyPdfReportService.instance;
  final dao = TransactionDao();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const paths = MethodChannel('plugins.flutter.io/path_provider');

  late Directory directory;
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('monthly_freshness_');
    messenger.setMockMethodCallHandler(paths, (_) async => directory.path);
  });
  tearDown(() async {
    await database.close();
    messenger.setMockMethodCallHandler(paths, null);
    await directory.delete(recursive: true);
  });

  Future<Transaction> rent(DateTime date, {DateTime? createdAt}) async {
    final db = await database.database;
    final account = await db.insert('account', {
      'name': 'UAT_Bank', 'type': 'Bank', 'icon': 'x', 'color': '000000',
      'created_at': '2026-01-01',
    });
    final category = (await db.query('category', where: "name = 'Rent'", limit: 1)).first['id'] as int;
    final tx = Transaction(accountId: account, categoryId: category, title: 'UAT_Rent',
        amount: 20000, type: 'expense', date: date, isPrivate: false,
        createdAt: createdAt ?? DateTime.now());
    return tx.copyWith(id: await dao.insertTransaction(tx));
  }

  Future<Set<String>> listedMonths() async =>
      (await service.getReportHistory(1)).map((r) => r.reportingMonth).toSet();

  test('an entry added to a reported month makes its pair stale until it is rebuilt', () async {
    final first = await service.generateReportsForMonth(1, '2026-05', currency: 'INR');
    await rent(DateTime(2026, 5, 28));
    expect(await listedMonths(), isEmpty, reason: 'the stored pair was made before the new entry');

    final rebuilt = await service.generateReportsForMonth(1, '2026-05', currency: 'INR');
    expect(rebuilt.first.filePath, isNot(first.first.filePath));
    expect(await listedMonths(), {'2026-05'});

    // A wrong clock: an entry stamped after now does not rebuild the pair on every launch.
    await rent(DateTime(2026, 5, 29), createdAt: DateTime(2099, 1, 1));
    expect(await listedMonths(), {'2026-05'});
    final kept = await service.generateReportsForMonth(1, '2026-05', currency: 'INR');
    expect(kept.first.filePath, rebuilt.first.filePath);
  });

  test('editing or deleting an entry removes the stored pairs of the months it touched', () async {
    final entry = await rent(DateTime(2026, 4, 30));
    for (final month in ['2026-04', '2026-05', '2026-06']) {
      await service.generateReportsForMonth(1, month, currency: 'INR');
    }
    final moved = entry.copyWith(date: DateTime(2026, 5, 1));
    await dao.updateTransaction(moved, entry);
    expect(await listedMonths(), {'2026-06'});

    await service.generateReportsForMonth(1, '2026-05', currency: 'INR');
    expect(await listedMonths(), {'2026-05', '2026-06'});
    await dao.deleteTransaction(moved);
    expect(await listedMonths(), {'2026-06'});
  });

  test('a bulk category change removes the stored pair of its month', () async {
    final entry = await rent(DateTime(2026, 7, 10));
    await service.generateReportsForMonth(1, '2026-07', currency: 'INR');
    expect(await listedMonths(), {'2026-07'});

    final db = await database.database;
    final food = (await db.query('category', where: "name = 'Food'", limit: 1)).first['id'] as int;
    await dao.bulkChangeCategory([entry], food);
    expect(await listedMonths(), isEmpty, reason: 'its expense categories changed');
  });

  test('the automatic report for last month skips a month with nothing recorded (MR-09)', () async {
    final db = await database.database;
    await service.checkAndGeneratePreviousMonthReports(1, 'INR');
    expect(await db.query('monthly_report_catalog'), isEmpty);

    final now = DateTime.now();
    await rent(DateTime(now.year, now.month - 1, 15));
    await service.checkAndGeneratePreviousMonthReports(1, 'INR');
    expect(await db.query('monthly_report_catalog'), hasLength(1));
  });

  test('a pair made before its month ended stays listed but the next generation rebuilds it', () async {
    final now = DateTime.now();
    final month = '${now.year}-${now.month.toString().padLeft(2, '0')}';
    final partial = await service.generateReportsForMonth(1, month, currency: 'INR');
    expect(await listedMonths(), {month}, reason: 'a report the user made stays available');

    final again = await service.generateReportsForMonth(1, month, currency: 'INR');
    expect(again.first.filePath, isNot(partial.first.filePath),
        reason: 'the month-end catch-up must not keep a partial month');
  });
}
