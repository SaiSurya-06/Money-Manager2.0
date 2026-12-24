import 'dart:io';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' hide Transaction;
import 'package:money_manager/core/database/daos/transaction_dao.dart';
import 'package:money_manager/core/finance/ledger_rules.dart';
import 'package:money_manager/models/transaction.dart';
import 'package:money_manager/pages/analytics/trend_analytics_page.dart';
import 'package:money_manager/providers/accounts_provider.dart';
import 'package:money_manager/providers/categories_provider.dart';
import 'package:money_manager/providers/debts_provider.dart';
import 'package:money_manager/providers/savings_goals_provider.dart';
import 'package:money_manager/providers/transactions_provider.dart';

import 'real_ledger_support.dart';

/// NEW-010 (split rows never use Credit Card Payment) and NEW-026 (Advanced
/// Analytics counts a split once). Disposable INR data, every figure in paise.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Database db;
  late ProviderContainer container;
  late int food, other, cardCategory, bank, card;
  final now = DateTime.now();
  final dao = TransactionDao();

  late RealLedger ledger;

  // The categories every install starts with, including the protected Credit Card Payment.
  Future<int> seeded(String name) async => (await db.query('category',
          where: 'name = ?', whereArgs: [name], orderBy: 'is_system DESC, id', limit: 1))
      .first['id']! as int;

  Future<int> account(String name, String type, int minor) => db.insert('account', {
        'name': name, 'type': type, 'balance': minor / 100, 'balance_minor': minor,
        'initial_balance': minor / 100, 'initial_balance_minor': minor,
        'icon': 'x', 'color': '000000', 'created_at': now.toIso8601String(),
      });

  // The shipped schema, constraints and start-up repairs, not a hand-written copy.
  setUp(() async {
    ledger = await RealLedger.open();
    db = ledger.db;
    food = await seeded('Food');
    other = await seeded('Other');
    cardCategory = await seeded('Credit Card Payment');
    bank = await account('UAT Bank', 'Bank', 1000000); // 10,000.00
    card = await account('UAT Card', 'Credit Card', 0);
    container = ProviderContainer();
  });

  tearDown(() async {
    container.dispose();
    await Future<void>.delayed(const Duration(milliseconds: 400));
    await ledger.dispose();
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

    Future<DerivedAnalyticsValues> trendAnalytics() async {
      await container.read(accountsProvider.notifier).loadAccounts();
      await container.read(categoriesProvider.notifier).loadCategories();
      await container.read(transactionsProvider.notifier).loadTransactions();
      await container.read(debtsProvider.notifier).loadDebts();
      await container.read(savingsGoalsProvider.notifier).loadGoals();
      container.listen(derivedAnalyticsProvider, (_, __) {});
      return container.read(derivedAnalyticsProvider);
    }

    test('Day 7 waterfall: start balance is 10,000.00, not 10,300.00', () async {
      await dao.insertTransaction(entry(300), splits: [
        {'categoryId': food, 'amount': 100.0},
        {'categoryId': other, 'amount': 200.0},
      ]);
      final v = await trendAnalytics();
      expect((v.totalBalance * 100).round(), 970000);
      expect((v.monthlyExpense * 100).round(), 30000, reason: 'the parent counts once');
      final start = v.cashAtMonthStart; // the chart's own start (spendable cash on the 1st)
      expect((start * 100).round(), 1000000, reason: 'previously 10,300.00');
      expect({for (final e in v.currentCategorySpends.entries) e.key: (e.value * 100).round()},
          {food: 10000, other: 20000});
    });

    test('AN-12 waterfall: card spending and a card bill leave the start at 10,000.00', () async {
      await dao.insertTransaction(entry(2000, title: 'UAT card dinner').copyWith(accountId: card));
      await dao.insertTransaction(entry(1500, cat: cardCategory, to: card, title: 'UAT card bill'));
      await dao.insertTransaction(entry(500, title: 'UAT_Gym').copyWith(recurrence: 'monthly'));
      expect(await bankMinor(), 800000);
      final v = await trendAnalytics();
      expect((v.monthlyExpense * 100).round(), 250000, reason: 'the bill moves money, it is not spending');
      expect((v.cashAtMonthStart * 100).round(), 1000000,
          reason: 'not 10,500.00: the dinner never left the bank, the bill did; projected gym months never did');
      expect((v.cashBalance * 100).round(), 800000, reason: 'the end of the waterfall');
    });
  });
}
