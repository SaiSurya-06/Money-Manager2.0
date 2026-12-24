import 'package:flutter/material.dart' show DateTimeRange;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/core/analytics/analyzers/budget_analyzer.dart';
import 'package:money_manager/core/analytics/analyzers/cash_flow_predictor.dart';
import 'package:money_manager/core/analytics/analyzers/expense_analyzer.dart';
import 'package:money_manager/core/analytics/analyzers/forecast_service.dart';
import 'package:money_manager/core/analytics/analyzers/income_analyzer.dart';
import 'package:money_manager/core/analytics/analyzers/stability_analyzer.dart';
import 'package:money_manager/core/analytics/capability.dart';
import 'package:money_manager/core/analytics/financial_engine.dart';
import 'package:money_manager/core/analytics/financial_snapshot.dart';
import 'package:money_manager/core/analytics/models/spending_velocity.dart';
import 'package:money_manager/models/account.dart';
import 'package:money_manager/models/budget.dart';
import 'package:money_manager/models/category.dart';
import 'package:money_manager/models/transaction.dart';
import 'package:money_manager/pages/analytics/trend_analytics_page.dart';
import 'package:money_manager/pages/analytics/widgets/charts_tab.dart';
import 'package:money_manager/providers/accounts_provider.dart';
import 'package:money_manager/providers/analytics_provider.dart';
import 'package:money_manager/providers/auth_provider.dart';
import 'package:money_manager/providers/categories_provider.dart';
import 'package:money_manager/providers/debts_provider.dart';
import 'package:money_manager/providers/savings_goals_provider.dart';
import 'package:money_manager/providers/transactions_provider.dart' hide DateTimeRange;

import '../widget/ledger_widget_support.dart';

/// Audit v2 No. 63, 93, 97: projections do not count money twice, suggestions respect their cap
/// after rounding, and Trend Analytics follows the date range the chip shows, in the tabs that
/// say so (AN-02). Disposable INR data.
class _Debts extends DebtsNotifier {
  _Debts(super.ref);

  @override
  Future<void> loadDebts() async {
    state = DebtsState(debts: const [], isLoading: false);
  }
}

class _Goals extends SavingsGoalsNotifier {
  _Goals(super.ref);

  @override
  Future<void> loadGoals() async {
    state = SavingsGoalsState(goals: const [], isLoading: false);
  }
}

class _Analytics extends AnalyticsNotifier {
  _Analytics(super.ref);

  @override
  void refreshAnalytics() {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final created = DateTime(2027, 1, 1);
  final tenthOfFeb = DateTime(2027, 2, 10); // 28 days, 10 elapsed, 18 to go

  Account bank(double balance) => Account(
      id: 1, name: 'UAT_Bank', type: 'Bank', balance: balance, icon: 'x', color: '#1E88E5',
      isShared: false, createdAt: created);

  FinancialSnapshot snapshot(double balance) => FinancialSnapshot(
        transactions: const [], categories: const [], budgets: const [], goals: const [],
        debts: const [], accounts: [bank(balance)], selectedMonth: '2027-02', selectedDate: tenthOfFeb,
      );

  group('#93 month-end projections add only what is still to come', () {
    test('the end balance is today\'s cash plus income still expected minus spending still expected', () async {
      // Cash 10,000 already holds the 5,000 received and 1,000 spent so far this month.
      final context = OrchestratorContext(snapshot(10000))
        ..incomeAnalysis = const IncomeAnalysis(totalIncome: 5000, incomeTransactions: [], incomeBySource: {})
        ..expenseAnalysis = const ExpenseAnalysis(
            totalExpense: 1000, expenseTransactions: [], spendByFlowGroup: {}, spendByCategory: {})
        ..stability = const StabilityAnalysis(
            incomeType: 'Stable', stabilityScore: 100, baseExpectedMonthlyIncome: 5000, description: '');
      final forecast = await ForecastService().execute(context);
      // 1,000 over 10 days is 2,800 for 28 days, so 1,800 is still to come; no income is.
      expect(forecast.predictedMonthEndSpend.value, closeTo(2800, 0.001));
      expect(forecast.predictedMonthEndBalance.value, closeTo(8200, 0.001),
          reason: 'not 12,200, which counts the 5,000 income and the spending again');
    });

    test('unspent budgets and the daily pace are not both taken off the balance', () async {
      final context = OrchestratorContext(snapshot(10000))
        ..velocity = const SpendingVelocity(
            dailyBurnRate: 100, weeklyBurnRate: 700, expectedDailyPace: 100, isAheadOfPace: false,
            paceDriftPercentage: 0, statusDescription: 'On Pace')
        ..budget = const BudgetAnalysis(
            totalBudgetLimits: 3000, totalSpent: 0, overallCompliance: 100, categoryStatuses: [
          BudgetCategoryStatus(
              categoryId: 1, categoryName: 'Food', spent: 0, limit: 3000, remaining: 3000,
              compliancePercentage: 100, isOverspent: false),
        ]);
      final trend = await CashFlowPredictor().execute(context);
      // 18 days at 100 is 1,800; the unspent budget is 3,000. The larger one applies, not 4,800.
      expect(trend['2027-02-28'], closeTo(7000, 0.001));
      expect(trend['2027-02-10'], 10000);
    });
  });

  group('#97 budget suggestions', () {
    GoalOptimizationResult suggest(double limit) => FinancialEngine.optimizeGoalSavings(
          targetAmount: 100000, currentAmount: 0, currentSavingsRate: 0,
          budgets: [Budget(categoryId: 1, month: '2027-02', limitAmount: limit)],
          categories: [
            const Category(id: 1, name: 'Entertainment', icon: 'x', color: '000000', isDefault: false, type: 'expense'),
          ],
          categoryMonthlySpends: const {}, monthsToReduce: 0, currencyCode: 'INR',
        );

    test('rounding never pushes a suggestion past half of the budget', () {
      // Half of 1,010 is 505; rounding 505 to the nearest 10 would give 510.
      final reduction = suggest(1010).suggestions.single.reductionAmount;
      expect(reduction, lessThanOrEqualTo(505));
      expect(reduction, 500);
    });

    test('a budget of any size gets a readable step, not a fixed 50', () {
      final small = suggest(60).suggestions.single.reductionAmount;
      expect(small, lessThanOrEqualTo(30));
      final large = suggest(100000).suggestions.single.reductionAmount;
      expect(large % 1000, 0, reason: 'a step that fits a budget of a lakh');
      expect(large, lessThanOrEqualTo(50000));
    });
  });

  /// Trend Analytics over [rows], kept in memory.
  ProviderContainer trendAnalytics(List<Transaction> rows) {
    final container = ProviderContainer(overrides: [
      accountsProvider.overrideWith((_) => TestAccounts([testBank()])),
      categoriesProvider.overrideWith((ref) => TestCategories(ref, [testFood])),
      authProvider.overrideWith((_) => TestAuth()),
      transactionsProvider.overrideWith((ref) => TestTransactions(ref, rows)),
      debtsProvider.overrideWith((ref) => _Debts(ref)),
      savingsGoalsProvider.overrideWith((ref) => _Goals(ref)),
      analyticsProvider.overrideWith((ref) => _Analytics(ref)),
      currentMonthBudgetsProvider
          .overrideWith((ref) async => (budgets: <Budget>[], limitMinor: 0)),
    ]);
    addTearDown(container.dispose);
    container.listen(derivedAnalyticsProvider, (_, __) {});
    return container;
  }

  group('#63 the date range the chip shows is the range that is applied', () {
    test('filtered transactions follow the shared range and clear with it', () {
      final rows = [
        testExpense(1, 'January row', date: DateTime(2027, 1, 15), amount: 100),
        testExpense(2, 'February row', date: DateTime(2027, 2, 15), amount: 200),
      ];
      final container = trendAnalytics(rows);
      List<String> titles() =>
          container.read(derivedAnalyticsProvider).filteredTransactions.map((t) => t.title).toList();

      expect(titles(), ['January row', 'February row']);
      container.read(analyticsDateRangeProvider.notifier).state =
          DateTimeRange(start: DateTime(2027, 1, 1), end: DateTime(2027, 1, 31));
      expect(titles(), ['January row'], reason: 'the applied filter');
      expect(container.read(analyticsDateRangeProvider)!.end, DateTime(2027, 1, 31),
          reason: 'what the chip reads');
      container.read(analyticsDateRangeProvider.notifier).state = null;
      expect(titles(), ['January row', 'February row']);
    });

    test('AN-02 a range that leaves out this month does not empty this month\'s figures', () {
      final now = DateTime.now();
      final container = trendAnalytics([
        testExpense(1, 'UAT_Rent this month', date: DateTime(now.year, now.month, 1), amount: 25000),
        testExpense(2, 'UAT_Groceries last year', date: DateTime(now.year - 1, 1, 15), amount: 2000),
      ]);
      container.read(analyticsDateRangeProvider.notifier).state =
          DateTimeRange(start: DateTime(now.year - 1, 1, 1), end: DateTime(now.year - 1, 1, 31));

      final v = container.read(derivedAnalyticsProvider);
      expect(v.filteredTransactions.map((t) => t.title), ['UAT_Groceries last year'],
          reason: 'Merchants & Tags and Trends follow the range');
      expect(v.thisMonthTxs.map((t) => t.title), ['UAT_Rent this month']);
      expect(v.monthlyExpense, 25000, reason: 'not 0 for a range in another month');
      expect(v.currentCategorySpends, {1: 25000.0}, reason: 'Food, the rows\' category');
    });
  });

  group('AN-03 a running month is set against the same days of earlier months', () {
    final fifthOfDec = DateTime(2026, 12, 5);
    Transaction salary(int id, DateTime date) => Transaction(
        id: id, accountId: 1, categoryId: 2, title: 'UAT_Salary', amount: 90000, type: 'income',
        date: date, isPrivate: false, createdAt: date);

    test('steady spending of 1,500 a day compares as unchanged, not -83%', () {
      final rows = [
        for (var d = 1; d <= 30; d++) testExpense(d, 'UAT_Daily', date: DateTime(2026, 11, d), amount: 1500),
        for (var d = 1; d <= 5; d++) testExpense(100 + d, 'UAT_Daily', date: DateTime(2026, 12, d), amount: 1500),
        testExpense(200, 'UAT_Rent logged early', date: DateTime(2026, 12, 28), amount: 25000),
        salary(300, DateTime(2026, 11, 30)),
        salary(301, DateTime(2026, 10, 3)),
      ];
      final december = monthSoFar(rows, fifthOfDec, 0);
      final november = monthSoFar(rows, fifthOfDec, 1);
      expect(december.expense, 7500, reason: 'the rent dated the 28th has not happened yet');
      expect(november.expense, 7500, reason: '1-5 November, not all 45,000 of it');
      expect(november.income, 0, reason: 'the salary of the 30th is after the 5th');
      expect(monthSoFar(rows, fifthOfDec, 2).income, 90000, reason: 'October, up to the 5th');
    });

    test('January reaches back into the year before, and February stops at its last day', () {
      final rows = [
        testExpense(1, 'UAT_Dec', date: DateTime(2026, 12, 20), amount: 700),
        testExpense(2, 'UAT_Feb', date: DateTime(2027, 2, 28), amount: 400),
      ];
      expect(monthSoFar(rows, DateTime(2027, 1, 20), 1).expense, 700);
      expect(monthSoFar(rows, DateTime(2027, 1, 19), 1).expense, 0);
      expect(monthSoFar(rows, DateTime(2027, 3, 31), 1).expense, 400);
    });

    test('velocity and acceleration read the same days, so steady spending is steady', () {
      final now = DateTime.now();
      final lastMonthEnd = DateTime(now.year, now.month, 0);
      final container = trendAnalytics([
        for (var back = 0; back <= 2; back++)
          testExpense(10 + back, 'UAT_Daily', date: DateTime(now.year, now.month - back, 1), amount: 1500),
        // Later in last month than today's day: not part of the same days.
        if (lastMonthEnd.day > now.day) testExpense(20, 'UAT_Big bill', date: lastMonthEnd, amount: 30000),
      ]);
      final v = container.read(derivedAnalyticsProvider);
      expect(v.velocity, 0);
      expect(v.acceleration, 0);
      expect(v.velocityTrendText, 'Your spending momentum is steady.');
      expect(v.lastMonthSoFar.expense, 1500);
    });
  });

  group('AN-06 the burn rate reads the last 30 days, not the days so far this month', () {
    test('rent paid on the 1st is one month\'s bill, not the daily rate', () {
      final firstOfDec = DateTime(2026, 12, 1);
      final rows = [
        testExpense(1, 'UAT_Last rent', date: DateTime(2026, 11, 1), amount: 25000), // 30 days back: outside
        for (var d = 2; d <= 30; d++) testExpense(d, 'UAT_Groceries', date: DateTime(2026, 11, d), amount: 500),
        testExpense(100, 'UAT_Rent', date: firstOfDec, amount: 25000),
        testExpense(101, 'UAT_Insurance logged early', date: DateTime(2026, 12, 20), amount: 9000),
      ];
      final burn = recentDailySpend(rows, firstOfDec);
      expect(burn.days, 30);
      expect(burn.perDay, closeTo((25000 + 29 * 500) / 30, 1e-9), reason: 'not 25,000 a day');
    });

    test('a ledger younger than 30 days is divided by its own days', () {
      final rows = [testExpense(1, 'UAT_Fuel', date: DateTime(2026, 12, 3), amount: 1200)];
      final burn = recentDailySpend(rows, DateTime(2026, 12, 5, 18));
      expect(burn.days, 3);
      expect(burn.perDay, 400);
      expect(recentDailySpend(const [], DateTime(2026, 12, 5)).perDay, 0);
    });

    test('runway and the month-end balance follow it', () {
      final now = DateTime.now();
      final container = trendAnalytics([
        testExpense(1, 'UAT_Groceries', date: DateTime(now.year, now.month, now.day - 29), amount: 5000),
        testExpense(2, 'UAT_Rent', date: DateTime(now.year, now.month, now.day), amount: 25000),
      ]);
      final v = container.read(derivedAnalyticsProvider);
      expect(v.burnRateDays, 30);
      expect(v.dailyBurnRate, 1000, reason: '30,000 over 30 days');
      expect(v.runwayDays, 10, reason: 'UAT_Bank holds 10,000');
      expect(v.projectedMonthEndBalance, 10000 - 1000 * v.daysRemaining);
    });
  });

  test('AN-12 weekday bars are spending per day that weekday has come, not per entry', () {
    final monday21st = DateTime(2026, 12, 21, 21); // 1-21 Dec 2026: Mondays 7, 14, 21; Saturdays 5, 12, 19
    final rows = [
      for (final monday in [7, 14, 21])
        for (var i = 0; i < 5; i++) testExpense(monday * 10 + i, 'UAT_Chai', date: DateTime(2026, 12, monday), amount: 150),
      testExpense(1, 'UAT_Movie', date: DateTime(2026, 12, 5), amount: 1000),
      testExpense(2, 'UAT_Movie', date: DateTime(2026, 12, 12), amount: 1000),
      testExpense(3, 'UAT_Movie logged early', date: DateTime(2026, 12, 26), amount: 1000),
    ];
    final averages = weekdayDailyAverages(rows, monday21st);
    expect(averages[DateTime.monday - 1], 750, reason: 'three Mondays of 5 x 150, not 150 an entry');
    expect(averages[DateTime.saturday - 1], closeTo(2000 / 3, 1e-9), reason: 'two of three Saturdays');
    expect(averages[DateTime.sunday - 1], 0);
  });
}
