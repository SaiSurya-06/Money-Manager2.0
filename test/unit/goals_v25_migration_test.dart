import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/core/database/database.dart';
import 'package:money_manager/core/finance/ledger_rules.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../fixtures/schema24.dart';

/// The schema 24 -> 25 upgrade on a database with the exact CREATE statements of
/// the previous release, opened the way the app opens it (onUpgrade runs inside
/// one transaction). Disposable INR data; every figure is paise.
void main() {
  late Directory dir;
  late String path;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('goals_v25_');
    path = '${dir.path}/money_manager.db';
  });

  tearDown(() => dir.delete(recursive: true));

  Future<Database> open({int? version, bool upgrade = false}) => databaseFactory.openDatabase(path,
      options: OpenDatabaseOptions(
        version: version,
        singleInstance: false,
        onUpgrade: upgrade ? AppDatabase.instance.upgradeDatabase : null,
      ));

  const stamp = '2026-12-01T10:00:00.000';

  /// A schema 24 ledger with goals, debts, their legacy entries, a duplicate budget and a template.
  Future<void> buildV24() async {
    final db = await open();
    for (final sql in schema24) {
      await db.execute(sql);
    }
    Future<int> category(String name, String type) => db.insert('category', {
          'name': name, 'icon': 'x', 'color': '000000', 'is_default': 1, 'type': type});
    final food = await category('Food', 'expense');
    final other = await category('Other', 'both');
    final salary = await category('Salary', 'income');

    Future<int> account(String name, int minor) => db.insert('account', {
          'name': name, 'type': 'Bank', 'balance': minor / 100, 'balance_minor': minor,
          'initial_balance': minor / 100, 'initial_balance_minor': minor,
          'icon': 'x', 'color': '000000', 'created_at': stamp});
    final bank = await account('UAT_Bank', 10000000);

    Future<void> entry(String title, int minor, String type, int cat, {String? note}) =>
        db.insert('transaction_log', {
          'account_id': bank, 'category_id': cat, 'title': title, 'amount': minor / 100,
          'amount_minor': minor, 'type': type, 'date': '2026-12-05', 'note': note,
          'recurrence': 'none', 'is_private': 0, 'tags': '', 'created_at': stamp,
          'is_budget_included': 1,
        }).then((_) {});

    Future<int> goal(String name, int currentMinor) => db.insert('savings_goal', {
          'name': name, 'target_amount': 100000.0, 'target_amount_minor': 10000000,
          'current_amount': currentMinor / 100, 'current_amount_minor': currentMinor,
          'color': '000000', 'icon': 'x', 'created_at': stamp});
    await goal('Goa', 300000); // entries below add up to exactly this
    await goal('Twin', 0);
    await goal('Twin', 0); // two goals with one name
    await goal('Bike', 100000); // its entries add up to 1,500.00: not provable

    Future<int> debt(String name) => db.insert('debt_loan', {
          'name': name, 'type': 'loan', 'balance': 1000.0, 'balance_minor': 100000,
          'original_amount': 2000.0, 'original_amount_minor': 200000, 'interest_rate': 10.0,
          'monthly_payment': 100.0, 'monthly_payment_minor': 10000, 'start_date': stamp,
          'created_at': stamp});
    await debt('Bike loan');
    await debt('Dup');
    await debt('Dup');

    await entry('UAT Salary', 8000000, 'income', salary);
    await entry('UAT Groceries', 120050, 'expense', food);
    // Written by Build 117 and earlier: owner known only by the name in the note.
    await entry('Savings: Goa', 500000, 'expense', other,
        note: 'Contribution to savings goal "Goa".');
    await entry('Withdrawal: Goa', 200000, 'income', other,
        note: 'Withdrawal from savings goal "Goa".');
    await entry('Savings: Twin', 10000, 'expense', other,
        note: 'Contribution to savings goal "Twin".');
    await entry('Savings: Gone', 20000, 'expense', other,
        note: 'Contribution to savings goal "Gone".');
    await entry('Savings: Bike', 150000, 'expense', other,
        note: 'Contribution to savings goal "Bike".');
    await entry('Debt Payment: Bike loan', 30000, 'expense', other,
        note: 'Payment towards debt/loan "Bike loan".');
    await entry('Debt Payment: Dup', 40000, 'expense', other,
        note: 'Payment towards debt/loan "Dup".');
    // Only looks similar: the app never wrote this note.
    await entry('UAT Cash gift', 5000, 'expense', other,
        note: 'Contribution to savings goal "Goa". thanks');

    await db.insert('budget', {
        'category_id': food, 'month': '2026-12', 'limit_amount': 8000.0, 'limit_amount_minor': 800000});
    await db.insert('budget', {
        'category_id': food, 'month': '2026-12', 'limit_amount': 9000.0, 'limit_amount_minor': 900000});
    await db.insert('budget', {
        'category_id': food, 'month': '2027-01', 'limit_amount': 8000.0, 'limit_amount_minor': 800000});
    await db.insert('transaction_template', {
        'title': 'UAT Tea', 'amount': 20.5, 'amount_minor': 2050, 'type': 'expense',
        'category_id': food, 'account_id': bank});
    await db.execute('PRAGMA user_version = 24');
    await db.close();
  }

  Future<Map<String, Object?>> fingerprint(Database db) async => {
        'ledger': (await db.rawQuery(
                'SELECT id, account_id, category_id, title, amount_minor, type, date, note '
                'FROM transaction_log ORDER BY id'))
            .map((r) => r.values.join('|'))
            .toList(),
        'balances': (await db.rawQuery('SELECT id, balance_minor FROM account ORDER BY id'))
            .map((r) => r.values.join('|'))
            .toList(),
        'goals': (await db.rawQuery('SELECT id, current_amount_minor FROM savings_goal ORDER BY id'))
            .map((r) => r.values.join('|'))
            .toList(),
        'debts': (await db.rawQuery('SELECT id, balance_minor FROM debt_loan ORDER BY id'))
            .map((r) => r.values.join('|'))
            .toList(),
      };

  test('a schema 24 database upgrades: unambiguous entries are tagged, the rest are left and counted', () async {
    await buildV24();
    final raw = await open();
    final before = await fingerprint(raw);
    expect((await raw.rawQuery('PRAGMA user_version')).single.values.single, 24);
    expect((await raw.rawQuery('PRAGMA table_info(transaction_log)')).map((c) => c['name']),
        isNot(contains('entry_kind')), reason: 'the fixture is a true schema 24 ledger');
    await raw.close();

    final db = await open(version: AppDatabase.schemaVersion, upgrade: true);
    addTearDown(db.close);
    expect((await db.rawQuery('PRAGMA user_version')).single.values.single, 25);
    expect(await fingerprint(db), before, reason: 'no amount, date, account or balance moved');
    expect((await db.rawQuery('PRAGMA integrity_check')).single.values.single, 'ok');

    Future<Map<String, Object?>> row(String title) async =>
        (await db.query('transaction_log', where: 'title = ?', whereArgs: [title])).single;
    final goa = (await db.query('savings_goal', where: "name = 'Goa'")).single['id'];
    final bikeLoan = (await db.query('debt_loan', where: "name = 'Bike loan'")).single['id'];
    expect((await row('Savings: Goa'))['entry_kind'], LedgerRules.goalContribution);
    expect((await row('Savings: Goa'))['entry_owner_id'], goa);
    expect((await row('Withdrawal: Goa'))['entry_kind'], LedgerRules.goalWithdrawal);
    expect((await row('Withdrawal: Goa'))['entry_owner_id'], goa);
    expect((await row('Debt Payment: Bike loan'))['entry_kind'], LedgerRules.debtPayment);
    expect((await row('Debt Payment: Bike loan'))['entry_owner_id'], bikeLoan);

    for (final untagged in [
      'Savings: Twin', // two goals share the name
      'Savings: Gone', // the goal was deleted
      'Savings: Bike', // the entries do not add up to the goal
      'Debt Payment: Dup', // two debts share the name
      'UAT Cash gift', // not a note the app wrote
      'UAT Salary',
    ]) {
      expect((await row(untagged))['entry_kind'], isNull, reason: untagged);
    }

    final audit = (await db.query('migration_audit', where: 'version = 25')).single;
    expect(audit['record_counts'],
        'tagged: 3, ambiguous: 2, ownerless: 1, unreconciled: 1, duplicate_budgets_removed: 1');
    expect(audit['validation_result'], 'PASSED_VERIFIED');
    expect(await AppDatabase.instance.untaggedLegacyEntryCount(db), 4,
        reason: 'Twin, Gone, Bike and Dup stay flagged');

    // The tagged goal moves are internal; the untagged ones keep counting as before.
    final spending = (await db.rawQuery(
            'SELECT SUM(r.amount_minor) AS s FROM ${LedgerRules.totalRows} r WHERE ${LedgerRules.spending('r')}'))
        .single['s'];
    expect(spending, 120050 + 10000 + 20000 + 150000 + 30000 + 40000 + 5000);
    final income = (await db.rawQuery(
            'SELECT SUM(r.amount_minor) AS s FROM ${LedgerRules.totalRows} r WHERE ${LedgerRules.income('r')}'))
        .single['s'];
    expect(income, 8000000, reason: 'the 2,000.00 withdrawal is no longer income');

    // One budget per category and month, the first of the pair kept.
    final budgets = await db.query('budget', orderBy: 'id');
    expect(budgets.map((b) => b['limit_amount_minor']), [800000, 800000]);
    expect((await db.query('budget_removed_v25')).map((b) => b['limit_amount_minor']), [900000],
        reason: 'the removed duplicate is kept aside');
    await expectLater(
        db.insert('budget', {'category_id': budgets.first['category_id'], 'month': '2026-12',
          'limit_amount': 1.0}),
        throwsA(isA<DatabaseException>()));

    // Templates: category optional, destination available, data kept.
    final template = await db.rawQuery('PRAGMA table_info(transaction_template)');
    expect(template.firstWhere((c) => c['name'] == 'category_id')['notnull'], 0);
    expect(template.map((c) => c['name']), contains('destination_account_id'));
    expect((await db.query('transaction_template')).single['title'], 'UAT Tea');
    await db.insert('transaction_template', {
      'title': 'UAT Move', 'amount': 10.0, 'amount_minor': 1000, 'type': 'transfer',
      'category_id': null, 'account_id': 1, 'destination_account_id': 1});
  });

  test('running the upgrade again changes nothing', () async {
    await buildV24();
    final db = await open(version: AppDatabase.schemaVersion, upgrade: true);
    addTearDown(db.close);
    final once = await fingerprint(db);
    final tags = (await db.rawQuery(
            'SELECT id, entry_kind, entry_owner_id FROM transaction_log ORDER BY id'))
        .map((r) => r.values.join('|'))
        .toList();

    await AppDatabase.instance.upgradeDatabase(db, 24, 25);

    expect(await fingerprint(db), once);
    expect(
        (await db.rawQuery('SELECT id, entry_kind, entry_owner_id FROM transaction_log ORDER BY id'))
            .map((r) => r.values.join('|'))
            .toList(),
        tags);
    expect(await db.query('budget'), hasLength(2));
    expect(await db.query('migration_audit', where: 'version = 25'), hasLength(1));
  });

  test('a failure rolls the whole upgrade back and a retry succeeds', () async {
    await buildV24();
    var raw = await open();
    // Tagging updates ledger rows; this makes that step fail after the columns were added.
    await raw.execute('CREATE TRIGGER block_tagging BEFORE UPDATE ON transaction_log '
        "BEGIN SELECT RAISE(ABORT, 'blocked'); END");
    final before = await fingerprint(raw);
    await raw.close();

    await expectLater(open(version: AppDatabase.schemaVersion, upgrade: true), throwsA(anything));

    raw = await open();
    expect((await raw.rawQuery('PRAGMA user_version')).single.values.single, 24,
        reason: 'the version did not move');
    expect((await raw.rawQuery('PRAGMA table_info(transaction_log)')).map((c) => c['name']),
        isNot(contains('entry_kind')), reason: 'the new columns were rolled back too');
    expect(await raw.query('budget'), hasLength(3), reason: 'no duplicate was removed');
    expect(await fingerprint(raw), before);
    await raw.execute('DROP TRIGGER block_tagging');
    await raw.close();

    final db = await open(version: AppDatabase.schemaVersion, upgrade: true);
    addTearDown(db.close);
    expect((await db.rawQuery('PRAGMA user_version')).single.values.single, 25);
    expect(await AppDatabase.instance.untaggedLegacyEntryCount(db), 4);
    expect(await fingerprint(db), before);
  });
}
