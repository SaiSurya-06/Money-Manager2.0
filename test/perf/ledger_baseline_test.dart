// Query timings on synthetic ledgers (host SQLite, not device numbers).
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/core/database/daos/transaction_dao.dart';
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
    dir = await Directory.systemTemp.createTemp('perf_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => dir.path,
    );
  });

  tearDown(() async {
    await AppDatabase.instance.close();
    await dir.delete(recursive: true);
  });

  for (final rows in [1000, 10000, 50000]) {
    test('ledger baseline $rows rows', () async {
      final db = await AppDatabase.instance.database;
      final category = (await db.query('category', limit: 1)).first['id'] as int;
      final account = await db.insert('account', {
        'name': 'Perf', 'type': 'Bank', 'balance': 0.0,
        'icon': 'account_balance', 'color': '#000000', 'created_at': '2026-01-01',
      });
      final batch = db.batch();
      for (var i = 0; i < rows; i++) {
        batch.insert('transaction_log', {
          'account_id': account,
          'category_id': category,
          'title': 'Item $i',
          'amount': 1.25,
          'amount_minor': 125,
          'type': i.isEven ? 'income' : 'expense',
          'date': '2026-${(i % 12 + 1).toString().padLeft(2, '0')}-15',
          'created_at': '2026-01-01',
        });
      }
      await batch.commit(noResult: true);

      Future<int> median(Future<void> Function() work) async {
        final times = <int>[];
        for (var i = 0; i < 5; i++) {
          final watch = Stopwatch()..start();
          await work();
          times.add(watch.elapsedMilliseconds);
        }
        return (times..sort())[2];
      }

      final dao = TransactionDao();
      final all = await median(() async => expect(await dao.getAllTransactions(), hasLength(rows)));
      final month = await median(() async => dao.getTransactionsForMonth('2026-03'));
      final byAccount = await median(() async => dao.getTransactionsForAccount(account));
      final search = await median(() async =>
          db.query('transaction_log', where: 'title LIKE ?', whereArgs: ['%99%']));
      final recalc = await median(() => db.transaction(AppDatabase.instance.recalculateAllBalances));
      // ignore: avoid_print
      print('PERF rows=$rows median_ms all=$all month=$month account=$byAccount search=$search recalc=$recalc');
    }, timeout: const Timeout(Duration(minutes: 5)));
  }
}
