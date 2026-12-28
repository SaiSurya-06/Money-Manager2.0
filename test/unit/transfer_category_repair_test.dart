import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' hide Transaction;
import 'package:money_manager/core/database/category_rules.dart';
import 'package:sqflite_common/utils/utils.dart' show firstIntValue;
import 'package:money_manager/core/database/database.dart';
import 'package:money_manager/core/database/daos/account_dao.dart';
import 'package:money_manager/core/database/daos/category_dao.dart';
import 'package:money_manager/core/database/daos/transaction_dao.dart';
import 'package:money_manager/models/account.dart';
import 'package:money_manager/models/transaction.dart';

import 'real_ledger_support.dart';

/// BUG-003: historical and new internal transfers are category-free.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Database db;

  // The migration test needs a v19-shaped ledger on purpose (no is_system column,
  // fixed category ids), so it keeps this hand-written schema; the rest use the shipped one.
  Future<void> createV19Schema() async {
    await db.execute('''
      CREATE TABLE account (
        id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL, type TEXT NOT NULL,
        balance REAL NOT NULL DEFAULT 0.0, balance_minor INTEGER NOT NULL DEFAULT 0,
        initial_balance REAL NOT NULL DEFAULT 0.0, initial_balance_minor INTEGER NOT NULL DEFAULT 0,
        icon TEXT NOT NULL, color TEXT NOT NULL, is_shared INTEGER NOT NULL DEFAULT 1,
        is_archived INTEGER NOT NULL DEFAULT 0, archived_at TEXT, recurrence_resume_after TEXT,
        display_order INTEGER, billing_configuration TEXT,
        billing_cycle_start_day INTEGER, statement_due_day INTEGER, minimum_due REAL,
        minimum_due_minor INTEGER, limit_amount REAL, limit_amount_minor INTEGER,
        created_at TEXT NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE category (
        id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL, icon TEXT NOT NULL,
        color TEXT NOT NULL, is_default INTEGER NOT NULL DEFAULT 0,
        type TEXT NOT NULL DEFAULT 'both', parent_id INTEGER, spending_limit REAL,
        spending_limit_minor INTEGER, dark_color TEXT
      )
    ''');
    await db.execute('''
      CREATE TABLE transaction_log (
        id INTEGER PRIMARY KEY AUTOINCREMENT, account_id INTEGER NOT NULL,
        category_id INTEGER NOT NULL, title TEXT NOT NULL, amount REAL NOT NULL,
        amount_minor INTEGER NOT NULL DEFAULT 0, type TEXT NOT NULL, date TEXT NOT NULL,
        note TEXT, recurrence TEXT NOT NULL DEFAULT 'none', recurrence_end_date TEXT,
        is_private INTEGER NOT NULL DEFAULT 0, tags TEXT NOT NULL DEFAULT '',
        parent_id INTEGER, transfer_to_account_id INTEGER, created_at TEXT NOT NULL,
        subcategory_id INTEGER, is_budget_included INTEGER NOT NULL DEFAULT 1,
        recurrence_template_id INTEGER, recurrence_scheduled_date TEXT,
        recurrence_resume_after TEXT
      )
    ''');
    await db.execute('CREATE TABLE budget (id INTEGER PRIMARY KEY, category_id INTEGER NOT NULL, month TEXT NOT NULL)');
    await db.execute('CREATE TABLE transaction_template (id INTEGER PRIMARY KEY, category_id INTEGER, type TEXT)');
    for (final (id, name, type) in [(1, 'Food', 'expense'), (2, 'Salary', 'income'), (8, 'Other', 'both')]) {
      await db.insert('category', {'id': id, 'name': name, 'icon': 'x', 'color': '000000', 'type': type, 'is_default': 1});
    }
  }

  Map<String, Object?> row(int id, int account, int category, int minor, String type,
          {String? note, int? dest, int? sub}) =>
      {
        'id': id, 'account_id': account, 'category_id': category, 'title': 't$id',
        'amount': minor / 100, 'amount_minor': minor, 'type': type,
        'date': '2025-03-0${id % 9 + 1}', 'note': note, 'transfer_to_account_id': dest,
        'subcategory_id': sub, 'created_at': '2025-03-01T00:00:00',
      };

  test('v20 migration clears categories only on confirmed transfers, idempotently', () async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    db = await databaseFactory.openDatabase(inMemoryDatabasePath);
    addTearDown(db.close);
    AppDatabase.setMockDatabase(db);
    await createV19Schema();
    for (final a in [1, 2, 3]) {
      await db.insert('account', {'id': a, 'name': 'A$a', 'type': 'Bank', 'icon': 'x', 'color': '0', 'created_at': 'x'});
    }
    await db.insert('transaction_log', row(1, 1, 8, 500000, 'transfer', dest: 2)); // stored destination
    await db.insert('transaction_log', row(2, 1, 1, 10000, 'transfer', note: 'Transfer to target account ID: 3')); // legacy note
    await db.insert('transaction_log', row(3, 1, 1, 20000, 'transfer')); // ambiguous
    await db.insert('transaction_log', row(4, 1, 1, 30000, 'expense')); // genuine expense
    await db.insert('transaction_log', row(5, 1, 2, 40000, 'income')); // genuine income
    await db.insert('transaction_log', row(6, 1, 8, 15000, 'expense', note: 'Credit Card payment to target account ID: 3')); // CC payment stays expense
    await db.insert('transaction_log', row(7, 1, 8, 2500, 'expense', note: 'Transfer fee')); // fee stays expense
    await AppDatabase.instance.recalculateAllBalances(db);
    final balancesBefore = await db.query('account', columns: ['id', 'balance_minor'], orderBy: 'id');
    final countBefore = firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM transaction_log'));

    await AppDatabase.instance.upgradeDatabase(db, 19, 20);

    final transfer = (await db.query('category', where: "type = 'transfer'")).single;
    expect(transfer['is_system'], 1);
    final cats = {for (final r in await db.query('transaction_log')) r['id']: r['category_id']};
    expect(cats[1], transfer['id']);
    expect(cats[2], transfer['id']);
    expect(cats[3], 1, reason: 'ambiguous rows are never modified');
    expect(cats[4], 1);
    expect(cats[5], 2);
    expect(cats[6], 8);
    expect(cats[7], 8);

    // Nothing else changed.
    expect(firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM transaction_log')), countBefore);
    expect(await db.query('account', columns: ['id', 'balance_minor'], orderBy: 'id'), balancesBefore);
    final amounts = await db.rawQuery('SELECT SUM(amount_minor) AS s FROM transaction_log');
    expect(amounts.single['s'], 500000 + 10000 + 20000 + 30000 + 40000 + 15000 + 2500);

    // Idempotent: a second run reports zero corrections and the same ambiguous row.
    final second = await CategoryRules.repairTransferCategories(db);
    expect(second.corrected, 0);
    expect(second.alreadyValid, 2);
    expect(second.ambiguousIds, [3]);

    // Protected categories exist exactly once each.
    final systemRows = await db.query('category', where: 'is_system = 1', orderBy: 'name, type');
    expect(systemRows.map((r) => '${r['name']}/${r['type']}'),
        ['Transfer/transfer', 'Uncategorized/expense', 'Uncategorized/income']);
    await CategoryRules.ensureSystemCategories(db);
    expect((await db.query('category', where: 'is_system = 1')).length, 3);
  });

  group('after v20', () {
    late RealLedger ledger;
    late int bank;
    late int savings;
    late int transferCategory;
    late int food;
    late int salary;
    final dao = TransactionDao();
    final date = DateTime(2026, 2, 1);

    Future<int> seeded(String name) async =>
        (await db.query('category', where: 'name = ?', whereArgs: [name])).single['id']! as int;

    setUp(() async {
      ledger = await RealLedger.open();
      db = ledger.db;
      food = await seeded('Food');
      salary = await seeded('Salary');
      transferCategory = await CategoryRules.ensureTransferCategory(db);
      bank = await AccountDao().insertAccount(Account(
          name: 'HDFC', type: 'Bank', balance: 10000, icon: 'x', color: '0',
          isShared: false, createdAt: date));
      savings = await AccountDao().insertAccount(Account(
          name: 'SBI', type: 'Bank', balance: 0, icon: 'x', color: '0',
          isShared: false, createdAt: date));
    });

    tearDown(() => ledger.dispose());

    test('new and edited transfers never keep an income/expense category and balances match', () async {
      final id = await dao.insertTransaction(Transaction(
          accountId: bank, transferToAccountId: savings, categoryId: food,
          title: 'Move', amount: 5000, type: 'transfer', date: date,
          isPrivate: false, createdAt: date));
      var saved = (await dao.getTransaction(id))!;
      expect(saved.categoryId, transferCategory);
      expect((await AccountDao().getAccount(bank))!.balance, 5000);
      expect((await AccountDao().getAccount(savings))!.balance, 5000);

      await dao.updateTransaction(saved.copyWith(categoryId: salary, amount: 6000), saved);
      saved = (await dao.getTransaction(id))!;
      expect(saved.categoryId, transferCategory);
      expect(saved.amount, 6000);
      expect((await AccountDao().getAccount(bank))!.balance, 4000);
      expect((await AccountDao().getAccount(savings))!.balance, 6000);

      // Switching an expense into a transfer also drops its category.
      final expenseId = await dao.insertTransaction(Transaction(
          accountId: bank, categoryId: food, title: 'Lunch', amount: 100,
          type: 'expense', date: date, isPrivate: false, createdAt: date));
      final expense = (await dao.getTransaction(expenseId))!;
      await dao.updateTransaction(
          expense.copyWith(type: 'transfer', transferToAccountId: savings), expense);
      expect((await dao.getTransaction(expenseId))!.categoryId, transferCategory);
    });

    test('category deletion and reassignment cannot touch transfers', () async {
      final id = await dao.insertTransaction(Transaction(
          accountId: bank, transferToAccountId: savings, categoryId: food,
          title: 'Move', amount: 500, type: 'transfer', date: date,
          isPrivate: false, createdAt: date));
      await dao.insertTransaction(Transaction(
          accountId: bank, categoryId: food, title: 'Lunch', amount: 100,
          type: 'expense', date: date, isPrivate: false, createdAt: date));
      final usage = await CategoryDao().getUsage(food);
      expect(usage.transactionCount, 1, reason: 'transfers are not counted against Food');
      expect(await CategoryDao().deleteCategory(food, action: CategoryDeleteAction.moveToUncategorized), 1);
      expect((await dao.getTransaction(id))!.categoryId, transferCategory);
      final uncategorized = (await db.query('category',
          where: "is_system = 1 AND name = 'Uncategorized' AND type = 'expense'")).single;
      final lunch = await db.query('transaction_log', where: "title = 'Lunch'");
      expect(lunch.single['category_id'], uncategorized['id']);
    });

    test('protected categories cannot be deleted; moving to Transfer is rejected', () async {
      await expectLater(CategoryDao().deleteCategory(transferCategory), throwsStateError);
      await dao.insertTransaction(Transaction(
          accountId: bank, categoryId: food, title: 'Lunch', amount: 100,
          type: 'expense', date: date, isPrivate: false, createdAt: date));
      await expectLater(
          CategoryDao().deleteCategory(food,
              action: CategoryDeleteAction.moveToCategory, targetId: transferCategory),
          throwsStateError);
      await expectLater(
          CategoryDao().deleteCategory(food,
              action: CategoryDeleteAction.moveToCategory, targetId: salary),
          throwsStateError, reason: 'expense rows cannot move to an income category');
      expect((await db.query('transaction_log')).single['category_id'], food);
    });
  });
}
