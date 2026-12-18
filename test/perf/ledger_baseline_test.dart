// Query timings on synthetic ledgers (host SQLite, not device numbers).
// Tagged `perf`: the main test step excludes it and the CI `perf` job runs it alone.
@Tags(['perf'])
library;

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/core/database/daos/transaction_dao.dart';
import 'package:money_manager/core/database/database.dart';
import 'package:money_manager/core/finance/ledger_rules.dart';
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
          // Seven years, so one month holds about 1% of the ledger (Day 5 comparison).
          'date': '${2020 + (i * 5) % 7}-${(i * 7 % 12 + 1).toString().padLeft(2, '0')}-${(i * 3 % 28 + 1).toString().padLeft(2, '0')}',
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
      final month = await median(() async => dao.getTransactionsForMonth('2023-06'));
      final byAccount = await median(() async => dao.getTransactionsForAccount(account));
      final search = await median(() async =>
          db.query('transaction_log', where: 'title LIKE ?', whereArgs: ['%99%']));
      final recalc = await median(() => db.transaction(AppDatabase.instance.recalculateAllBalances));
      // Day 5 (#83): the same data with the ledger indexes dropped and the old
      // strftime filters, on this runner, so the two are directly comparable.
      Future<int> budgetMonth(String where, List<Object?> args) => median(() async => db.rawQuery('''
          SELECT r.category_id, SUM(r.amount_minor) FROM ${LedgerRules.categoryRows} r
          WHERE ${LedgerRules.budgetSpending('r')} AND $where GROUP BY r.category_id''', args));
      final spendNew = await budgetMonth('r.date >= ? AND r.date < ?', ['2023-06-01', '2023-07-01']);
      for (final index in ['date', 'account', 'category', 'parent']) {
        await db.execute('DROP INDEX transaction_log_$index');
      }
      final monthOld = await median(() async => db.query('transaction_log',
          where: "strftime('%Y-%m', date) = ?", whereArgs: ['2023-06']));
      final accountOld = await median(() async => dao.getTransactionsForAccount(account));
      // Without the parent index this query is quadratic, so it is timed once and only on small ledgers.
      final spendOld = rows <= 10000
          ? await budgetMonth("strftime('%Y-%m', r.date) = ?", ['2023-06'])
          : -1;
      // ignore: avoid_print
      print('PERF rows=$rows median_ms all=$all month=$month account=$byAccount search=$search recalc=$recalc '
          'month_old=$monthOld account_old=$accountOld budget_new=$spendNew budget_old=$spendOld');
      // Thresholds are about ten times what a CI runner needs, so only a real regression
      // (a dropped index, a per-row query) trips them. Indexed queries must not scale with the ledger.
      expect(month, lessThan(1000), reason: 'month query with indexes, $rows rows');
      expect(spendNew, lessThan(3000), reason: 'budget spending query with indexes, $rows rows');
      expect(byAccount, lessThan(5000), reason: 'account query, $rows rows');
      expect(all, lessThan(10000), reason: 'full ledger read, $rows rows');
      expect(search, lessThan(3000), reason: 'title search, $rows rows');
      expect(recalc, lessThan(30000), reason: 'balance recalculation, $rows rows');
    }, timeout: const Timeout(Duration(minutes: 5)));
  }
}
