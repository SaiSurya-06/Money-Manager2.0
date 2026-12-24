import 'package:money_manager/core/agent/coaching_engine.dart';
import 'package:money_manager/core/agent/ui_adapter.dart';
import 'package:money_manager/core/finance/net_worth.dart';
import 'package:money_manager/core/agent/financial_brain.dart' hide FinancialEngine;
import 'package:money_manager/core/agent/execution_plan.dart';
import 'package:money_manager/core/agent/retriever.dart';
import 'package:money_manager/core/agent/score_engine.dart';
import 'package:money_manager/providers/accounts_provider.dart';
import 'package:money_manager/providers/savings_goals_provider.dart';
import 'package:money_manager/core/analytics/monthly_report_generator.dart';
import 'package:money_manager/pages/analytics/trend_analytics_page.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' hide Transaction;
import 'package:money_manager/core/analytics/ai_analyst.dart';
import 'package:money_manager/core/analytics/analyzers/budget_analyzer.dart';
import 'package:money_manager/core/analytics/daily_budget_calculator.dart';
import 'package:money_manager/core/analytics/financial_engine.dart';
import 'package:money_manager/core/database/daos/budget_dao.dart';
import 'package:money_manager/core/database/daos/debt_loan_dao.dart';
import 'package:money_manager/core/database/daos/savings_goal_dao.dart';
import 'package:money_manager/core/database/daos/transaction_dao.dart';
import 'package:money_manager/core/finance/ledger_rules.dart';
import 'package:money_manager/models/budget.dart';
import 'package:money_manager/models/category.dart';
import 'package:money_manager/models/debt_loan.dart';
import 'package:money_manager/models/savings_goal.dart';
import 'package:money_manager/models/transaction.dart';
import 'package:money_manager/pages/more/budget_blueprint_page.dart';
import 'package:money_manager/providers/analytics_provider.dart';
import 'package:money_manager/providers/budgets_provider.dart';
import 'package:money_manager/providers/categories_provider.dart';
import 'package:money_manager/providers/debts_provider.dart';
import 'package:money_manager/providers/planning_state_provider.dart';
import 'package:money_manager/providers/transactions_provider.dart';

import 'real_ledger_support.dart';

/// Day 3: budgets, Money Map, savings, debts, dashboard and analytics.
/// Disposable INR data; amounts are checked in paise.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Database db;
  late ProviderContainer container;
  late int food, rent, salary, friend;
  late int bank, card;

  final now = DateTime.now();
  final month = now.toIso8601String().substring(0, 7);
  final dao = TransactionDao();

  late RealLedger ledger;

  // The categories every install starts with (onCreate seeds them; ids differ between installs).
  Future<int> seeded(String name) async => (await db.query('category',
          where: 'name = ?', whereArgs: [name], orderBy: 'is_system DESC, id', limit: 1))
      .first['id']! as int;

  Future<int> category(String name, String type) => db.insert('category', {
        'name': name, 'icon': 'x', 'color': '000000', 'type': type, 'is_default': 0,
      });

  Future<int> account(String name, String type, int minor) => db.insert('account', {
        'name': name, 'type': type, 'balance': minor / 100, 'balance_minor': minor,
        'initial_balance': minor / 100, 'initial_balance_minor': minor,
        'icon': 'x', 'color': '000000', 'created_at': now.toIso8601String(),
      });

  // The shipped schema, constraints, seeded categories and start-up repairs (audit v2 No. 76).
  setUp(() async {
    ledger = await RealLedger.open();
    db = ledger.db;
    food = await seeded('Food');
    rent = await seeded('Rent');
    salary = await seeded('Salary');
    friend = await category('Asha', 'person');
    bank = await account('Bank', 'Bank', 5000000);
    card = await account('Card', 'Credit Card', 0);
    container = ProviderContainer();
  });

  tearDown(() async {
    container.dispose();
    // Let notifier loads that are still in flight finish before the db closes.
    await Future<void>.delayed(const Duration(milliseconds: 100));
    await ledger.dispose();
  });

  Transaction entry(double amount, {int? cat, String type = 'expense', DateTime? date,
          int? to, bool budget = true, String? note, int? id, int? parent}) =>
      Transaction(
        id: id, parentId: parent,
        accountId: bank, categoryId: cat ?? food, title: 'UAT', amount: amount, type: type,
        date: date ?? DateTime(now.year, now.month, 1), note: note, transferToAccountId: to,
        isBudgetIncluded: budget, recurrence: 'none', isPrivate: false, createdAt: now,
      );

  Future<void> eventually(bool Function() check, String what) async {
    for (var i = 0; i < 100 && !check(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 30));
    }
    expect(check(), isTrue, reason: what);
  }

  Future<Map<int, int>> limits() async => {
        for (final b in await BudgetDao().getBudgetsForMonth(month)) b.categoryId: b.limitAmountMinor
      };

  Future<void> budget(int cat, int minor, {String? group}) => BudgetDao.upsert(db,
      categoryId: cat, month: month, limitMinor: minor, groupName: group);

  group('budgets', () {
    test('#6 spending follows add, edit and delete through the loaded ledger', () async {
      await budget(food, 500000);
      final budgets = container.read(budgetsProvider.notifier);
      final ledger = container.read(transactionsProvider.notifier);
      double? spent() => container.read(budgetsProvider).categorySpendings[food];
      await budgets.loadBudgetsForCurrentMonth();

      final id = await dao.insertTransaction(entry(1234.56));
      await ledger.loadTransactions();
      await eventually(() => spent() == 1234.56, 'after add');

      final saved = entry(1234.56, id: id);
      await dao.updateTransaction(saved.copyWith(amount: 200.05), saved);
      await ledger.loadTransactions();
      await eventually(() => spent() == 200.05, 'after edit');

      await dao.deleteTransaction(saved.copyWith(amount: 200.05));
      await ledger.loadTransactions();
      await eventually(() => (spent() ?? 0) == 0, 'after delete');
    });

    test('#19 a transfer keeps the total and the group', () async {
      await budget(food, 500000, group: 'Wants');
      await budget(rent, 1500000, group: 'Needs');
      final notifier = container.read(budgetsProvider.notifier);
      expect(await notifier.transferBudget(rent, food, 123456), isNull);
      expect(await limits(), {food: 623456, rent: 1376544});
      final groups = {for (final b in await BudgetDao().getBudgetsForMonth(month)) b.categoryId: b.groupName};
      expect(groups, {food: 'Wants', rent: 'Needs'});
    });

    test('#19 same category, excess and zero are refused', () async {
      await budget(food, 500000);
      await budget(rent, 1500000);
      final notifier = container.read(budgetsProvider.notifier);
      expect(await notifier.transferBudget(food, food, 100), isNotNull);
      expect(await notifier.transferBudget(food, rent, 500001), isNotNull);
      expect(await notifier.transferBudget(food, rent, 0), isNotNull);
      expect(await limits(), {food: 500000, rent: 1500000});
    });

    test('#19 a failure on the second write rolls back the first', () async {
      await budget(food, 500000);
      await budget(rent, 1500000);
      await db.execute('''CREATE TRIGGER fail_food BEFORE UPDATE ON budget
        WHEN NEW.category_id = $food BEGIN SELECT RAISE(ABORT, 'disk'); END''');
      final notifier = container.read(budgetsProvider.notifier);
      expect(await notifier.transferBudget(rent, food, 10000), isNotNull);
      expect(await limits(), {food: 500000, rent: 1500000});
    });

    test('#62 approved reductions are applied together or not at all', () async {
      await budget(food, 500000);
      await budget(rent, 1500000);
      final categories = [
        Category(id: food, name: 'Food', icon: 'x', color: '0', isDefault: false),
        Category(id: rent, name: 'Rent', icon: 'x', color: '0', isDefault: false),
      ];
      final changes = optimizationChanges([
        OptimizationSuggestion(categoryName: 'Food', reductionAmount: 750.25),
        OptimizationSuggestion(categoryName: 'No budget here', reductionAmount: 99),
      ], [Budget(categoryId: food, month: month, limitAmount: 5000)], categories);
      expect(changes, {food: 424975});

      final notifier = container.read(budgetsProvider.notifier);
      await db.execute('''CREATE TRIGGER fail_rent BEFORE UPDATE ON budget
        WHEN NEW.category_id = $rent BEGIN SELECT RAISE(ABORT, 'disk'); END''');
      expect(await notifier.applyOptimizations({food: 424975, rent: 1}), isFalse);
      expect(await limits(), {food: 500000, rent: 1500000});
      expect(await notifier.applyOptimizations(changes), isTrue);
      expect(await limits(), {food: 424975, rent: 1500000});
    });

    test('#103 overlapping budget loads create one Total Budget category', () async {
      final notifier = container.read(budgetsProvider.notifier);
      await Future.wait([for (var i = 0; i < 6; i++) notifier.loadBudgetsForMonth(month)]);
      final rows = await db.query('category', where: "name = 'Total Budget'");
      expect(rows, hasLength(1));
      expect(rows.single['is_system'], 1);
    });

    test('#103 Total Budget is not offered in pickers, old or new', () {
      final state = CategoriesState(categories: const [
        Category(id: 1, name: 'Total Budget', icon: 'x', color: '0', isDefault: true),
        Category(id: 2, name: 'Total Budget', icon: 'x', color: '0', isDefault: false, isSystem: true),
        Category(id: 3, name: 'Food', icon: 'x', color: '0', isDefault: true),
      ]);
      expect(state.selectableCategories.map((c) => c.id), [3]);
    });
  });

  group('#20 one eligibility rule', () {
    test('SQL and in-memory spending agree on exclusions, splits, card payments and month edges', () async {
      final last = DateTime(now.year, now.month + 1, 0).day;
      await dao.insertTransaction(entry(100.10, date: DateTime(now.year, now.month, 1)));
      await dao.insertTransaction(entry(50.05, date: DateTime(now.year, now.month, last, 23, 59)));
      await dao.insertTransaction(entry(999, date: DateTime(now.year, now.month + 1, 1)));
      await dao.insertTransaction(entry(60, budget: false));
      await dao.insertTransaction(entry(700, to: card));
      await dao.insertTransaction(entry(900), splits: [
        {'categoryId': food, 'amount': 600.25},
        {'categoryId': rent, 'amount': 299.75},
      ]);
      await dao.insertTransaction(entry(400, budget: false), splits: [
        {'categoryId': food, 'amount': 200.0},
        {'categoryId': rent, 'amount': 200.0},
      ]);

      const foodMinor = 10010 + 5005 + 60025;
      final rows = await db.rawQuery('''
        SELECT SUM(r.amount_minor) AS total FROM ${LedgerRules.categoryRows} r
        WHERE ${LedgerRules.budgetSpending('r')} AND r.category_id = ?
          AND strftime('%Y-%m', r.date) = ?''', [food, month]);
      expect(rows.single['total'], foodMinor);

      final all = await dao.getAllTransactions();
      expect(budgetSpentMinor(all, food, month), foodMinor);
      expect(budgetSpentMinor(all, rent, month), 29975);
    });
  });

  group('Money Map plan', () {
    Future<void> savedPlan() => db.insert('planning_meta', {
          'month': month, 'estimated_income': 80000.0, 'estimated_income_minor': 8000000,
          'strategy': '50/30/20', 'needs_pct': 50, 'wants_pct': 30, 'savings_pct': 20,
          'investments_pct': 0, 'emergency_pct': 0, 'updated_at': now.toIso8601String(),
        });

    test('#23 saved allocations load before any screen has loaded categories', () async {
      await savedPlan();
      await budget(food, 800000);
      final notifier = container.read(planningStateProvider.notifier);
      await notifier.loadPlanningMeta();
      expect(container.read(planningStateProvider).categoryBudgets, {'Food': 8000.0});
    });

    test('#58 a category removed from the plan loses its budget on save, not before', () async {
      await savedPlan();
      await budget(food, 800000);
      await budget(rent, 1500000);
      final notifier = container.read(planningStateProvider.notifier);
      await notifier.loadPlanningMeta();
      notifier.removeCategoryBudget('Food');
      expect((await limits()).keys, unorderedEquals([food, rent]));
      expect(await notifier.commitPlanToDatabase(), isTrue);
      expect(await limits(), {rent: 1500000});
    });

    test('#22 a failed save stores nothing and keeps the entries', () async {
      final notifier = container.read(planningStateProvider.notifier);
      await notifier.loadPlanningMeta();
      notifier.updateSalary(80000);
      notifier.updateCategoryBudget('Food', 8000);
      notifier.updateCategoryBudget('Pet care', 1500);
      Future<int> userCategories() async =>
          (await db.query('category', where: "name != 'Total Budget'")).length;
      final categoriesBefore = await userCategories();
      await db.execute('''CREATE TRIGGER fail_budget BEFORE INSERT ON budget
        BEGIN SELECT RAISE(ABORT, 'disk'); END''');

      expect(await notifier.commitPlanToDatabase(), isFalse);
      expect(await db.query('planning_meta'), isEmpty);
      expect(await db.query('budget'), isEmpty);
      expect(await userCategories(), categoriesBefore);
      final state = container.read(planningStateProvider);
      expect(state.categoryBudgets, {'Food': 8000.0, 'Pet care': 1500.0});
      expect(state.saveError, isNotNull, reason: 'shown beside the entries');
      expect(state.errorMessage, isNull, reason: 'the screen stays mounted (#29)');

      await db.execute('DROP TRIGGER fail_budget');
      expect(await notifier.commitPlanToDatabase(), isTrue);
      expect(await userCategories(), categoriesBefore + 1);
      expect((await db.query('budget')).length, 2);
    });

    test('#55 any split that totals 100 percent is complete', () {
      PlanningState split(double n, double w, double s) => PlanningState(
          selectedMonth: month, needsPct: n, wantsPct: w, savingsPct: s);
      expect(split(33.33, 33.33, 33.34).splitIsComplete, isTrue);
      expect(split(99.99999999999999, 0, 0).splitIsComplete, isTrue);
      expect(split(50.1, 29.95, 19.95).splitIsComplete, isTrue);
      expect(split(50, 30, 19.99).splitIsComplete, isFalse);
      expect(split(50, 30, 20.01).splitIsComplete, isFalse);
    });
  });

  group('NEW-001 blueprint', () {
    test('averages use three completed months of budget-eligible spending only', () async {
      DateTime back(int months) => DateTime(now.year, now.month - months, 10);
      await dao.insertTransaction(entry(3000, date: back(1)));
      await dao.insertTransaction(entry(1000, date: back(3)));
      await dao.insertTransaction(entry(9999, date: back(4)));
      await dao.insertTransaction(entry(7777));
      await dao.insertTransaction(entry(5555, date: back(1), to: card));
      await dao.insertTransaction(entry(4444, date: back(1), budget: false));
      await dao.insertTransaction(entry(2222, date: back(1), type: 'income', cat: salary));
      expect(await blueprintMonthlyAverages(db, now), {food: 2000.0});
    });

    test('categories without spending get no budget', () {
      expect(blueprintLimitsMinor([food, rent, friend], 30000, {food: 2000, rent: 1000}),
          {food: 2000000, rent: 1000000});
      expect(blueprintLimitsMinor([food, rent], 30000, {}), isEmpty);
    });
  });

  group('savings and debts', () {
    test('#25 a goal under one month away gets advice instead of an exception', () {
      final result = FinancialEngine.optimizeGoalSavings(
        targetAmount: 10000, currentAmount: 9500, currentSavingsRate: 20000,
        budgets: [], categories: [], categoryMonthlySpends: {},
        monthsToReduce: 3, currencyCode: 'INR',
      );
      expect(result.recommendationText, contains('within a month'));
      expect(result.suggestions, isEmpty);
    });

    test('#26 a contribution cannot be edited or deleted while its goal exists, even after a rename', () async {
      final goals = SavingsGoalDao();
      final goalId = await goals.insertSavingsGoal(SavingsGoal(
          name: 'Trip', targetAmount: 50000, color: '0', icon: 'x', createdAt: now));
      await goals.contribute(goalId: goalId, fromAccountId: bank, amountMinor: 250000);
      final stored = (await db.query('transaction_log')).single;
      final id = stored['id'] as int;
      final row = Transaction.fromMap(stored);
      int balance(List<Map<String, Object?>> rows) => rows.single['balance_minor'] as int;
      Future<int> bankMinor() async =>
          balance(await db.query('account', where: 'id = ?', whereArgs: [bank]));
      final before = await bankMinor();

      await expectLater(dao.deleteTransaction(row), throwsA(isA<LinkedEntryException>()));
      await expectLater(dao.deleteCapturing(id), throwsA(isA<LinkedEntryException>()));
      await expectLater(dao.bulkDeleteTransactions([row]), throwsA(isA<LinkedEntryException>()));
      await expectLater(dao.updateTransaction(row.copyWith(amount: 1), row),
          throwsA(isA<LinkedEntryException>()));
      expect(await bankMinor(), before);

      final goal = (await goals.getAllSavingsGoals()).single;
      await goals.updateSavingsGoal(goal.copyWith(name: 'Goa'));
      expect((await db.query('transaction_log')).single['note'],
          'Contribution to savings goal "Goa".');
      expect((await db.query('transaction_log')).single['entry_owner_id'], goalId);
      await expectLater(dao.deleteCapturing(id), throwsA(isA<LinkedEntryException>()));

      await goals.deleteSavingsGoal(goalId, returnToAccountId: bank);
      expect(await dao.deleteCapturing(id), isNotNull);
    });

    test('#26 a debt payment is protected the same way; ordinary notes are not', () async {
      final debts = DebtLoanDao();
      await debts.insertDebtLoan(DebtLoan(name: 'Bike', type: 'loan', balance: 1000,
          originalAmount: 5000, interestRate: 0, monthlyPayment: 500, startDate: now, createdAt: now));
      final linked = await dao.insertTransaction(entry(500, note: 'Payment towards debt/loan "Bike".'));
      final plain = await dao.insertTransaction(entry(500, note: 'Payment towards debt/loan "Bike". cash'));
      await expectLater(dao.deleteCapturing(linked), throwsA(isA<LinkedEntryException>()));
      expect(await dao.deleteCapturing(plain), isNotNull);
    });

    test('#27 a payment above the amount owed changes nothing', () async {
      final id = await DebtLoanDao().insertDebtLoan(DebtLoan(name: 'Bike', type: 'loan',
          balance: 1000.50, originalAmount: 5000, interestRate: 0, monthlyPayment: 500,
          startDate: now, createdAt: now));
      final notifier = container.read(debtsProvider.notifier);
      await notifier.loadDebts();
      Future<int> minor(String table, int row) async => (await db.query(table,
          where: 'id = ?', whereArgs: [row])).single['balance_minor'] as int;

      expect(await notifier.recordPayment(id, 1000.51, bank), isFalse);
      expect(await minor('account', bank), 5000000);
      expect(await minor('debt_loan', id), 100050);
      expect(await db.query('transaction_log'), isEmpty);
    });

    test('#61 total interest is simulated month by month', () {
      DebtLoan loan(double balance, double rate, double payment) => DebtLoan(
          name: 'x', type: 'loan', balance: balance, originalAmount: balance,
          interestRate: rate, monthlyPayment: payment, startDate: now, createdAt: now);
      // 1% a month on 1,000 paying 600: interest 10.00, then 4.10 on the 410 left.
      expect(loan(1000, 12, 600).totalInterestPaid, closeTo(14.10, 0.001));
      expect(loan(1000, 0, 300).totalInterestPaid, 0);
      expect(loan(100000, 24, 500).monthsToPayoff, -1);
    });
  });

  group('dashboard and analytics', () {
    test('#28 account net worth on each day comes from account balances as of that day', () {
      Map<String, Object?> acct(int id, int minor, String created, {String? archivedAt}) => {
            'id': id, 'balance_minor': minor, 'created_at': created,
            'is_archived': archivedAt == null ? 0 : 1, 'archived_at': archivedAt,
          };
      Map<String, Object?> row(int account, String type, int minor, String date,
              {int? to, String? note}) =>
          {
            'account_id': account, 'type': type, 'amount_minor': minor,
            'date': date, 'note': note, 'transfer_to_account_id': to,
          };
      final points = netWorthSeries(
        now: DateTime(2026, 12, 16, 9),
        accounts: [
          acct(1, 4000000, '2026-01-01'),
          acct(2, -500000, '2026-01-01'),                                // card
          acct(3, 250000, '2026-12-08'),                                 // opened on the 8th
          acct(4, 900000, '2026-01-01', archivedAt: '2026-12-15T10:00'),  // archived on the 15th
        ],
        firstEntryDay: const {},
        rows: [
          row(1, 'expense', 450000, '2026-12-11', note: 'Payment towards debt/loan "Car".'),
          row(1, 'expense', 10000, '2026-12-16'),           // today
          row(1, 'expense', 200050, '2026-12-14', to: 2),   // card payment
          row(2, 'expense', 77777, '2026-12-13'),           // card purchase
          row(1, 'transfer', 30000, '2026-12-12', to: 3),   // between accounts
          row(1, 'income', 500000, '2026-12-10'),
          row(1, 'income', 999, '2026-12-20'),              // dated in the future
        ],
      );
      int at(int day) => (points.firstWhere((p) => p.date.day == day && p.date.month == 12).amount * 100).round();
      expect(points, hasLength(31));
      // Today: the three active accounts. The archived one is gone.
      expect(at(16), 3750000);
      // Yesterday it was archived; the day before it still counted.
      expect(at(15), 3759001);
      expect(at(14), 4659001);
      // The card payment on the 14th is between two accounts.
      expect(at(13), 4659001);
      // The card purchase on the 13th is a liability taken on that day.
      expect(at(12), 4736778);
      expect(at(11), 4736778);
      // A payment towards a standalone debt left an account on the 11th.
      expect(at(10), 5186778);
      expect(at(9), 4686778);
      expect(at(8), 4686778);
      // Account 3 did not exist on the 7th. Its balance before its transfer in was 2,200.
      expect(at(7), 4686778 - 220000);
    });

    test('#28 an entry dated before the account was added brings the account in from that day', () {
      final points = netWorthSeries(
        now: DateTime(2026, 12, 16, 9),
        accounts: [
          {'id': 1, 'balance_minor': 100000, 'created_at': '2026-12-16', 'is_archived': 0, 'archived_at': null},
        ],
        firstEntryDay: const {1: '2026-12-10'},
        rows: [
          {'account_id': 1, 'type': 'income', 'amount_minor': 40000, 'date': '2026-12-12',
            'note': null, 'transfer_to_account_id': null},
        ],
      );
      int at(int day) => (points.firstWhere((p) => p.date.day == day).amount * 100).round();
      expect(at(12), 100000);
      expect(at(10), 60000);
      expect(at(9), 0);
    });

    test('#66 one INR net worth on every screen, with card debt counted once', () async {
      await db.delete('account');
      final wallet = await account('UAT_Bank', 'Bank', 12345678);
      await account('UAT_Cash', 'Cash', 250057);
      final uatCard = await account('UAT_Card', 'Credit Card', -1876543);
      final old = await account('UAT_Old', 'Bank', 999999);
      await db.update('account', {'is_archived': 1}, where: 'id = ?', whereArgs: [old]);
      Future<int> debt(String name, String type, int minor) => db.insert('debt_loan', {
            'name': name, 'type': type, 'balance': minor / 100, 'balance_minor': minor,
            'original_amount': minor / 100, 'original_amount_minor': minor,
            'interest_rate': 10.0, 'monthly_payment': 5000.0,
            'start_date': now.toIso8601String(), 'created_at': now.toIso8601String(),
          });
      final loan = await debt('UAT_CarLoan', 'loan', 4500010);
      final goal = await db.insert('savings_goal', {
        'name': 'UAT_Goa', 'target_amount': 100000.0,
        'current_amount': 30000.25, 'current_amount_minor': 3000025,
        'color': '000000', 'icon': 'x', 'created_at': now.toIso8601String(),
      });

      // 123456.78 + 2500.57 - 18765.43 (card) + 30000.25 (goal) - 45000.10 (loan)
      const expected = 9219207;

      final accounts = container.read(accountsProvider.notifier);
      final debts = container.read(debtsProvider.notifier);
      final goals = container.read(savingsGoalsProvider.notifier);
      container.listen(derivedAnalyticsProvider, (_, __) {});
      // The chart is account net worth: no goals, no standalone debts (#28).
      Future<void> allScreensShow(int minor, int accountsMinor, String when) async {
        await accounts.loadAccounts();
        await debts.loadDebts();
        await goals.loadGoals();
        await container.read(transactionsProvider.notifier).loadTransactions();
        // Dashboard card and Accounts page.
        expect(container.read(activeNetWorthMinorProvider), minor, reason: when);
        // Trend analytics.
        expect((container.read(derivedAnalyticsProvider).totalBalance * 100).round(), minor,
            reason: when);
        // Dashboard analytics state and the last point of the Net Worth chart.
        final analytics = container.read(analyticsProvider.notifier);
        analytics.refreshAnalytics();
        await eventually(
            () =>
                container.read(analyticsProvider).hasData &&
                (container.read(analyticsProvider).totalBalance * 100).round() == minor &&
                (container.read(analyticsProvider).netWorthData.last.amount * 100).round() ==
                    accountsMinor,
            'analytics total $minor, account chart $accountsMinor: $when');
        // Assistant.
        final fetched = await DatabaseRetriever.retrieve(ExecutionPlan(
          intent: 'balance', responseType: 'account_balance',
          requiredTools: const ['account'], requiredStrategies: const [],
          needsForecast: false, needsDecision: false, needsCoaching: false, confidence: 1,
        ));
        expect((fetched.netWorth * 100).round(), minor, reason: when);
      }

      await allScreensShow(expected, 10719192, 'as stored');

      await dao.insertTransaction(Transaction(
        accountId: wallet, categoryId: food, title: 'UAT card bill', amount: 5000,
        type: 'expense', date: now, transferToAccountId: uatCard,
        recurrence: 'none', isPrivate: false, createdAt: now,
      ));
      await allScreensShow(expected, 10719192, 'after paying the card');

      await debts.loadDebts();
      expect(await debts.recordPayment(loan, 5000, wallet), isTrue);
      await allScreensShow(expected, 10219192, 'after a loan payment');

      await goals.loadGoals();
      expect(await goals.addContribution(goalId: goal, fromAccountId: wallet, amount: 2500), isTrue);
      await allScreensShow(expected, 9969192, 'after a goal contribution');

      await dao.insertTransaction(Transaction(
        accountId: uatCard, categoryId: food, title: 'UAT dinner', amount: 1234.56,
        type: 'expense', date: now, recurrence: 'none', isPrivate: false, createdAt: now,
      ));
      await allScreensShow(expected - 123456, 9845736, 'after a card purchase');
    });

    Future<int> debtRow(String name, String type, int minor) => db.insert('debt_loan', {
          'name': name, 'type': type, 'balance': minor / 100, 'balance_minor': minor,
          'original_amount': minor / 100, 'original_amount_minor': minor,
          'interest_rate': 10.0, 'monthly_payment': 5000.0,
          'start_date': now.toIso8601String(), 'created_at': now.toIso8601String(),
        });

    test('#66 distinct debts that share a name are each counted', () async {
      await db.delete('account');
      await account('HDFC', 'Credit Card', -1000000);
      expect((await NetWorth.load(db)).minor, -1000000);
      await debtRow('HDFC', 'loan', 4500000);
      expect((await NetWorth.load(db)).minor, -5500000);
      await debtRow(' hdfc ', 'credit_card', 250000);
      expect((await NetWorth.load(db)).minor, -5750000);
      await debtRow('HDFC', 'loan', 100000);
      expect((await NetWorth.load(db)).minor, -5850000);
    });

    group('#66 linked debts', () {
      Future<int> netWorth() async => (await NetWorth.load(db)).minor;
      Future<void> link(int debtId, int? accountId) => db.update(
          'debt_loan', {'linked_account_id': accountId}, where: 'id = ?', whereArgs: [debtId]);
      late int visa;

      setUp(() async {
        await db.delete('account');
        visa = await account('Travel Visa', 'Credit Card', -1876543);
      });

      test('a linked debt with a different name is counted once, from the account balance', () async {
        final id = await debtRow('ICICI dues', 'credit_card', 1800000);
        expect(await netWorth(), -3676543, reason: 'an existing duplicate stays until it is linked');
        await link(id, visa);
        expect(await netWorth(), -1876543);
      });

      test('distinct debts with the same name both count when only one is linked', () async {
        final first = await debtRow('HDFC', 'credit_card', 1876543);
        await debtRow('HDFC', 'loan', 4500000);
        await link(first, visa);
        expect(await netWorth(), -1876543 - 4500000);
      });

      test('a standalone debt still counts', () async {
        await debtRow('Car loan', 'loan', 4500000);
        expect(await netWorth(), -6376543);
      });

      test('a link to an archived or missing account does not hide the debt', () async {
        final id = await debtRow('ICICI dues', 'credit_card', 1876543);
        await link(id, visa);
        await db.update('account', {'is_archived': 1}, where: 'id = ?', whereArgs: [visa]);
        expect(await netWorth(), -1876543);
        await link(id, 987654);
        expect(await netWorth(), -1876543);
      });

      test('an existing debt can be linked and unlinked', () async {
        await debtRow('ICICI dues', 'credit_card', 1876543);
        final notifier = container.read(debtsProvider.notifier);
        await notifier.loadDebts();
        DebtLoan debt() => container.read(debtsProvider).debts.single;
        expect(debt().linkedAccountId, isNull);

        expect(await notifier.updateDebt(debt().copyWith(linkedAccountId: visa)), isTrue);
        expect(await netWorth(), -1876543);
        expect(await notifier.updateDebt(debt().copyWith(name: 'Renamed')), isTrue);
        expect(debt().linkedAccountId, visa, reason: 'an unrelated edit keeps the link');
        expect(await notifier.updateDebt(debt().copyWith(linkedAccountId: null)), isTrue);
        expect(debt().linkedAccountId, isNull);
        expect(await netWorth(), -3753086);
      });

      test('paying a linked debt pays down the linked account and leaves net worth unchanged', () async {
        final wallet = await account('UAT_Bank', 'Bank', 5000000);
        final id = await debtRow('ICICI dues', 'credit_card', 1876543);
        await link(id, visa);
        final before = await netWorth();
        final notifier = container.read(debtsProvider.notifier);
        await notifier.loadDebts();
        expect(await notifier.recordPayment(id, 5000, wallet), isTrue);

        Future<int> minor(String table, int row) async => (await db.query(table,
            where: 'id = ?', whereArgs: [row])).single['balance_minor'] as int;
        expect(await minor('account', wallet), 4500000);
        expect(await minor('account', visa), -1376543);
        expect(await minor('debt_loan', id), 1376543);
        expect(await netWorth(), before);
        final row = (await db.query('transaction_log')).single;
        expect(row['type'], 'transfer');
        expect(row['transfer_to_account_id'], visa);
        expect(row['note'], 'Payment towards debt/loan "ICICI dues".');
        await expectLater(dao.deleteCapturing(row['id'] as int), throwsA(isA<LinkedEntryException>()));
      });

      test('a linked debt cannot be paid from its own account', () async {
        final id = await debtRow('ICICI dues', 'credit_card', 1876543);
        await link(id, visa);
        final notifier = container.read(debtsProvider.notifier);
        await notifier.loadDebts();
        expect(await notifier.recordPayment(id, 5000, visa), isFalse);
        expect((await db.query('account')).single['balance_minor'], -1876543);
        expect((await db.query('debt_loan')).single['balance_minor'], 1876543);
        expect(await db.query('transaction_log'), isEmpty);
      });
    });

    group('#28 past points do not move with goals or standalone debts', () {
      String daysAgo(int n) =>
          DateTime(now.year, now.month, now.day - n).toIso8601String().substring(0, 10);

      setUp(() async {
        await db.update('account', {'created_at': daysAgo(60)});
        await db.update('account', {'balance': -18765.43, 'balance_minor': -1876543},
            where: 'id = ?', whereArgs: [card]);
        await db.insert('transaction_log', {
          'account_id': card, 'category_id': food, 'title': 'UAT card purchase',
          'amount': 1234.56, 'amount_minor': 123456, 'type': 'expense',
          'date': daysAgo(5), 'created_at': now.toIso8601String(),
        });
      });

      /// Waits for the reload that shows the current total, then returns the chart.
      Future<List<int>> chart() async {
        final notifier = container.read(analyticsProvider.notifier);
        final total = (await NetWorth.load(db)).minor;
        notifier.refreshAnalytics();
        await eventually(
            () =>
                container.read(analyticsProvider).hasData &&
                (container.read(analyticsProvider).totalBalance * 100).round() == total,
            'chart reloaded');
        return [
          for (final p in container.read(analyticsProvider).netWorthData) (p.amount * 100).round()
        ];
      }

      // bank 50,000.00 and a card owing 18,765.43, of which 1,234.56 was spent 5 days ago.
      final expected = [
        for (var i = 30; i >= 0; i--) i > 5 ? 5000000 - 1753087 : 5000000 - 1876543,
      ];

      test('card liabilities are included as of the date they arose', () async {
        expect(await chart(), expected);
      });

      test('adding a standalone debt', () async {
        expect(await chart(), expected);
        await debtRow('New loan', 'loan', 4500000);
        expect(await chart(), expected);
        expect((container.read(analyticsProvider).totalBalance * 100).round(), 3123457 - 4500000);
      });

      test('editing a standalone debt balance', () async {
        final id = await debtRow('Car loan', 'loan', 4500000);
        expect(await chart(), expected);
        await db.update('debt_loan', {'balance': 48000.0, 'balance_minor': 4800000},
            where: 'id = ?', whereArgs: [id]);
        expect(await chart(), expected);
      });

      test('deleting a goal', () async {
        final goal = await db.insert('savings_goal', {
          'name': 'Goa', 'target_amount': 100000.0,
          'current_amount': 8000.0, 'current_amount_minor': 800000,
          'color': '000000', 'icon': 'x', 'created_at': now.toIso8601String(),
        });
        expect(await chart(), expected);
        await db.delete('savings_goal', where: 'id = ?', whereArgs: [goal]);
        expect(await chart(), expected);
      });
    });

    test('#66 no score when there is nothing to score', () async {
      expect(await container.read(analyticsProvider.notifier).loadHealthScore(), isNull);
      expect(container.read(analyticsProvider).hasData, isTrue);
    });

    test('#66 unavailable analytics give no score anywhere, including after a good load', () async {
      await dao.insertTransaction(entry(80000, cat: salary, type: 'income'));
      final analytics = container.read(analyticsProvider.notifier);
      expect(await analytics.loadHealthScore(), isNotNull);
      container.listen(derivedAnalyticsProvider, (_, __) {});
      await eventually(() => !container.read(categoriesProvider).isLoading, 'categories loaded');
      await Future<void>.delayed(const Duration(milliseconds: 500));

      await db.execute('ALTER TABLE transaction_log RENAME TO transaction_log_gone');
      analytics.refreshAnalytics();
      await eventually(() => container.read(analyticsProvider).errorMessage != null, 'error flag');
      // The last load succeeded, so its number is still in state; it must not be shown.
      expect(container.read(analyticsProvider).hasData, isTrue);
      expect(container.read(analyticsProvider).displayedHealthScore, isNull);
      expect(container.read(derivedAnalyticsProvider).healthScore, isNull);
      final score = await analytics.loadHealthScore();
      expect(score, isNull);

      final plan = ExecutionPlan(
        intent: 'search', responseType: 'financial_review',
        requiredTools: const [], requiredStrategies: const [],
        needsForecast: false, needsDecision: false, needsCoaching: true, confidence: 1,
      );
      var context = await ScoreEngine(healthScore: score)
          .execute(FinancialContext.initial('health', plan, RetrievedData.empty()));
      expect(context.scores.overallScore, isNull);
      context = await CoachingEngine().execute(context);
      expect(context.coaching.summary, isNot(contains('Health Score is')));
      expect(context.coaching.summary, isNot(contains('/100')));
      final cards = UIAdapter.adapt(context)
          .where((c) => c.type == UiComponentType.healthScore);
      for (final card in cards) {
        expect(card.data['overallScore'], isNull);
      }
    });

    test('#66 every screen shows the FinancialHealthCalculator score', () async {
      await dao.insertTransaction(entry(80000, cat: salary, type: 'income'));
      await dao.insertTransaction(entry(30000));
      final analytics = container.read(analyticsProvider.notifier);
      final score = await analytics.loadHealthScore();
      expect(score, isNotNull);
      // Dashboard.
      expect(container.read(analyticsProvider).healthScore, score);
      // Trend analytics.
      expect(container.read(derivedAnalyticsProvider).healthScore, score);
      // Assistant.
      final fetched = RetrievedData.empty();
      final context = await ScoreEngine(healthScore: score).execute(FinancialContext.initial(
        'health',
        ExecutionPlan(
          intent: 'search', responseType: 'financial_review',
          requiredTools: const [], requiredStrategies: const [],
          needsForecast: false, needsDecision: false, needsCoaching: false, confidence: 1,
        ),
        fetched,
      ));
      expect(context.scores.overallScore, score);
      // Reading the trend values started provider loads; let them finish before teardown.
      await eventually(() => !container.read(categoriesProvider).isLoading, 'categories loaded');
      await Future<void>.delayed(const Duration(milliseconds: 500));
    });

    test('#20 #68 trend analytics uses this month, whatever month the Money Map shows', () async {
      await budget(food, 3100000);
      await dao.insertTransaction(entry(1234.56));
      await dao.insertTransaction(entry(99999, budget: false));
      final ledger = container.read(transactionsProvider.notifier);
      await ledger.loadTransactions();
      final budgets = container.read(budgetsProvider.notifier);
      await budgets.loadBudgetsForMonth('2001-01');
      container.listen(derivedAnalyticsProvider, (_, __) {});
      await eventually(
          () => container.read(currentMonthBudgetsProvider).valueOrNull?.budgets.length == 1,
          'current month budgets');

      final expected = DailySpendingCalculator.calculate(
        year: now.year, month: now.month, monthlyBudgetMinor: 3100000,
        transactions: container.read(transactionsProvider).transactions,
      ).safeTodayMinor!;
      expect(container.read(budgetsProvider).selectedMonth, '2001-01');
      // An overspent day shows as negative, as on the Money Map (MISS-3).
      expect(container.read(derivedAnalyticsProvider).safeToSpendToday, expected / 100);
    });

    test('MISS-3 an overspent day shows how far over it is; with no limit it stays 0', () async {
      // Rs 1,50,000 spent today against a Rs 31,000 month: well past any day's allowance.
      await dao.insertTransaction(entry(150000, date: DateTime(now.year, now.month, now.day)));
      await container.read(transactionsProvider.notifier).loadTransactions();
      container.listen(derivedAnalyticsProvider, (_, __) {});
      await eventually(() => container.read(currentMonthBudgetsProvider).hasValue, 'no budgets loaded');
      expect(container.read(derivedAnalyticsProvider).safeToSpendToday, 0, reason: 'no limit set');
      expect(container.read(derivedAnalyticsProvider).hasSpendingLimit, isFalse);

      await budget(food, 3100000);
      container.invalidate(currentMonthBudgetsProvider);
      await eventually(
          () => container.read(currentMonthBudgetsProvider).valueOrNull?.limitMinor == 3100000,
          'current month budget');
      final expected = DailySpendingCalculator.calculate(
        year: now.year, month: now.month, monthlyBudgetMinor: 3100000,
        transactions: container.read(transactionsProvider).transactions,
      ).safeTodayMinor!;
      expect(expected, lessThan(0));
      expect(container.read(derivedAnalyticsProvider).safeToSpendToday, expected / 100);
      await eventually(() => !container.read(categoriesProvider).isLoading, 'categories loaded');
      await Future<void>.delayed(const Duration(milliseconds: 500));
    });

    test('MISS-3 Safe to Spend Today counts spending dated later this month, as the Money Map does', () async {
      // Rs 32,000 rent dated the last day of the month leaves a Rs 31,000 month Rs 1,000 over,
      // whatever today's own allowance is.
      final lastDay = DateTime(now.year, now.month + 1, 0);
      await dao.insertTransaction(entry(32000, date: lastDay, note: 'UAT_rent'));
      await container.read(transactionsProvider.notifier).loadTransactions();
      await budget(food, 3100000);
      container.listen(derivedAnalyticsProvider, (_, __) {});
      await eventually(
          () => container.read(currentMonthBudgetsProvider).valueOrNull?.limitMinor == 3100000,
          'current month budget');
      final summary = DailySpendingCalculator.calculate(
        year: now.year, month: now.month, monthlyBudgetMinor: 3100000,
        transactions: container.read(transactionsProvider).transactions,
      );
      expect(summary.safeTodayMinor, -100000);
      expect(container.read(derivedAnalyticsProvider).safeToSpendToday, -1000.0);
      // On the last day the rent is today's own spending, so nothing later caps it.
      expect(container.read(derivedAnalyticsProvider).safeToSpendCapped, now.day != lastDay.day);
      await eventually(() => !container.read(categoriesProvider).isLoading, 'categories loaded');
      await Future<void>.delayed(const Duration(milliseconds: 500));
    });

    test('#68 with only a plan, the limit is this month\'s plan share on any selected month', () async {
      await db.insert('planning_meta', {
        'month': month,
        'estimated_income': 62000.0,
        'estimated_income_minor': 6200000,
        'strategy': 'custom',
        'needs_pct': 30.0,
        'wants_pct': 20.0,
        'savings_pct': 50.0,
        'investments_pct': 0.0,
        'emergency_pct': 0.0,
        'is_completed': 1,
        'updated_at': now.toIso8601String(),
      });
      await container.read(budgetsProvider.notifier).loadBudgetsForMonth('2001-01');
      container.listen(derivedAnalyticsProvider, (_, __) {});
      await eventually(
          () => container.read(currentMonthBudgetsProvider).valueOrNull?.limitMinor == 3100000,
          'plan share');

      final expected = DailySpendingCalculator.calculate(
        year: now.year, month: now.month, monthlyBudgetMinor: 3100000,
        transactions: container.read(transactionsProvider).transactions,
      ).safeTodayMinor!;
      expect(container.read(derivedAnalyticsProvider).safeToSpendToday, expected / 100);
    });

    test('#67 the forecast does not move with spending in the unfinished month', () async {
      for (var back = 1; back <= 4; back++) {
        await dao.insertTransaction(
            entry(10000.0 + back, date: DateTime(now.year, now.month - back, 10)));
      }
      final notifier = container.read(analyticsProvider.notifier);
      AnalyticsState state() => container.read(analyticsProvider);
      await eventually(() => state().hasData, 'first load');
      final before = state().aiForecast!;

      await dao.insertTransaction(entry(500000));
      notifier.refreshAnalytics();
      await eventually(() => state().monthlyExpenses == 500000, 'reload with current month');
      expect(state().aiForecast!.predictedExpense, before.predictedExpense);
      expect(state().aiForecast!.categoryForecasts, before.categoryForecasts);
    });

    test('#64 a report for a past month flags that month, in the report currency', () async {
      // 12 Wednesdays ending 17 Jan 2024: the report only sees history up to its month end.
      final rows = <Transaction>[
        for (var week = 0; week < 12; week++)
          entry(week == 9 ? 9000 : 100, id: week + 1,
              date: DateTime(2023, 11, 1 + 7 * week)),
      ];
      final report = await MonthlyReportGenerator.generateReportForMonth('2024-01', rows, 'INR');
      expect(report.anomalies.map((a) => a.amount), [9000]);
      expect(report.anomalies.single.contextReason, contains('₹'));
    });

    test('#29 a failed load is flagged and never published as data', () async {
      await db.execute('DROP TABLE transaction_log');
      container.read(analyticsProvider);
      await eventually(() => container.read(analyticsProvider).errorMessage != null, 'error flag');
      expect(container.read(analyticsProvider).hasData, isFalse);
      expect(container.read(analyticsProvider).isLoading, isFalse);
    });

    test('#30 a rise needs a real increase and low savings needs a low rate', () {
      List<String> titles(Map<String, double> forecasts, double? rate) =>
          AiAnalyst.generateRecommendations([], forecasts, rate, 'INR',
              lastMonthByCategory: {'Food': 8000}).map((r) => r.title).toList();
      expect(titles({'Food': 8000}, 40), isEmpty);
      expect(titles({'Food': 7000}, 30), isEmpty);
      expect(titles({'Food': 9500}, 40), ['Upcoming Food Trend']);
      expect(titles({'Unknown': 9500}, 40), isEmpty);
      expect(titles({}, 12), ['Boost Savings Rate']);
      expect(titles({}, null), isEmpty);
    });

    test('#64 anomalies can be found in a past month', () {
      var id = 0;
      final history = [
        for (var week = 0; week < 12; week++)
          entry(week == 2 ? 9000 : 100, id: ++id,
              date: DateTime(2024, 1, 3).add(Duration(days: 7 * week))),
      ];
      expect(AiAnalyst.detectAnomalies(history, {}, 'INR'), isEmpty);
      final found = AiAnalyst.detectAnomalies(history, {}, 'INR', DateTime(2024, 1, 1));
      expect(found.map((a) => a.amount), [9000]);
    });

    test('#67 completed months are ordered, include gaps and exclude the running month', () {
      expect(
        AiAnalyst.completedMonths(['2026-12', '2026-10', '2026-07', '2026-10'], '2026-12'),
        ['2026-07', '2026-08', '2026-09', '2026-10', '2026-11'],
      );
      expect(AiAnalyst.completedMonths(['2026-12'], '2026-12'), isEmpty);
    });

    test('#67 no trend is reported from a single month', () {
      final one = AiAnalyst.calculateForecast(
          [MonthlyComparison(month: 'Nov', income: 0, expense: 42000)], {});
      expect(one.trendDirection, 'stable');
      expect(one.changePercentage, 0);
    });

    test('#68 the daily figure on the last day is what is left of the month', () {
      final summary = DailySpendingCalculator.calculate(
        year: 2026, month: 12, monthlyBudgetMinor: 3100000,
        transactions: [entry(30000, date: DateTime(2026, 12, 5))],
        referenceDate: DateTime(2026, 12, 31),
      );
      expect(summary.today!.remainingMinor, 100000);
    });
  });

  test('AN-08 a saved budget or a renamed category refreshes the health score and the Dashboard', () async {
    final c = ProviderContainer(overrides: [analyticsProvider.overrideWith((ref) => _CountingAnalytics(ref))]);
    addTearDown(c.dispose);
    final analytics = c.read(analyticsProvider.notifier) as _CountingAnalytics;
    c.listen(budgetsProvider, (_, __) {});
    c.listen(categoriesProvider, (_, __) {});
    await eventually(
        () => [
              c.read(accountsProvider).isLoading, c.read(transactionsProvider).isLoading,
              c.read(debtsProvider).isLoading, c.read(savingsGoalsProvider).isLoading,
              c.read(budgetsProvider).isLoading, c.read(categoriesProvider).isLoading,
            ].every((loading) => !loading),
        'everything loaded');
    await Future<void>.delayed(const Duration(milliseconds: 100));
    final before = analytics.refreshes;

    expect(await c.read(budgetsProvider.notifier).setBudget(food, 5000), isTrue);
    expect(analytics.refreshes, before + 1, reason: 'budget compliance is part of the score');
    final named = c.read(categoriesProvider).categories.firstWhere((x) => x.id == food);
    expect(await c.read(categoriesProvider.notifier).updateCategory(named.copyWith(name: 'UAT_Dining')), isTrue);
    expect(analytics.refreshes, before + 2, reason: 'the pie shows the new name');
  });
}

/// Counts the refreshes asked of the Dashboard and health score figures.
class _CountingAnalytics extends AnalyticsNotifier {
  _CountingAnalytics(super.ref);

  int refreshes = 0;

  @override
  void refreshAnalytics() => refreshes++;
}
