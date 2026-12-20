// First open of a large Build 117 ledger (schema 19) on a real database file: the
// whole upgrade to the current schema plus the checks that run when it opens.
// Host SQLite on a CI runner, not a phone. Tagged `perf`: the CI `perf` job runs it.
@Tags(['perf'])
library;

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/core/database/database.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../fixtures/build117_schema19.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('upgrade_perf_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => dir.path,
    );
  });

  tearDown(() async {
    await AppDatabase.instance.close();
    await dir.delete(recursive: true);
  });

  test('first open of a Build 117 ledger of about 21,000 rows upgrades in a bounded time', () async {
    const rows = 20195;
    final seed = await databaseFactory.openDatabase('${dir.path}/money_manager.db');
    for (final sql in build117Schema19) {
      await seed.execute(sql);
    }
    await seed.execute('PRAGMA user_version = 19');
    const stamp = '2026-12-01T10:00:00.000';
    for (final c in [
      ['Food', 'expense'], ['Rent', 'expense'], ['Salary', 'income'], ['Transport', 'expense'],
      ['Entertainment', 'expense'], ['Health', 'expense'], ['Utilities', 'expense'],
      ['Credit Card Payment', 'expense'], ['Other', 'both'],
    ]) {
      await seed.insert('category', {'name': c[0], 'icon': 'x', 'color': '000000', 'is_default': 1, 'type': c[1]});
    }
    final accounts = <int>[];
    for (final a in [['UAT_Bank', 'Bank'], ['UAT_Card', 'Credit Card'], ['UAT_Cash', 'Cash']]) {
      accounts.add(await seed.insert('account', {
        'name': a[0], 'type': a[1], 'balance': 0.0, 'balance_minor': 0, 'initial_balance': 0.0,
        'initial_balance_minor': 0, 'icon': 'x', 'color': '000000', 'created_at': stamp}));
    }
    final batch = seed.batch();
    var spentMinor = 0;
    for (var i = 0; i < rows; i++) {
      final minor = 5000 + (i * 7919) % 250000;
      spentMinor += minor;
      batch.insert('transaction_log', {
        'account_id': accounts[i % 3], 'category_id': [1, 4, 5, 6, 7][i % 5], 'title': 'UAT Item $i',
        'amount': minor / 100, 'amount_minor': minor, 'type': 'expense',
        'date': '${2022 + i % 5}-${(i % 12 + 1).toString().padLeft(2, '0')}-${(i % 27 + 1).toString().padLeft(2, '0')}T12:00:00.000',
        'recurrence': 'none', 'is_private': 0, 'tags': '', 'created_at': stamp, 'is_budget_included': 1});
    }
    // The rows the upgrade steps look at one by one: goal entries Build 117 filed under
    // Credit Card Payment (category 8), split purchases and internal transfers.
    var extraRows = 0;
    var goalMinor = 0;
    for (var i = 0; i < 500; i++) {
      final minor = 1000 + i;
      goalMinor += minor;
      spentMinor += minor;
      extraRows++;
      batch.insert('transaction_log', {
        'account_id': accounts[0], 'category_id': 8, 'title': 'Savings: UAT_Goa',
        'amount': minor / 100, 'amount_minor': minor, 'type': 'expense', 'date': '2026-1${i % 3}-10T12:00:00.000',
        'note': 'Contribution to savings goal "UAT_Goa".', 'recurrence': 'none', 'is_private': 0, 'tags': '',
        'created_at': stamp, 'is_budget_included': 1});
    }
    for (var i = 0; i < 100; i++) {
      extraRows++;
      batch.insert('transaction_log', {
        'account_id': accounts[0], 'category_id': 9, 'title': 'UAT To cash', 'amount': 500.0, 'amount_minor': 50000,
        'type': 'transfer', 'date': '2026-11-11T12:00:00.000', 'recurrence': 'none', 'is_private': 0, 'tags': '',
        'transfer_to_account_id': accounts[2], 'created_at': stamp, 'is_budget_included': 0,
        'note': 'Transfer to target account ID: ${accounts[2]} (UAT_Cash).'});
      spentMinor += 50000;
    }
    await seed.insert('savings_goal', {
      'name': 'UAT_Goa', 'target_amount': 100000.0, 'target_amount_minor': 10000000,
      'current_amount': goalMinor / 100, 'current_amount_minor': goalMinor, 'color': '000000', 'icon': 'x',
      'created_at': stamp});
    await batch.commit(noResult: true);
    for (var i = 0; i < 200; i++) {
      final parent = await seed.insert('transaction_log', {
        'account_id': accounts[0], 'category_id': 1, 'title': 'UAT Shop $i', 'amount': 90.0, 'amount_minor': 9000,
        'type': 'expense', 'date': '2026-12-10T12:00:00.000', 'recurrence': 'none', 'is_private': 0, 'tags': '',
        'created_at': stamp, 'is_budget_included': 1});
      extraRows += 3;
      spentMinor += 9000 + 2 * 4500;
      for (var part = 0; part < 2; part++) {
        await seed.insert('transaction_log', {
          'account_id': accounts[0], 'category_id': 1, 'title': 'UAT Shop $i (Split)', 'amount': 45.0,
          'amount_minor': 4500, 'type': 'expense', 'date': '2026-12-10T12:00:00.000', 'recurrence': 'none',
          'is_private': 0, 'tags': '', 'parent_id': parent, 'created_at': stamp, 'is_budget_included': 1});
      }
    }

    // Each schema step on its own, in one transaction like the real upgrade, so a slow
    // step shows by name. Then the open itself, whose upgrade step has nothing left to do.
    final steps = <String>[];
    var stepsMs = 0;
    for (var version = 20; version <= AppDatabase.schemaVersion; version++) {
      final step = Stopwatch()..start();
      await seed.execute('BEGIN');
      await AppDatabase.instance.upgradeDatabase(seed, version - 1, version);
      await seed.execute('COMMIT');
      stepsMs += step.elapsedMilliseconds;
      steps.add('v$version=${step.elapsedMilliseconds}');
    }
    await seed.execute('PRAGMA user_version = ${AppDatabase.schemaVersion}');
    await seed.close();

    final watch = Stopwatch()..start();
    final db = await AppDatabase.instance.database;
    final openMs = stepsMs + watch.elapsedMilliseconds;
    // ignore: avoid_print
    print('PERF upgrade steps_ms ${steps.join(' ')} open_after_upgrade_ms=${watch.elapsedMilliseconds}');
    final left = (await db.rawQuery('SELECT COUNT(*) AS n, SUM(amount_minor) AS total FROM transaction_log')).single;
    // ignore: avoid_print
    print('PERF upgrade rows=${rows + extraRows} first_open_ms=$openMs');
    expect(left['n'], rows + extraRows);
    expect(left['total'], spentMinor);
    expect((await db.rawQuery('PRAGMA integrity_check')).single.values.single, 'ok');
    // The upgrade takes well under a second on a CI runner; before the v22 fix it took 27 s.
    // Only a per-row query or a quadratic step comes near this bound.
    expect(openMs, lessThan(10000), reason: 'first open of $rows rows');
  }, timeout: const Timeout(Duration(minutes: 5)));
}
