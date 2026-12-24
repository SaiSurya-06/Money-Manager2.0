import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/core/analytics/ai_analyst.dart';
import 'package:money_manager/providers/analytics_provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'real_ledger_support.dart';

/// The dashboard health score on the shipped ledger: it reads finished months, so it does
/// not sink every month until payday (AN-01). Disposable INR data; amounts in paise.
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

  Future<void> goal(String name, int targetMinor) => db.insert('savings_goal', {
        'name': name, 'target_amount': targetMinor / 100, 'target_amount_minor': targetMinor,
        'current_amount': 0.0, 'current_amount_minor': 0,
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

  double score({required double income, required double expense, double debt = 0, required List<double> incomes}) =>
      FinancialHealthCalculator.calculate(
        monthlyIncome: income,
        monthlyExpense: expense,
        budgetCompliance: 100,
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

  test('AN-09 a paid-off loan is not a monthly payment in the score', () async {
    await ledger.entry(bank, salary, 'income', 6000000, date: day(1, 10)); // 60,000 last month
    await ledger.entry(bank, food, 'expense', 3000000, date: day(1, 12)); // 30,000
    await loan('UAT_CarLoan', balanceMinor: 0, emiMinor: 1500000); // paid off, EMI 15,000 kept
    await loan('UAT_HomeLoan', balanceMinor: 30000000, emiMinor: 600000); // EMI 6,000

    final state = await loaded();
    expect(state.healthScore,
        closeTo(score(income: 60000, expense: 30000, debt: 6000, incomes: [60000]), 1e-9));
  });
}
