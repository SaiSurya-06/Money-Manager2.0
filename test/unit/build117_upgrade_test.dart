import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/core/database/database.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../fixtures/build117_schema19.dart';

/// Upgrade of a published Build 117 database (schema 19, the exact CREATE TABLE
/// statements of that release) to the current schema, with disposable INR data.
/// This runs the production upgrade code on a copy; it does not replace an
/// install-over test on a device, which also needs the original signing key.
void main() {
  late Database db;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    db = await databaseFactory.openDatabase(inMemoryDatabasePath);
    AppDatabase.setMockDatabase(db);
  });

  tearDown(() => db.close());

  const stamp = '2026-12-01T10:00:00.000';
  final expected = <int, int>{}; // account id -> balance in paise, computed independently

  Future<int> account(String name, String type, int initialMinor, {int? limitMinor}) async {
    final id = await db.insert('account', {
      'name': name, 'type': type, 'balance': initialMinor / 100, 'balance_minor': initialMinor,
      'initial_balance': initialMinor / 100, 'initial_balance_minor': initialMinor,
      'icon': 'x', 'color': '000000', 'created_at': stamp,
      'limit_amount': limitMinor == null ? null : limitMinor / 100, 'limit_amount_minor': limitMinor,
    });
    expected[id] = initialMinor;
    return id;
  }

  /// Writes a row as Build 117 did and moves the stored balance by [effect] paise per account.
  Future<int> row(int acc, int cat, String title, int minor, String type, String date,
      {int? to, int? parent, String? note, String recurrence = 'none'}) async {
    final id = await db.insert('transaction_log', {
      'account_id': acc, 'category_id': cat, 'title': title, 'amount': minor / 100,
      'amount_minor': minor, 'type': type, 'date': date, 'note': note, 'recurrence': recurrence,
      'is_private': 0, 'tags': '', 'parent_id': parent, 'transfer_to_account_id': to,
      'created_at': stamp, 'is_budget_included': 1,
    });
    if (parent == null) { // a recurring rule is also a real entry that moved its balance
      final sign = type == 'income' ? 1 : -1;
      expected[acc] = expected[acc]! + sign * minor;
      if (to != null) expected[to] = expected[to]! + minor;
    }
    return id;
  }

  Future<void> storeBalances() async {
    for (final e in expected.entries) {
      await db.update('account', {'balance_minor': e.value, 'balance': e.value / 100},
          where: 'id = ?', whereArgs: [e.key]);
    }
  }

  Future<Map<String, int>> counts() async => {
        for (final t in ['account', 'category', 'transaction_log', 'budget', 'savings_goal',
            'debt_loan', 'transaction_template', 'planning_meta', 'user_profile'])
          t: (await db.rawQuery('SELECT COUNT(*) FROM $t')).single.values.first as int,
      };

  Future<List<Map<String, Object?>>> ledger() => db.rawQuery(
      'SELECT id, account_id, category_id, title, amount_minor, type, date, parent_id, '
      'transfer_to_account_id FROM transaction_log ORDER BY id');

  test('Build 117 database (schema 19, INR) upgrades to the current schema with every row and paise intact', () async {
    for (final sql in build117Schema19) {
      await db.execute(sql);
    }
    await db.execute('PRAGMA user_version = 19');
    await db.insert('user_profile', {
      'name': 'UAT Build117', 'preferred_currency': 'INR', 'pin_hash': 'test-placeholder'});
    // The categories Build 117 seeds on a new install, in its order (ids 1 to 9).
    var seeded = 0;
    for (final c in [
      ['Food', 'expense'], ['Rent', 'expense'], ['Salary', 'income'], ['Transport', 'expense'],
      ['Entertainment', 'expense'], ['Health', 'expense'], ['Utilities', 'expense'],
      ['Credit Card Payment', 'expense'], ['Other', 'both'],
    ]) {
      seeded++;
      await db.insert('category', {
        'name': c[0], 'icon': 'x', 'color': '000000', 'is_default': 1, 'type': c[1]});
    }
    expect(seeded, 9);

    final bank = await account('UAT_Bank', 'Bank', 15000000);
    final card = await account('UAT_Card', 'Credit Card', 0, limitMinor: 10000000);
    final cash = await account('UAT_Cash', 'Cash', 500000);

    // 6 salaries, 180 spends across accounts and months, with awkward paise.
    for (var m = 0; m < 6; m++) {
      await row(bank, 3, 'UAT Salary', 8500000 + m * 137, 'income', '2026-0${m + 7}-01T09:00:00.000');
    }
    for (var i = 0; i < 180; i++) {
      final minor = 5000 + (i * 7919) % 250000;
      final acc = [bank, cash, card][i % 3];
      final cat = [1, 4, 5, 6, 7][i % 5];
      final day = 1 + i % 27;
      final month = 7 + i % 6;
      await row(acc, cat, 'UAT Item $i', minor, 'expense',
          '2026-${month.toString().padLeft(2, '0')}-${day.toString().padLeft(2, '0')}T12:00:00.000');
    }
    // A split: parent carries the total, parts carry categories.
    final parent = await row(bank, 1, 'UAT Weekly shop', 90010, 'expense', '2026-12-10T12:00:00.000');
    await row(bank, 1, 'UAT Weekly shop (Split)', 50005, 'expense', '2026-12-10T12:00:00.000', parent: parent);
    await row(bank, 2, 'UAT Weekly shop (Split)', 30000, 'expense', '2026-12-10T12:00:00.000', parent: parent);
    await row(bank, 9, 'UAT Weekly shop (Split)', 10005, 'expense', '2026-12-10T12:00:00.000', parent: parent);
    // A transfer and a credit card payment, both with a destination account.
    await row(bank, 9, 'UAT To cash', 250000, 'transfer', '2026-12-11T12:00:00.000', to: cash,
        note: 'Transfer to target account ID: $cash (UAT_Cash).');
    await row(bank, 8, 'UAT Card bill', 700050, 'expense', '2026-12-12T12:00:00.000', to: card,
        note: 'Credit Card Payment to target account ID: $card (UAT_Card).');
    // A recurring rule (template only; Build 117 posts due instances when the app opens).
    await row(bank, 2, 'UAT Rent', 2500000, 'expense', '2026-10-03T08:00:00.000', recurrence: 'monthly');
    // Build 117 saved a contribution as an expense in Other, tied to its goal only by name.
    await row(bank, 9, 'Savings: UAT_Goa', 3000025, 'expense', '2026-12-13T12:00:00.000',
        note: 'Contribution to savings goal "UAT_Goa".');
    await storeBalances();

    await db.insert('budget', {
      'category_id': 1, 'month': '2026-12', 'limit_amount': 8000.0, 'limit_amount_minor': 800000});
    // Build 117 had no rule against a second budget for the same month.
    await db.insert('budget', {
      'category_id': 1, 'month': '2026-12', 'limit_amount': 9000.0, 'limit_amount_minor': 900000});
    await db.insert('savings_goal', {
      'name': 'UAT_Goa', 'target_amount': 100000.0, 'target_amount_minor': 10000000,
      'current_amount': 30000.25, 'current_amount_minor': 3000025,
      'color': '000000', 'icon': 'x', 'created_at': stamp});
    await db.insert('debt_loan', {
      'name': 'UAT_Loan', 'type': 'loan', 'balance': 45000.1, 'balance_minor': 4500010,
      'original_amount': 90000.0, 'original_amount_minor': 9000000, 'interest_rate': 10.0,
      'monthly_payment': 5000.0, 'monthly_payment_minor': 500000, 'start_date': stamp, 'created_at': stamp});
    await db.insert('transaction_template', {
      'title': 'UAT Tea', 'amount': 20.5, 'amount_minor': 2050, 'type': 'expense',
      'category_id': 1, 'account_id': cash});

    final beforeCounts = await counts();
    final beforeLedger = await ledger();
    final beforeBalances = {
      for (final r in await db.query('account')) r['id'] as int: r['balance_minor'] as int};
    expect(beforeBalances, expected, reason: 'the fixture itself must be consistent');
    expect(beforeLedger.length, greaterThan(190));

    await AppDatabase.instance.upgradeDatabase(db, 19, AppDatabase.schemaVersion);

    // Integrity and relations.
    expect((await db.rawQuery('PRAGMA integrity_check')).single.values.single, 'ok');
    expect(await db.rawQuery('PRAGMA foreign_key_check'), isEmpty);

    // Counts: nothing lost. Categories may gain the protected system rows.
    final afterCounts = await counts();
    for (final t in beforeCounts.keys.where((t) => t != 'category' && t != 'budget')) {
      expect(afterCounts[t], beforeCounts[t], reason: '$t row count');
    }
    expect(afterCounts['budget'], beforeCounts['budget']! - 1, reason: 'the duplicate budget went');
    expect((await db.query('budget')).single['limit_amount_minor'], 800000,
        reason: 'the first budget of the pair is the one kept');
    expect(afterCounts['category'], greaterThanOrEqualTo(beforeCounts['category']!));
    final names = (await db.query('category')).map((c) => c['name']).toSet();
    expect(names, containsAll(['Credit Card Payment', 'Transfer']));

    // Ledger: every row keeps its amount, account, date and relations to the paise.
    final afterLedger = await ledger();
    expect(afterLedger.length, beforeLedger.length);
    for (var i = 0; i < beforeLedger.length; i++) {
      for (final k in ['id', 'account_id', 'title', 'amount_minor', 'type', 'date', 'parent_id', 'transfer_to_account_id']) {
        expect(afterLedger[i][k], beforeLedger[i][k], reason: 'ledger row ${beforeLedger[i]['id']} $k');
      }
    }

    // Balances, to the paise: stored, and independently recomputed from the ledger.
    final afterBalances = {
      for (final r in await db.query('account')) r['id'] as int: r['balance_minor'] as int};
    expect(afterBalances, beforeBalances, reason: 'account and card balances before vs after');
    expect(afterBalances[card], expected[card]);
    await AppDatabase.instance.recalculateAllBalances(db);
    expect({for (final r in await db.query('account')) r['id'] as int: r['balance_minor'] as int},
        beforeBalances, reason: 'a full recalculation agrees with the stored balances');

    // New in schema 24: indexes, system flags, empty sync queue.
    final indexes = (await db.rawQuery("SELECT name FROM sqlite_master WHERE type = 'index'"))
        .map((r) => r['name']).toSet();
    expect(indexes, containsAll(['transaction_log_date', 'transaction_log_account', 'transaction_log_category']));
    final cardCategory = (await db.query('category', where: "name = 'Credit Card Payment'")).single;
    expect(cardCategory['is_system'], 1);
    expect(await db.query('sync_queue'), isEmpty);

    // New in schema 25: the goal entry is tied to its goal by id and is an internal move.
    final goalId = (await db.query('savings_goal')).single['id'];
    final entry = (await db.query('transaction_log', where: "title = 'Savings: UAT_Goa'")).single;
    expect(entry['entry_kind'], 'goal_contribution');
    expect(entry['entry_owner_id'], goalId);
    expect(await AppDatabase.instance.untaggedLegacyEntryCount(db), 0);
    final audit = (await db.query('migration_audit', where: 'version = 25')).single;
    expect(audit['record_counts'], contains('tagged: 1'));
    expect(audit['record_counts'], contains('duplicate_budgets_removed: 1'));
    final template = (await db.rawQuery('PRAGMA table_info(transaction_template)'));
    expect(template.firstWhere((c) => c['name'] == 'category_id')['notnull'], 0);
    expect(template.map((c) => c['name']), contains('destination_account_id'));
    await expectLater(
        db.insert('budget', {'category_id': 1, 'month': '2026-12', 'limit_amount': 1.0}),
        throwsA(isA<DatabaseException>()));
  });
}
