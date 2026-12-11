import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/core/analytics/budget_recovery.dart';
import 'package:money_manager/core/analytics/daily_budget_calculator.dart';
import 'package:money_manager/models/transaction.dart';

void main() {
  Transaction expense(DateTime date, double amount, {bool included = true}) =>
      Transaction(
          accountId: 1, categoryId: 10, title: 'Fixture', type: 'expense',
          amount: amount, date: date, createdAt: date,
          isBudgetIncluded: included, isPrivate: false);

  BudgetRecoveryProjection? project({
    int year = 2026,
    int month = 6, // 30 days: 15,000 / 30 = 500 per day
    int budgetMinor = 1500000,
    required List<Transaction> txs,
    required int today,
  }) =>
      BudgetRecoveryProjection.project(DailySpendingCalculator.calculate(
        year: year, month: month, monthlyBudgetMinor: budgetMinor,
        transactions: txs, referenceDate: DateTime(year, month, today),
      ));

  group('MM-001 negative budget recovery', () {
    test('specification example: -1,300 with 500/day recovers in 3 days at +200', () {
      final r = project(txs: [expense(DateTime(2026, 6, 1), 1800)], today: 1)!;
      expect(r.overspentMinor, 130000);
      expect(r.daysToRecover, 3);
      expect(r.balanceOnRecoveryMinor, 20000);
      expect(r.recoveryDate, DateTime(2026, 6, 4));
      expect(r.recoversThisMonth, isTrue);
    });

    test('exact zero is not spendable: -1,000 needs 3 days, not 2', () {
      final r = project(txs: [expense(DateTime(2026, 6, 1), 1500)], today: 1)!;
      expect(r.daysToRecover, 3);
      expect(r.balanceOnRecoveryMinor, 50000);
    });

    test('zero, positive, disabled budget and future month produce no projection', () {
      expect(project(txs: [expense(DateTime(2026, 6, 1), 500)], today: 1), isNull);
      expect(project(txs: [expense(DateTime(2026, 6, 1), 100)], today: 1), isNull);
      expect(project(budgetMinor: 0, txs: [expense(DateTime(2026, 6, 1), 100)], today: 1), isNull);
      final future = DailySpendingCalculator.calculate(
          year: 2026, month: 7, monthlyBudgetMinor: 1500000,
          transactions: [], referenceDate: DateTime(2026, 6, 10));
      expect(BudgetRecoveryProjection.project(future), isNull);
    });

    test('deficit larger than remaining allocations does not recover this month', () {
      final r = project(txs: [expense(DateTime(2026, 6, 1), 20000)], today: 1)!;
      expect(r.recoversThisMonth, isFalse);
      expect(r.daysToRecover, isNull);
      expect(r.recoveryDate, isNull);
    });

    test('last day of month never projects into the next month', () {
      final r = project(txs: [expense(DateTime(2026, 6, 30), 20000)], today: 30)!;
      expect(r.recoversThisMonth, isFalse);
    });

    test('excluded transactions and refunds (income) do not count', () {
      final r = project(txs: [
        expense(DateTime(2026, 6, 1), 1800, included: false),
      ], today: 1);
      expect(r, isNull);
    });

    test('leap year February uses 29 allocations', () {
      // 2028-02: 29 days, 29,000 budget -> 1,000/day. Days 1-26 roll their
      // unspent allowance forward, so 27,000 is available on day 27.
      final r = project(
          year: 2028, month: 2, budgetMinor: 2900000,
          txs: [expense(DateTime(2028, 2, 27), 29500)], today: 27)!;
      // -2,500 after day 27; day 28 -> -1,500; day 29 -> -500 => not this month
      expect(r.recoversThisMonth, isFalse);
      final r2 = project(
          year: 2028, month: 2, budgetMinor: 2900000,
          txs: [expense(DateTime(2028, 2, 27), 28500)], today: 27)!;
      expect(r2.daysToRecover, 2);
      expect(r2.recoveryDate, DateTime(2028, 2, 29));
    });

    test('variable daily allocations (paise remainder) follow the engine exactly', () {
      // 100,001 paise over 30 days: days 1-11 get 3,334, the rest 3,333.
      final r = project(budgetMinor: 100001,
          txs: [expense(DateTime(2026, 6, 1), 40)], today: 1)!;
      expect(r.overspentMinor, 4000 - 3334);
      expect(r.daysToRecover, 1);
      expect(r.balanceOnRecoveryMinor, 3334 - (4000 - 3334));
    });

    test('monthly independence: a May deficit is not projected from June', () {
      final may = DailySpendingCalculator.calculate(
          year: 2026, month: 5, monthlyBudgetMinor: 1500000,
          transactions: [expense(DateTime(2026, 5, 1), 99999)],
          referenceDate: DateTime(2026, 6, 10));
      final r = BudgetRecoveryProjection.project(may)!;
      expect(r.recoversThisMonth, isFalse);
      expect(project(txs: [expense(DateTime(2026, 5, 1), 99999)], today: 10), isNull);
    });
  });
}
