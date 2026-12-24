import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/core/analytics/financial_snapshot.dart';
import 'package:money_manager/core/analytics/models/money_intelligence_report.dart';
import 'package:money_manager/core/analytics/money_intelligence_engine.dart';
import 'package:money_manager/models/account.dart';
import 'package:money_manager/models/category.dart';
import 'package:money_manager/models/debt_loan.dart';
import 'package:money_manager/models/transaction.dart';

/// The Money Map engines behind the Budgets advice, alerts and purchase check, run end to end
/// on invented INR data with fixed dates (engines pass 1: A3, V1).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const salary = 1, rent = 2, food = 3, refunds = 5;
  final categories = [
    const Category(id: salary, name: 'Salary', icon: 'x', color: 'FFFFFF', isDefault: true, type: 'income'),
    const Category(id: rent, name: 'Rent', icon: 'x', color: 'FFFFFF', isDefault: true, type: 'expense'),
    const Category(id: food, name: 'Food', icon: 'x', color: 'FFFFFF', isDefault: true, type: 'expense'),
    const Category(id: refunds, name: 'Refunds', icon: 'x', color: 'FFFFFF', isDefault: true, type: 'income'),
  ];
  var nextId = 1;
  Transaction tx(String type, int cat, double amount, DateTime date) => Transaction(
      id: nextId++, accountId: 1, categoryId: cat, title: 'UAT_row', amount: amount, type: type,
      date: date, isPrivate: false, createdAt: date);
  Account bank(double balance) => Account(
      id: 1, name: 'UAT_Bank', type: 'Bank', balance: balance, icon: 'x', color: 'FFFFFF',
      isShared: false, createdAt: DateTime(2026, 1, 1));
  DebtLoan carLoan(double balance, double emi) => DebtLoan(
      id: 1, name: 'UAT_CarLoan', type: 'loan', balance: balance, originalAmount: 500000,
      interestRate: 9, monthlyPayment: emi, startDate: DateTime(2024, 1, 1), createdAt: DateTime(2024, 1, 1));

  /// Three finished months before December 2026: salary of 80,000 on each month's last day and
  /// 44,000 spent on the 10th.
  List<Transaction> paidAtMonthEnd() => [
        for (var month = 9; month <= 11; month++) ...[
          tx('income', salary, 80000, DateTime(2026, month + 1, 0)),
          tx('expense', food, 44000, DateTime(2026, month, 10)),
        ],
      ];

  Future<MoneyIntelligenceReport> run(List<Transaction> rows, DateTime day,
          {List<DebtLoan> debts = const [], double cash = 200000}) =>
      MoneyIntelligenceOrchestrator.instance.orchestrate(FinancialSnapshot(
        transactions: rows, categories: categories, budgets: const [], goals: const [], debts: debts,
        accounts: [bank(cash)], selectedMonth: '2026-12', selectedDate: day,
      ));

  List<String> titles(MoneyIntelligenceReport r) => [for (final i in r.insights) i.title];

  group('A3 V1 before payday the month is rated on the usual income', () {
    test('a 5,000 EMI is 6% of the usual 80,000, not 100% of nothing yet', () async {
      final report = await run([...paidAtMonthEnd(), tx('expense', food, 20000, DateTime(2026, 12, 4))],
          DateTime(2026, 12, 10), debts: [carLoan(300000, 5000)]);
      expect(report.risk.debtToIncomeRatio, closeTo(5000 / 80000, 1e-9));
      expect(titles(report), isNot(contains('Dangerous Debt Ratio')));
    });

    test('a 500 refund before payday is no savings deficit', () async {
      final report = await run([
        ...paidAtMonthEnd(),
        tx('income', refunds, 500, DateTime(2026, 12, 9)),
        tx('expense', food, 20000, DateTime(2026, 12, 4)),
      ], DateTime(2026, 12, 10));
      expect(titles(report), isNot(contains('Savings Deficit')));
    });

    test('spending close to the usual income still is, and a finished month keeps its own income', () async {
      final report = await run([...paidAtMonthEnd(), tx('expense', food, 78000, DateTime(2026, 12, 4))],
          DateTime(2026, 12, 25));
      final deficit = report.insights.singleWhere((i) => i.title == 'Savings Deficit');
      expect(deficit.description, contains('3%'), reason: '2,000 left of the usual 80,000');

      final closed = await MoneyIntelligenceOrchestrator.instance.orchestrate(FinancialSnapshot(
        transactions: [...paidAtMonthEnd(), tx('income', refunds, 500, DateTime(2026, 12, 9))],
        categories: categories, budgets: const [], goals: const [], debts: [carLoan(300000, 5000)],
        accounts: [bank(200000)], selectedMonth: '2026-12', selectedDate: DateTime(2026, 12, 31),
        isClosedMonth: true,
      ));
      expect(closed.risk.debtToIncomeRatio, closeTo(5000 / 500, 1e-9),
          reason: 'a month that is over is rated on what came in');
    });
  });
}
