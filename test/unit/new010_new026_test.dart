import 'dart:io';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' hide Transaction;
import 'package:money_manager/core/database/daos/transaction_dao.dart';
import 'package:money_manager/core/database/database.dart';
import 'package:money_manager/core/finance/ledger_rules.dart';
import 'package:money_manager/models/transaction.dart';
import 'package:money_manager/pages/analytics/trend_analytics_page.dart';
import 'package:money_manager/pages/analytics/widgets/charts_tab.dart';
import 'package:money_manager/providers/accounts_provider.dart';
import 'package:money_manager/providers/categories_provider.dart';
import 'package:money_manager/providers/debts_provider.dart';
import 'package:money_manager/providers/savings_goals_provider.dart';
import 'package:money_manager/providers/transactions_provider.dart';

/// NEW-010 (split rows never use Credit Card Payment) and NEW-026 (Advanced
/// Analytics counts a split once). Disposable INR data, every figure in paise.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Database db;
  late ProviderContainer container;
  late int food, other, cardCategory, bank, card;
  final now = DateTime.now();
  final dao = TransactionDao();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  Future<int> category(String name, String type, {int system = 0}) => db.insert('category', {
        'name': name, 'icon': 'x', 'color': '000000', 'type': type,
        'is_default': 0, 'is_system': system,
      });

  Future<int> account(String name, String type, int minor) => db.insert('account', {
        'name': name, 'type': type, 'balance': minor / 100, 'balance_minor': minor,
        'initial_balance': minor / 100, 'initial_balance_minor': minor,
        'icon': 'x', 'color': '000000', 'created_at': now.toIso8601String(),
      });

  setUp(() async {
    db = await databaseFactory.openDatabase(inMemoryDatabasePath);
    AppDatabase.setMockDatabase(db);
    for (final sql in [
      '''CREATE TABLE account (
        id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL, type TEXT NOT NULL,
        balance REAL NOT NULL DEFAULT 0.0, balance_minor INTEGER NOT NULL DEFAULT 0,
        initial_balance REAL NOT NULL DEFAULT 0.0, initial_balance_minor INTEGER NOT NULL DEFAULT 0,
        icon TEXT NOT NULL, color TEXT NOT NULL, is_shared INTEGER NOT NULL DEFAULT 1,
        is_archived INTEGER NOT NULL DEFAULT 0, archived_at TEXT, recurrence_resume_after TEXT,
        display_order INTEGER, billing_configuration TEXT,
        billing_cycle_start_day INTEGER, statement_due_day INTEGER, minimum_due REAL,
        minimum_due_minor INTEGER, limit_amount REAL, limit_amount_minor INTEGER,
        created_at TEXT NOT NULL)''',
      '''CREATE TABLE category (
        id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL, icon TEXT NOT NULL,
        color TEXT NOT NULL, is_default INTEGER NOT NULL DEFAULT 0,
        type TEXT NOT NULL DEFAULT 'both', parent_id INTEGER, spending_limit REAL,
        spending_limit_minor INTEGER, dark_color TEXT,
        is_archived INTEGER NOT NULL DEFAULT 0, is_system INTEGER NOT NULL DEFAULT 0)''',
      '''CREATE TABLE transaction_log (
        id INTEGER PRIMARY KEY AUTOINCREMENT, account_id INTEGER NOT NULL,
        category_id INTEGER NOT NULL, title TEXT NOT NULL, amount REAL NOT NULL,
        amount_minor INTEGER NOT NULL DEFAULT 0, type TEXT NOT NULL, date TEXT NOT NULL,
        note TEXT, recurrence TEXT NOT NULL DEFAULT 'none', recurrence_end_date TEXT,
        is_private INTEGER NOT NULL DEFAULT 0, tags TEXT NOT NULL DEFAULT '',
        parent_id INTEGER, transfer_to_account_id INTEGER, created_at TEXT NOT NULL,
        subcategory_id INTEGER, is_budget_included INTEGER NOT NULL DEFAULT 1,
        recurrence_template_id INTEGER, recurrence_scheduled_date TEXT,
        recurrence_resume_after TEXT, entry_kind TEXT, entry_owner_id INTEGER)''',
      '''CREATE TABLE budget (
        id INTEGER PRIMARY KEY AUTOINCREMENT, category_id INTEGER NOT NULL, month TEXT NOT NULL,
        limit_amount REAL NOT NULL, limit_amount_minor INTEGER NOT NULL DEFAULT 0,
        recurrence TEXT NOT NULL DEFAULT 'monthly', group_name TEXT)''',
      '''CREATE TABLE savings_goal (
        id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL, target_amount REAL NOT NULL,
        target_amount_minor INTEGER NOT NULL DEFAULT 0, current_amount REAL NOT NULL DEFAULT 0.0,
        current_amount_minor INTEGER NOT NULL DEFAULT 0, target_date TEXT,
        color TEXT NOT NULL, icon TEXT NOT NULL, created_at TEXT NOT NULL)''',
      '''CREATE TABLE debt_loan (
        id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL, type TEXT NOT NULL,
        balance REAL NOT NULL, balance_minor INTEGER NOT NULL DEFAULT 0,
        original_amount REAL NOT NULL, original_amount_minor INTEGER NOT NULL DEFAULT 0,
        interest_rate REAL NOT NULL, monthly_payment REAL NOT NULL,
        monthly_payment_minor INTEGER NOT NULL DEFAULT 0, start_date TEXT NOT NULL,
        created_at TEXT NOT NULL, linked_account_id INTEGER)''',
      '''CREATE TABLE planning_meta (
        id INTEGER PRIMARY KEY AUTOINCREMENT, month TEXT NOT NULL UNIQUE,
        estimated_income REAL NOT NULL, estimated_income_minor INTEGER NOT NULL DEFAULT 0,
        strategy TEXT NOT NULL, needs_pct REAL NOT NULL, wants_pct REAL NOT NULL,
        savings_pct REAL NOT NULL, investments_pct REAL NOT NULL, emergency_pct REAL NOT NULL,
        is_completed INTEGER NOT NULL DEFAULT 1, updated_at TEXT NOT NULL)''',
    ]) {
      await db.execute(sql);
    }
    food = await category('Food', 'expense');
    other = await category('Other', 'both');
    cardCategory = await category('Credit Card Payment', 'expense', system: 1);
    bank = await account('UAT Bank', 'Bank', 1000000); // 10,000.00
    card = await account('UAT Card', 'Credit Card', 0);
    container = ProviderContainer();
  });

  tearDown(() async {
    container.dispose();
    await Future<void>.delayed(const Duration(milliseconds: 400));
    await db.close();
  });

  Transaction entry(double amount, {int? cat, int? to, String title = 'UAT Split Test'}) => Transaction(
        accountId: bank, categoryId: cat ?? food, title: title, amount: amount, type: 'expense',
        date: DateTime(now.year, now.month, 1), transferToAccountId: to,
        isBudgetIncluded: true, recurrence: 'none', isPrivate: false, createdAt: now,
      );

  Future<int> bankMinor() async =>
      (await db.query('account', where: 'id = ?', whereArgs: [bank])).single['balance_minor'] as int;

  group('NEW-010', () {
    test('a split part cannot use Credit Card Payment; nothing is saved', () async {
      await expectLater(
        dao.insertTransaction(entry(300), splits: [
          {'categoryId': food, 'amount': 100.0},
          {'categoryId': cardCategory, 'amount': 200.0},
        ]),
        throwsStateError,
      );
      expect(await db.query('transaction_log'), isEmpty);
      expect(await bankMinor(), 1000000);
    });

    test('an older split with that category can be corrected; amount and balance stay to the paise', () async {
      // Saved before the rule: put the row in directly, as the Day 7 device data was.
      final id = await dao.insertTransaction(entry(300), splits: [
        {'categoryId': food, 'amount': 100.0},
        {'categoryId': other, 'amount': 200.0},
      ]);
      await db.update('transaction_log', {'category_id': cardCategory},
          where: 'parent_id = ? AND amount_minor = 20000', whereArgs: [id]);
      expect(await bankMinor(), 970000);
      final parent = (await dao.getTransaction(id))!;

      await dao.updateTransaction(parent, parent, splits: [
        {'categoryId': food, 'amount': 100.0},
        {'categoryId': other, 'amount': 200.0},
      ]);

      final parts = await dao.getParts(id);
      expect(parts.map((p) => p.categoryId).toSet(), {food, other});
      expect(parts.map((p) => p.amountMinorUnits).fold<int>(0, (a, b) => a + b), 30000);
      expect((await dao.getTransaction(id))!.amountMinorUnits, 30000);
      expect(await bankMinor(), 970000, reason: 'recategorising must not move money');
    });

    test('undo restores a deleted older split unchanged', () async {
      final id = await dao.insertTransaction(entry(300), restoring: true, splits: [
        {'categoryId': food, 'amount': 100.0},
        {'categoryId': cardCategory, 'amount': 200.0},
      ]);
      final parts = await dao.getParts(id);
      expect({for (final p in parts) p.categoryId: p.amountMinorUnits}, {food: 10000, cardCategory: 20000});
      expect((await dao.getTransaction(id))!.amountMinorUnits, 30000);
    });

    test('the card payment flow still works: destination account, protected category', () async {
      await dao.insertTransaction(entry(500, cat: cardCategory, to: card, title: 'Card bill'));
      expect(await bankMinor(), 950000);
    });
  });

  test('NEW-010 the split picker is built from categories without Credit Card Payment', () {
    final form = File('lib/pages/transactions/transaction_form.dart').readAsStringSync();
    expect(form, contains('!CategoryRules.isCardPayment(cat)'));
    expect(form, contains('items: splitCategories.map'));
    expect(form, isNot(contains('items: filteredCategories.map')));
  });

  group('NEW-026', () {
    test('a 300 split into 100 and 200 counts once in totals and by part in categories', () async {
      final id = await dao.insertTransaction(entry(300), splits: [
        {'categoryId': food, 'amount': 100.0},
        {'categoryId': other, 'amount': 200.0},
      ]);
      final rows = [(await dao.getTransaction(id))!, ...await dao.getParts(id)];
      expect(LedgerRules.totalTransactions(rows).map((t) => t.amountMinorUnits), [30000]);
      final byCategory = <int, int>{};
      for (final t in LedgerRules.categoryTransactions(rows)) {
        byCategory[t.categoryId] = (byCategory[t.categoryId] ?? 0) + t.amountMinorUnits;
      }
      expect(byCategory, {food: 10000, other: 20000});
    });

    test('Day 7 waterfall: start balance is 10,000.00, not 10,300.00', () async {
      await dao.insertTransaction(entry(300), splits: [
        {'categoryId': food, 'amount': 100.0},
        {'categoryId': other, 'amount': 200.0},
      ]);
      await container.read(accountsProvider.notifier).loadAccounts();
      await container.read(categoriesProvider.notifier).loadCategories();
      await container.read(transactionsProvider.notifier).loadTransactions();
      await container.read(debtsProvider.notifier).loadDebts();
      await container.read(savingsGoalsProvider.notifier).loadGoals();
      container.listen(derivedAnalyticsProvider, (_, __) {});
      final v = container.read(derivedAnalyticsProvider);
      expect((v.totalBalance * 100).round(), 970000);
      expect((v.monthlyExpense * 100).round(), 30000, reason: 'the parent counts once');
      final start = waterfallStartingBalance(v); // the chart's own start (spendable cash)
      expect((start * 100).round(), 1000000, reason: 'previously 10,300.00');
      expect({for (final e in v.currentCategorySpends.entries) e.key: (e.value * 100).round()},
          {food: 10000, other: 20000});
    });
  });
}
