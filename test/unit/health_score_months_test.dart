import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/core/analytics/ai_analyst.dart';
import 'package:money_manager/core/database/daos/budget_dao.dart';
import 'package:money_manager/providers/analytics_provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'real_ledger_support.dart';

/// The dashboard health score and goal timelines on the shipped ledger: finished months,
/// live debts and spending budgets only (AN-01, AN-04, AN-09, MISS-1).
/// Disposable INR data; amounts in paise.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late RealLedger ledger;
  late Database db;
  late ProviderContainer container;
  late int bank, salary, food;
  final now = DateTime.now();

  String day(int monthsBack, int d) =>
      DateTime(now.year, now.month - monthsBack, d).toIso8601String().substring(0, 10);

  Future<int> category(String name, String type) => db.insert('category', {
        'name': name, 'icon': 'x', 'color': '000000', 'type': type, 'is_default': 0,
      });

  Future<void> loan(String name, {required int balanceMinor, required int emiMinor}) =>
      db.insert('debt_loan', {
        'name': name, 'type': 'loan', 'balance': balanceMinor / 100, 'balance_minor': balanceMinor,
        'original_amount': 500000.0, 'original_amount_minor': 50000000, 'interest_rate': 9.0,
        'monthly_payment': emiMinor / 100, 'monthly_payment_minor': emiMinor,
        'start_date': '2024-01-01', 'created_at': '2024-01-01',
      });

  Future<void> goal(String name, int targetMinor, {DateTime? by}) => db.insert('savings_goal', {
        'name': name, 'target_amount': targetMinor / 100, 'target_amount_minor': targetMinor,
        'current_amount': 0.0, 'current_amount_minor': 0, 'target_date': by?.toIso8601String(),
        'color': '000000', 'icon': 'x', 'created_at': now.toIso8601String(),
      });

  setUp(() async {
    ledger = await RealLedger.open();
    db = ledger.db;
    bank = await ledger.account('UAT_Bank');
    salary = await category('UAT_Salary', 'income');
    food = await category('UAT_Food', 'expense');
    container = ProviderContainer();
  });

  tearDown(() async {
    container.dispose();
    // Let notifier loads that are still in flight finish before the db closes.
    await Future<void>.delayed(const Duration(milliseconds: 100));
    await ledger.dispose();
  });

  /// Rows are written first, so every completed refresh reads the same ledger.
  Future<AnalyticsState> loaded() async {
    container.read(analyticsProvider.notifier).refreshAnalytics();
    for (var i = 0; i < 100 && !container.read(analyticsProvider).hasData; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 30));
    }
    final state = container.read(analyticsProvider);
    expect(state.hasData, isTrue, reason: 'analytics loaded');
    expect(state.errorMessage, isNull);
    expect(state.aiAnomalies, isEmpty, reason: 'the expected scores assume no anomalies');
    return state;
  }

  double score({required double income, required double expense, double debt = 0, double compliance = 100,
          required List<double> incomes}) =>
      FinancialHealthCalculator.calculate(
        monthlyIncome: income,
        monthlyExpense: expense,
        budgetCompliance: compliance,
        debtPayments: debt,
        last6MonthsIncome: incomes,
        anomalyCount: 0,
        transactionCount: 1,
      );

  test('AN-01 the score reads the last finished month, before payday and with a little income', () async {
    await ledger.entry(bank, salary, 'income', 10000000, date: day(1, 10)); // 1,00,000 last month
    await ledger.entry(bank, food, 'expense', 8000000, date: day(1, 12)); // 80,000 last month
    await ledger.entry(bank, food, 'expense', 4000000, date: day(0, 1)); // 40,000 so far, no salary yet
    await ledger.entry(bank, salary, 'income', 5000, date: day(0, 1)); // 50 of cashback
    await loan('UAT_HomeLoan', balanceMinor: 30000000, emiMinor: 1000000); // EMI 10,000

    final state = await loaded();
    expect(state.monthlyIncome, 50, reason: 'the dashboard still shows the running month');
    expect(state.healthScore,
        closeTo(score(income: 100000, expense: 80000, debt: 10000, incomes: [100000]), 1e-9));
  });

  test('AN-01 in the first month the running month is scored, and nothing throws', () async {
    await ledger.entry(bank, salary, 'income', 5000000, date: day(0, 1)); // 50,000
    await ledger.entry(bank, food, 'expense', 2000000, date: day(0, 1)); // 20,000

    final state = await loaded();
    expect(state.healthScore, closeTo(score(income: 50000, expense: 20000, incomes: [50000]), 1e-9));
  });

  test('AN-01 scored months skip those before the first income and those with nothing logged', () {
    MonthlyComparison m(double income, double expense) =>
        MonthlyComparison(month: 'UAT', income: income, expense: expense);
    final months = [m(0, 15000), m(100000, 60000), m(0, 0), m(0, 60000)];
    expect([for (final s in scoredMonths(months)) (s.income, s.expense)], [(100000.0, 60000.0), (0.0, 60000.0)]);
    expect(scoredMonths([m(0, 15000), m(0, 0)]), isEmpty);
  });

  test('AN-01 an install month without income is not scored; the running month is', () async {
    await ledger.entry(bank, food, 'expense', 1500000, date: day(1, 20)); // 15,000 after install, salary not logged
    await ledger.entry(bank, salary, 'income', 10000000, date: day(0, 1)); // 1,00,000 this month
    await ledger.entry(bank, food, 'expense', 4000000, date: day(0, 1)); // 40,000 so far
    await loan('UAT_HomeLoan', balanceMinor: 30000000, emiMinor: 1000000); // EMI 10,000
    await goal('UAT_Bike', 12000000); // 1,20,000

    final state = await loaded();
    expect([for (final m in state.completedHistory) (m.income, m.expense)], [(0.0, 15000.0)]);
    expect(state.healthScore,
        closeTo(score(income: 100000, expense: 40000, debt: 10000, incomes: [100000]), 1e-9));
    final bike = state.aiGoalProjections.single;
    expect(bike.status, 'No target date', reason: 'not Needs Savings from the install month');
    expect(bike.monthsRemaining, closeTo(2, 1e-9), reason: '1,20,000 at the 60,000 saved this month');
  });

  test('AN-01 finished months with nothing logged are skipped, not read as no income', () async {
    await ledger.entry(bank, salary, 'income', 10000000, date: day(3, 10)); // 1,00,000 three months ago
    await ledger.entry(bank, food, 'expense', 6000000, date: day(3, 12)); // 60,000, then nothing logged
    await ledger.entry(bank, salary, 'income', 10000000, date: day(0, 1)); // back this month
    await ledger.entry(bank, food, 'expense', 4000000, date: day(0, 1));
    await goal('UAT_Bike', 12000000);

    final state = await loaded();
    expect(state.completedHistory, hasLength(3), reason: 'the empty months are still finished months');
    expect(state.healthScore, closeTo(score(income: 100000, expense: 60000, incomes: [100000]), 1e-9));
    expect(state.aiGoalProjections.single.monthsRemaining, closeTo(3, 1e-9), reason: '40,000 a month');
  });

  test('AN-01 a month logged with spending and no income still counts', () async {
    await ledger.entry(bank, salary, 'income', 10000000, date: day(2, 10)); // 1,00,000
    await ledger.entry(bank, food, 'expense', 6000000, date: day(2, 12)); // 60,000
    await ledger.entry(bank, food, 'expense', 6000000, date: day(1, 12)); // 60,000 last month, no income
    await goal('UAT_Bike', 12000000);

    final state = await loaded();
    expect(state.healthScore, closeTo(score(income: 0, expense: 60000, incomes: [100000, 0]), 1e-9));
    expect(state.aiGoalProjections.single.status, 'Needs Savings', reason: 'saved 40,000, then spent 60,000');
  });

  test('AN-04 goal timelines use finished months, and a reload keeps them', () async {
    await ledger.entry(bank, salary, 'income', 10000000, date: day(1, 10)); // 1,00,000 last month
    await ledger.entry(bank, food, 'expense', 8000000, date: day(1, 12)); // saved 20,000
    await ledger.entry(bank, food, 'expense', 10000000, date: day(0, 1)); // 1,00,000 so far, no salary yet
    await goal('UAT_Bike', 12000000); // 1,20,000

    final state = await loaded();
    expect([for (final m in state.completedHistory) (m.income, m.expense)], [(100000.0, 80000.0)]);
    final bike = state.aiGoalProjections.single;
    expect(bike.status, 'No target date', reason: 'not Needs Savings from the unfinished month');
    expect(bike.monthsRemaining, closeTo(6, 1e-9), reason: '1,20,000 at 20,000 a month');
    expect(state.withStatus(isLoading: true).completedHistory, same(state.completedHistory));
  });

  test('AN-04 in the first month goal timelines use the running month', () async {
    await ledger.entry(bank, salary, 'income', 5000000, date: day(0, 1)); // 50,000
    await ledger.entry(bank, food, 'expense', 2000000, date: day(0, 1)); // saved 30,000
    await goal('UAT_Bike', 12000000);

    final state = await loaded();
    expect(state.completedHistory, isEmpty);
    expect(state.aiGoalProjections.single.monthsRemaining, closeTo(4, 1e-9));
  });

  test('AN-04 a dated goal is on track from one finished month, with its odds worked out', () async {
    await ledger.entry(bank, salary, 'income', 10000000, date: day(1, 10)); // 1,00,000 last month
    await ledger.entry(bank, food, 'expense', 8000000, date: day(1, 12)); // saved 20,000
    await goal('UAT_Trip', 12000000, by: DateTime(now.year + 1, now.month, now.day)); // 1,20,000 in a year

    final trip = (await loaded()).aiGoalProjections.single;
    expect(trip.status, 'On Track', reason: '6 months at 20,000 a month, not Lagging on empty months');
    expect(trip.probability, closeTo(100, 0.01), reason: 'about 2,40,000 expected against 1,20,000 needed');
  });

  test('AN-09 a paid-off loan is not a monthly payment in the score', () async {
    await ledger.entry(bank, salary, 'income', 6000000, date: day(1, 10)); // 60,000 last month
    await ledger.entry(bank, food, 'expense', 3000000, date: day(1, 12)); // 30,000
    await loan('UAT_CarLoan', balanceMinor: 0, emiMinor: 1500000); // paid off, EMI 15,000 kept
    await loan('UAT_HomeLoan', balanceMinor: 30000000, emiMinor: 600000); // EMI 6,000

    final state = await loaded();
    expect(state.healthScore,
        closeTo(score(income: 60000, expense: 30000, debt: 6000, incomes: [60000]), 1e-9));
  });

  test('MISS-1 investing past a plan does not lower budget compliance; overspending still does', () async {
    final groceries = await category('UAT_Groceries', 'expense');
    final sip = await category('UAT_SIP', 'expense');
    final rent = await category('UAT_Rent', 'expense');
    await ledger.entry(bank, salary, 'income', 10000000, date: day(1, 10)); // 1,00,000 last month
    await ledger.entry(bank, food, 'expense', 5000000, date: day(1, 12)); // 50,000
    await ledger.entry(bank, groceries, 'expense', 600000, date: day(0, 1)); // 6,000 of 8,000
    await ledger.entry(bank, sip, 'expense', 3000000, date: day(0, 1)); // 30,000 into a 20,000 SIP plan
    await ledger.entry(bank, rent, 'expense', 1100000, date: day(0, 1)); // 11,000 of 10,000
    final month = day(0, 1).substring(0, 7);
    await BudgetDao.upsert(db, categoryId: groceries, month: month, limitMinor: 800000, groupName: 'Needs');
    await BudgetDao.upsert(db, categoryId: sip, month: month, limitMinor: 2000000, groupName: 'Investments');
    await BudgetDao.upsert(db, categoryId: rent, month: month, limitMinor: 1000000, groupName: 'Needs');

    final state = await loaded();
    // Groceries and Rent only: 18,000 of limits, 1,000 over.
    expect(state.healthScore, closeTo(
        score(income: 100000, expense: 50000, compliance: (18000 - 1000) / 18000 * 100, incomes: [100000]), 1e-9));
  });
}
