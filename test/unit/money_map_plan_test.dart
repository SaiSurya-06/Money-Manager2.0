import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/core/analytics/financial_snapshot_builder.dart';
import 'package:money_manager/core/analytics/money_intelligence_engine.dart';
import 'package:money_manager/core/database/daos/budget_dao.dart';
import 'package:money_manager/core/database/daos/transaction_dao.dart';
import 'package:money_manager/core/database/database.dart';
import 'package:money_manager/models/category.dart';
import 'package:money_manager/models/transaction.dart';
import 'package:money_manager/pages/more/budget_blueprint_page.dart';
import 'package:money_manager/providers/budgets_provider.dart';
import 'package:money_manager/providers/categories_provider.dart';
import 'package:money_manager/providers/monthly_budget_summary_provider.dart';
import 'package:money_manager/providers/planning_state_provider.dart';
import 'package:money_manager/providers/transactions_provider.dart';
import 'package:sqflite/sqflite.dart' as sqf show Transaction;
import 'package:sqflite_common_ffi/sqflite_ffi.dart' hide Transaction;

import '../widget/ledger_widget_support.dart' show TestTransactions;

/// Money Map plan, budgets and blueprint (audit v2 rows 2, 28-34, 67, 68, 98).
/// Disposable INR data on an in-memory database; amounts are checked in paise.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Database db;
  late ProviderContainer container;
  late int food, rent, savings, bank;
  // Wednesday 18 March 2026: the week runs Monday 16th to Sunday 22nd.
  var clock = DateTime(2026, 3, 18, 10);
  const month = '2026-03';
  final dao = TransactionDao();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  Future<int> category(String name, String type) => db.insert('category', {
        'name': name, 'icon': 'x', 'color': '000000', 'type': type,
        'is_default': 0, 'is_system': 0,
      });

  setUp(() async {
    clock = DateTime(2026, 3, 18, 10);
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
    rent = await category('Rent', 'expense');
    savings = await category('Emergency Savings', 'expense');
    bank = await db.insert('account', {
      'name': 'Bank', 'type': 'Bank', 'balance': 50000.0, 'balance_minor': 5000000,
      'initial_balance': 50000.0, 'initial_balance_minor': 5000000,
      'icon': 'x', 'color': '000000', 'created_at': '2026-01-01',
    });
    container = ProviderContainer(
        overrides: [budgetsClockProvider.overrideWithValue(() => clock)]);
  });

  tearDown(() async {
    container.dispose();
    // Let notifier loads that are still in flight finish before the db closes.
    await Future<void>.delayed(const Duration(milliseconds: 100));
    await db.close();
  });

  Transaction entry(double amount, DateTime date, {int? cat}) => Transaction(
        accountId: bank, categoryId: cat ?? food, title: 'UAT', amount: amount, type: 'expense',
        date: date, recurrence: 'none', isPrivate: false, createdAt: DateTime(2026, 1, 1),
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

  Future<void> budget(int cat, int minor, {String? group, String recurrence = 'monthly'}) =>
      BudgetDao.upsert(db,
          categoryId: cat, month: month, limitMinor: minor, groupName: group, recurrence: recurrence);

  Future<void> savedPlan() => db.insert('planning_meta', {
        'month': month, 'estimated_income': 80000.0, 'estimated_income_minor': 8000000,
        'strategy': '50/30/20', 'needs_pct': 50, 'wants_pct': 30, 'savings_pct': 20,
        'investments_pct': 0, 'emergency_pct': 0, 'updated_at': clock.toIso8601String(),
      });

  group('#2 a closed month is analysed as of its last day', () {
    test('the analysis date follows the month, not today', () {
      final now = DateTime(2026, 3, 2);
      expect(FinancialSnapshotBuilder.analysisDate('2026-02', now), DateTime(2026, 2, 28));
      expect(FinancialSnapshotBuilder.analysisDate('2024-02', now), DateTime(2024, 2, 29));
      expect(FinancialSnapshotBuilder.analysisDate('2026-03', now), now);
      expect(FinancialSnapshotBuilder.analysisDate('2026-05', now), DateTime(2026, 5, 1));
    });

    Future<void> februarySpending() async {
      await BudgetDao.upsert(db, categoryId: food, month: '2026-02', limitMinor: 3000000);
      for (final day in [3, 10, 17, 24]) {
        await dao.insertTransaction(entry(7750, DateTime(2026, 2, day)));
      }
    }

    test('early in March, February shows its real daily average and no month-end warning', () async {
      await februarySpending();
      clock = DateTime(2026, 3, 2, 9);
      final snapshot =
          await FinancialSnapshotBuilder(clock: () => clock).build('2026-02');
      expect(snapshot.isClosedMonth, isTrue);
      expect(snapshot.selectedDate, DateTime(2026, 2, 28));

      MoneyIntelligenceOrchestrator.instance.invalidateCache();
      final report = await MoneyIntelligenceOrchestrator.instance.orchestrate(snapshot);
      // 31,000 spent over the 28 days of February, not over today's day number 2.
      expect(report.velocity.dailyBurnRate, closeTo(31000 / 28, 0.001));
      expect(report.insights.where((i) => i.title.contains('Drift Warning')), isEmpty);
    });

    test('the current month still gets its forecast and warning', () async {
      await budget(food, 3000000);
      for (final day in [3, 10, 17]) {
        await dao.insertTransaction(entry(10500, DateTime(2026, 3, day)));
      }
      final snapshot =
          await FinancialSnapshotBuilder(clock: () => clock).build(month);
      expect(snapshot.isClosedMonth, isFalse);
      expect(snapshot.selectedDate, clock);

      MoneyIntelligenceOrchestrator.instance.invalidateCache();
      final report = await MoneyIntelligenceOrchestrator.instance.orchestrate(snapshot);
      expect(report.insights.where((i) => i.title.contains('Drift Warning')), isNotEmpty);
    });
  });

  group('#28 #33 the plan follows category ids and stages its category changes', () {
    test('#28 a category renamed in Categories keeps one budget and one plan row', () async {
      await savedPlan();
      await budget(food, 800000);
      final notifier = container.read(planningStateProvider.notifier);
      await notifier.loadPlanningMeta();
      expect(container.read(planningStateProvider).categoryBudgets, {'Food': 8000.0});
      await container.read(categoriesProvider.notifier).loadCategories();

      await container.read(categoriesProvider.notifier).updateCategory(Category(
          id: food, name: 'Groceries', icon: 'x', color: '000000', isDefault: false, type: 'expense'));
      await eventually(
          () => container.read(planningStateProvider).categoryBudgets.containsKey('Groceries'),
          'the plan row follows the rename');
      expect(container.read(planningStateProvider).categoryBudgets, {'Groceries': 8000.0});

      notifier.updateCategoryBudget('Groceries', 9000);
      expect(await notifier.commitPlanToDatabase(), isTrue);
      expect(await limits(), {food: 900000});
      final names = (await db.query('category', where: 'type = ?', whereArgs: ['expense']))
          .map((r) => r['name']);
      expect(names.where((n) => n == 'Groceries' || n == 'Food'), ['Groceries']);
    });

    test('#28 a plan that still holds the old name saves to the same category', () async {
      await savedPlan();
      await budget(food, 800000);
      final notifier = container.read(planningStateProvider.notifier);
      await notifier.loadPlanningMeta();
      // Renamed behind the plan's back, as a sync or another screen would.
      await db.update('category', {'name': 'Groceries'}, where: 'id = ?', whereArgs: [food]);

      notifier.updateCategoryBudget('Food', 9500);
      expect(await notifier.commitPlanToDatabase(), isTrue);
      expect(await limits(), {food: 950000});
      expect(await db.query('category', where: "name = 'Food'"), isEmpty);
    });

    test('#33 a rename chosen in the plan is stored only when the plan is saved', () async {
      final notifier = container.read(planningStateProvider.notifier);
      await notifier.loadPlanningMeta();
      await container.read(categoriesProvider.notifier).loadCategories();
      notifier.updateSalary(80000);
      notifier.renameCategoryBudget('Rent', 'Home rent');
      notifier.updateCategoryBudget('Pet care', 1500);

      Future<List<Object?>> names() async => (await db.query('category',
              where: "name != 'Total Budget'", orderBy: 'id'))
          .map((r) => r['name'])
          .toList();
      expect(await names(), ['Food', 'Rent', 'Emergency Savings']);
      expect(container.read(planningStateProvider).pendingRenames, {rent: 'Home rent'});

      // Cancelling drops the staged changes and the categories stay as they were.
      notifier.resetPlan();
      expect(container.read(planningStateProvider).pendingRenames, isEmpty);
      expect(await names(), ['Food', 'Rent', 'Emergency Savings']);

      notifier.updateSalary(80000);
      notifier.renameCategoryBudget('Rent', 'Home rent');
      notifier.updateCategoryBudget('Pet care', 1500);
      expect(await notifier.commitPlanToDatabase(), isTrue);
      expect(await names(), ['Food', 'Home rent', 'Emergency Savings', 'Pet care']);
      expect((await limits()).length, 1);
    });

    test('#33 a rename to a name another category uses stores nothing', () async {
      final notifier = container.read(planningStateProvider.notifier);
      await notifier.loadPlanningMeta();
      await container.read(categoriesProvider.notifier).loadCategories();
      notifier.updateSalary(80000);
      notifier.renameCategoryBudget('Rent', 'Food');
      expect(await notifier.commitPlanToDatabase(), isFalse);
      final state = container.read(planningStateProvider);
      expect(state.saveError, contains('Food'));
      expect(state.pendingRenames, {rent: 'Food'}, reason: 'the entry stays for the user to fix');
      expect(await db.query('planning_meta'), isEmpty);
      expect((await db.query('category', where: 'id = ?', whereArgs: [rent])).single['name'], 'Rent');
    });

    test('#33 the plan lists only categories a limit makes sense for', () {
      Category cat(String name, String type, {bool system = false, bool archived = false}) =>
          Category(
              id: 1, name: name, icon: 'x', color: '0', isDefault: false,
              type: type, isSystem: system, isArchived: archived);
      expect(isPlannableCategory(cat('Food', 'expense')), isTrue);
      expect(isPlannableCategory(cat('Misc', 'both')), isTrue);
      expect(isPlannableCategory(cat('Salary', 'income')), isFalse);
      expect(isPlannableCategory(cat('Asha', 'person')), isFalse);
      expect(isPlannableCategory(cat('Transfer', 'transfer')), isFalse);
      expect(isPlannableCategory(cat('Credit Card Payment', 'expense')), isFalse);
      expect(isPlannableCategory(cat('Total Budget', 'expense', system: true)), isFalse);
      expect(isPlannableCategory(cat('Old', 'expense', archived: true)), isFalse);
    });
  });

  group('#29 a failed save keeps the form', () {
    test('the error is a save error, not a load error, and the entries stay', () async {
      final notifier = container.read(planningStateProvider.notifier);
      await notifier.loadPlanningMeta();
      notifier.updateSalary(80000);
      notifier.updateCategoryBudget('Food', 8000);
      await db.execute('''CREATE TRIGGER fail_meta BEFORE INSERT ON planning_meta
        BEGIN SELECT RAISE(ABORT, 'disk'); END''');

      expect(await notifier.commitPlanToDatabase(), isFalse);
      final state = container.read(planningStateProvider);
      expect(state.errorMessage, isNull, reason: 'a load error would replace the screen');
      expect(state.saveError, isNotNull);
      expect(state.saveError, isNot(contains('disk')), reason: 'plain words, detail in the log');
      expect(state.isSaving, isFalse);
      expect(state.salary, 80000);
      expect(state.categoryBudgets, {'Food': 8000.0});
    });
  });

  group('#30 any split that adds up can be saved', () {
    PlanningState split(List<double> shares) => PlanningState(
        selectedMonth: month,
        needsPct: shares[0],
        wantsPct: shares[1],
        savingsPct: shares[2],
        investmentsPct: shares.length > 3 ? shares[3] : 0,
        emergencyPct: shares.length > 4 ? shares[4] : 0);

    test('three equal shares of 33.33% are complete', () {
      expect(split([33.33, 33.33, 33.33]).splitIsComplete, isTrue);
    });

    test('other equal shares are complete; near misses are not', () {
      expect(split([16.67, 16.67, 16.67, 16.67, 16.67]).splitIsComplete, isFalse,
          reason: 'five shares of 16.67 are not the nearest hundredth to a fifth');
      expect(split([20, 20, 20, 20, 20]).splitIsComplete, isTrue);
      expect(split([100 / 3, 100 / 3, 100 / 3]).splitIsComplete, isTrue, reason: 'exact thirds from typed amounts');
      expect(split([33.33, 33.33, 33.0]).splitIsComplete, isFalse);
      expect(split([50, 30, 19.99]).splitIsComplete, isFalse);
      expect(split([50, 50, 0]).splitIsComplete, isTrue);
      expect(split([33.33, 33.33, 33.34]).splitIsComplete, isTrue);
    });
  });

  group('#31 Safe to Spend counts spending categories only', () {
    Future<int> safeToSpend() async {
      final budgets = container.read(budgetsProvider.notifier);
      await budgets.loadBudgetsForCurrentMonth();
      await container.read(planningStateProvider.notifier).loadPlanningMeta();
      await eventually(() {
        final b = container.read(budgetsProvider);
        final p = container.read(planningStateProvider);
        return b.hasData && !b.isLoading && !p.isLoading;
      }, 'loaded');
      return container.read(monthlyBudgetSummaryProvider(null)).totalBudgetMinor;
    }

    test('savings and investment budgets are left out', () async {
      await budget(food, 800000, group: 'Wants');
      await budget(rent, 1500000, group: 'Needs');
      await budget(savings, 2000000, group: 'Savings');
      expect(await safeToSpend(), 2300000);
    });

    test('with a plan the figure does not jump when one category budget is saved', () async {
      await savedPlan();
      final before = await safeToSpend();
      expect(before, 6400000, reason: 'Needs and Wants share of 80,000');
      await budget(food, 800000, group: 'Wants');
      expect(await safeToSpend(), before);
    });
  });

  group('#32 Reset Plan', () {
    test('removes the plan and every budget of the month, and only that month', () async {
      await savedPlan();
      await budget(food, 800000);
      await budget(rent, 1500000);
      await BudgetDao.upsert(db, categoryId: food, month: '2026-04', limitMinor: 100);
      final notifier = container.read(planningStateProvider.notifier);
      await notifier.loadPlanningMeta();
      expect(container.read(planningStateProvider).isCompleted, isTrue);

      expect(await notifier.resetPlanForMonth(), isTrue);
      expect(await limits(), isEmpty);
      expect(await db.query('planning_meta'), isEmpty);
      expect((await db.query('budget')).single['month'], '2026-04');
      final state = container.read(planningStateProvider);
      expect(state.isCompleted, isFalse);
      expect(state.categoryBudgets, isEmpty);
    });

    test('a failed reset changes nothing and says so', () async {
      await savedPlan();
      await budget(food, 800000);
      final notifier = container.read(planningStateProvider.notifier);
      await notifier.loadPlanningMeta();
      await db.execute('''CREATE TRIGGER fail_reset BEFORE DELETE ON planning_meta
        BEGIN SELECT RAISE(ABORT, 'disk'); END''');
      expect(await notifier.resetPlanForMonth(), isFalse);
      expect(await limits(), {food: 800000});
      expect(container.read(planningStateProvider).saveError, isNotNull);
      expect(container.read(planningStateProvider).isCompleted, isTrue);
    });
  });

  group('#34 reloads keep what is on screen and cost the same queries', () {
    test('a reload of the same month keeps the figures and never shows the spinner', () async {
      await budget(food, 800000);
      await dao.insertTransaction(entry(250, DateTime(2026, 3, 5)));
      final budgets = container.read(budgetsProvider.notifier);
      await budgets.loadBudgetsForCurrentMonth();
      await eventually(() => !container.read(budgetsProvider).isLoading, 'the budget load settles');
      expect(container.read(budgetsProvider).showsSpinner, isFalse);
      expect(container.read(budgetsProvider).categorySpendings[food], 250.0);

      final states = <BudgetsState>[];
      container.listen(budgetsProvider, (_, next) => states.add(next));
      await budgets.loadBudgetsForCurrentMonth();
      expect(states, isNotEmpty);
      for (final s in states) {
        expect(s.showsSpinner, isFalse, reason: 'reloading keeps the previous data');
        expect(s.budgets, hasLength(1));
        expect(s.categorySpendings[food], 250.0);
      }
    });

    Future<int> queriesPerReload(int budgetCount, String recurrence) async {
      await db.delete('budget');
      final cats = [food, rent, savings];
      for (var i = 0; i < budgetCount; i++) {
        final id = i < cats.length ? cats[i] : await category('Extra $i', 'expense');
        await budget(id, 100000, recurrence: recurrence);
      }
      // A ledger that never reloads, so only the budget loads are counted.
      final counted = ProviderContainer(overrides: [
        budgetsClockProvider.overrideWithValue(() => clock),
        transactionsProvider.overrideWith((ref) => TestTransactions(ref, const [])),
      ]);
      final counting = _CountingDatabase(db);
      AppDatabase.setMockDatabase(counting);
      try {
        final notifier = counted.read(budgetsProvider.notifier);
        await notifier.loadBudgetsForCurrentMonth(); // settles the startup load
        counting.queries = 0;
        await notifier.loadBudgetsForCurrentMonth();
        return counting.queries;
      } finally {
        AppDatabase.setMockDatabase(db);
        counted.dispose();
      }
    }

    test('one query per budget is gone: the count does not grow with the budgets', () async {
      final one = await queriesPerReload(1, 'monthly');
      final eight = await queriesPerReload(8, 'monthly');
      expect(eight, one);
      final weeklyOne = await queriesPerReload(1, 'weekly');
      final weeklyEight = await queriesPerReload(8, 'weekly');
      expect(weeklyEight, weeklyOne);
    });
  });

  group('#98 weekly and bi-weekly budgets measure their own period', () {
    test('the period windows', () {
      expect(BudgetsNotifier.periodWindow('weekly', DateTime(2026, 3, 18, 23, 59)),
          ['2026-03-16', '2026-03-23']);
      expect(BudgetsNotifier.periodWindow('weekly', DateTime(2026, 3, 16)),
          ['2026-03-16', '2026-03-23']);
      expect(BudgetsNotifier.periodWindow('weekly', DateTime(2026, 3, 22)),
          ['2026-03-16', '2026-03-23']);
      expect(BudgetsNotifier.periodWindow('bi-weekly', DateTime(2026, 3, 18)),
          ['2026-03-05', '2026-03-19']);
      expect(BudgetsNotifier.periodWindow('monthly', DateTime(2026, 3, 18)), isNull);
    });

    test('spent has an upper bound: later weeks and days do not count early', () async {
      await budget(food, 100000, recurrence: 'weekly');
      await budget(rent, 1000000, recurrence: 'bi-weekly');
      for (final (day, amount) in [(15, 100.0), (16, 200.0), (18, 300.0), (20, 400.0), (23, 500.0)]) {
        await dao.insertTransaction(entry(amount, DateTime(2026, 3, day)));
      }
      for (final (day, amount) in [(4, 1000.0), (5, 2000.0), (18, 3000.0), (19, 4000.0), (25, 5000.0)]) {
        await dao.insertTransaction(entry(amount, DateTime(2026, 3, day), cat: rent));
      }
      await container.read(budgetsProvider.notifier).loadBudgetsForCurrentMonth();
      await eventually(() => !container.read(budgetsProvider).isLoading, 'the budget load settles');
      final spent = container.read(budgetsProvider).categorySpendings;
      expect(spent[food], 900.0, reason: 'Monday 16th to Sunday 22nd');
      expect(spent[rent], 5000.0, reason: '5th to 18th, not tomorrow or later');
    });

    test('a closed month shows the average per period', () async {
      await BudgetDao.upsert(db,
          categoryId: food, month: '2026-02', limitMinor: 100000, recurrence: 'weekly');
      await dao.insertTransaction(entry(433, DateTime(2026, 2, 10)));
      final budgets = container.read(budgetsProvider.notifier);
      budgets.selectMonth('2026-02');
      await eventually(() {
        final state = container.read(budgetsProvider);
        return state.hasData && !state.isLoading && state.selectedMonth == '2026-02';
      }, 'February loaded');
      expect(container.read(budgetsProvider).categorySpendings[food], closeTo(100.0, 0.001));
    });

    test('threshold alerts use the budget period and whole paise', () {
      int? crossed(int before, int after, int limit) => BudgetsNotifier.thresholdCrossed(
          previousSpentMinor: before, currentSpentMinor: after, limitMinor: limit);
      expect(crossed(7900, 8000, 10000), 80);
      expect(crossed(7000, 7999, 10000), isNull);
      expect(crossed(9000, 10000, 10000), 100);
      expect(crossed(5000, 12000, 10000), 100, reason: 'one alert for a jump over both lines');
      expect(crossed(10000, 10500, 10000), isNull, reason: 'already over');
      expect(crossed(0, 500, 0), isNull, reason: 'no limit, no alert and no division by zero');
    });

    test('a weekly budget alerts on this week, not on the whole month', () async {
      await budget(food, 100000, recurrence: 'weekly'); // 1,000 a week
      await dao.insertTransaction(entry(900, DateTime(2026, 3, 2))); // an earlier week
      await dao.insertTransaction(entry(700, DateTime(2026, 3, 16)));
      final id = await dao.insertTransaction(entry(150, DateTime(2026, 3, 18)));
      expect(id, isNotNull);
      // 850 this week is 85%: the 80% line. Judged on the month (1,750) it would be 100%.
      final alert = await BudgetsNotifier.budgetAlertFor(
          categoryId: food, txAmount: 150, txDate: DateTime(2026, 3, 18));
      expect(alert?.percent, 80);
      expect(alert?.categoryName, 'Food');
    });
  });

  group('#67 #68 blueprint', () {
    test('#67 Needs and Wants come from the stored group, not from the name', () async {
      await budget(food, 100000, group: 'Needs');
      await budget(rent, 100000, group: 'Wants');
      await budget(savings, 100000, group: 'Savings');
      await BudgetDao.upsert(db, categoryId: rent, month: '2026-01', limitMinor: 1, groupName: 'Needs');
      final stored = await blueprintStoredGroups(db);
      expect(stored, {food: 'Needs', rent: 'Wants', savings: 'Savings'},
          reason: 'the latest month wins');
      final unknown = await category('Gym', 'expense');
      expect(blueprintGroups([food, rent, savings, unknown], stored),
          {food: 'needs', rent: 'wants', savings: 'savings', unknown: 'wants'});
    });

    test('#68 the targets shown are the targets of the strategy and income entered', () {
      var t = blueprintTargets('50/30/20 Rule', 100000);
      expect((t.needs, t.wants, t.savings), (50000.0, 30000.0, 20000.0));
      t = blueprintTargets('70/20/10 Rule', 100000);
      expect((t.needs, t.wants, t.savings), (70000.0, 10000.0, 20000.0));
      t = blueprintTargets('Custom Strategy', 40000,
          customNeedsPct: 25, customWantsPct: 25, customSavingsPct: 50);
      expect((t.needs, t.wants, t.savings), (10000.0, 10000.0, 20000.0));
      t = blueprintTargets('50/30/20 Rule', 0);
      expect((t.needs, t.wants, t.savings), (0.0, 0.0, 0.0));
    });

    test('#67 applying stores the limits and the group together', () async {
      final notifier = container.read(budgetsProvider.notifier);
      final saved = await notifier.setBudgets({food: 300000, rent: 700000},
          month: month, groups: {food: 'Wants', rent: 'Needs'});
      expect(saved, isTrue);
      final groups = {for (final b in await BudgetDao().getBudgetsForMonth(month)) b.categoryId: b.groupName};
      expect(groups, {food: 'Wants', rent: 'Needs'});
      expect(await limits(), {food: 300000, rent: 700000});
    });
  });
}

/// Counts the reads a screen load issues. Everything else goes straight through.
class _CountingDatabase implements Database {
  _CountingDatabase(this._inner);

  final Database _inner;
  int queries = 0;

  @override
  bool get isOpen => _inner.isOpen;

  @override
  Future<List<Map<String, Object?>>> rawQuery(String sql, [List<Object?>? arguments]) {
    queries++;
    return _inner.rawQuery(sql, arguments);
  }

  @override
  Future<List<Map<String, Object?>>> query(
    String table, {
    bool? distinct,
    List<String>? columns,
    String? where,
    List<Object?>? whereArgs,
    String? groupBy,
    String? having,
    String? orderBy,
    int? limit,
    int? offset,
  }) {
    queries++;
    return _inner.query(table,
        distinct: distinct,
        columns: columns,
        where: where,
        whereArgs: whereArgs,
        groupBy: groupBy,
        having: having,
        orderBy: orderBy,
        limit: limit,
        offset: offset);
  }

  @override
  Future<T> transaction<T>(Future<T> Function(sqf.Transaction txn) action, {bool? exclusive}) =>
      _inner.transaction(action, exclusive: exclusive);

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName} is not used by a budget load');
}
