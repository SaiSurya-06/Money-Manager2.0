import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/core/analytics/analyzers/budget_analyzer.dart';
import 'package:money_manager/core/analytics/analyzers/cash_flow_predictor.dart';
import 'package:money_manager/core/analytics/analyzers/expense_analyzer.dart';
import 'package:money_manager/core/analytics/analyzers/spending_predictor.dart';
import 'package:money_manager/core/analytics/capability.dart';
import 'package:money_manager/core/analytics/financial_snapshot.dart';
import 'package:money_manager/core/analytics/models/money_intelligence_report.dart';
import 'package:money_manager/core/analytics/money_intelligence_engine.dart';
import 'package:money_manager/core/analytics/month_end_projection.dart';
import 'package:money_manager/core/utils/currency_formatter.dart';
import 'package:money_manager/models/account.dart';
import 'package:money_manager/models/budget.dart';
import 'package:money_manager/models/category.dart';
import 'package:money_manager/models/debt_loan.dart';
import 'package:money_manager/models/savings_goal.dart';
import 'package:money_manager/models/transaction.dart';

/// The Money Map engines behind the Budgets advice, alerts and purchase check, run end to end
/// on invented INR data with fixed dates (engines pass 1: A1, A3, V1).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const salary = 1, rent = 2, food = 3, refunds = 5, overall = 9;
  final categories = [
    const Category(id: salary, name: 'Salary', icon: 'x', color: 'FFFFFF', isDefault: true, type: 'income'),
    const Category(id: rent, name: 'Rent', icon: 'x', color: 'FFFFFF', isDefault: true, type: 'expense'),
    const Category(id: food, name: 'Food', icon: 'x', color: 'FFFFFF', isDefault: true, type: 'expense'),
    const Category(id: refunds, name: 'Refunds', icon: 'x', color: 'FFFFFF', isDefault: true, type: 'income'),
    const Category(id: overall, name: 'Total Budget', icon: 'x', color: 'FFFFFF', isDefault: true, isSystem: true, type: 'expense'),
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

  /// Three finished months before December 2026: rent of 20,000 on the 1st and 24,000 more
  /// spent over the month, 44,000 in all.
  List<Transaction> rentOnTheFirst() => [
        for (var month = 9; month <= 11; month++) ...[
          tx('income', salary, 80000, DateTime(2026, month, 1)),
          tx('expense', rent, 20000, DateTime(2026, month, 1)),
          for (var day = 3; day <= 24; day += 3) tx('expense', food, 3000, DateTime(2026, month, day)),
        ],
      ];
  // 40,000 of budgets: Rent 20,000 and Food 20,000.
  final budgets = [
    const Budget(id: 1, categoryId: rent, month: '2026-12', limitAmount: 20000),
    const Budget(id: 2, categoryId: food, month: '2026-12', limitAmount: 20000),
  ];

  Future<MoneyIntelligenceReport> run(List<Transaction> rows, DateTime day,
          {List<DebtLoan> debts = const [], double cash = 200000, List<Budget> budgets = const []}) =>
      MoneyIntelligenceOrchestrator.instance.orchestrate(FinancialSnapshot(
        transactions: rows, categories: categories, budgets: budgets, goals: const [], debts: debts,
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

  group('A1 A3 month-end spending is spent so far plus what earlier months spent on the days left', () {
    ({DateTime date, int minor}) spend(DateTime date, int minor) => (date: date, minor: minor);

    test('a rent paid on the 1st counts once, and nothing earlier means no projection', () {
      final history = [
        for (final month in [9, 10, 11]) ...[spend(DateTime(2026, month, 1), 2000000), spend(DateTime(2026, month, 20), 2400000)],
      ];
      final today = DateTime(2026, 12, 1);
      expect(monthEndSpendMinor([...history, spend(today, 2000000)], today), 4400000);
      expect(monthEndSpendMinor([spend(today, 2000000)], today), isNull);
    });

    test('the last day adds nothing, even after longer months, and a bill entered ahead counts once', () {
      final january = [spend(DateTime(2027, 1, 30), 500000)];
      expect(monthEndSpendMinor([...january, spend(DateTime(2027, 2, 3), 100000)], DateTime(2027, 2, 28)), 100000,
          reason: 'January 30 is not a February day still to come');
      final rentOn28th = [for (final month in [9, 10, 11]) spend(DateTime(2026, month, 28), 2000000)];
      expect(monthEndSpendMinor([...rentOn28th, spend(DateTime(2026, 12, 28), 2000000)], DateTime(2026, 12, 10)),
          2000000, reason: 'this month\'s rent is already entered, so the usual rent is not added again');
    });

    test('day 1 after rent: the usual month, not 31 rents, against the budgets', () async {
      final day1 = DateTime(2026, 12, 1);
      final report = await run(
          [...rentOnTheFirst(), tx('income', salary, 80000, day1), tx('expense', rent, 20000, day1)], day1,
          cash: 60000, budgets: budgets);
      expect(report.forecast.predictedMonthEndSpend.value, closeTo(44000, 0.01));
      final drift = report.insights.singleWhere((i) => i.title.startsWith('Drift Warning'));
      expect(drift.impactAmount, closeTo(4000, 0.01), reason: 'the usual 44,000 is over the 40,000 of budgets');
      expect(report.risk.cashRunwayMonths, closeTo(60000 / 44000, 1e-9));
    });

    test('with no earlier month, no drift warning from the first days and runway on spending so far', () async {
      final day1 = DateTime(2026, 12, 1);
      final first = await run([tx('income', salary, 80000, day1), tx('expense', rent, 20000, day1)], day1,
          cash: 60000, budgets: budgets);
      expect(titles(first), isNot(contains('Drift Warning: Monthly Cap Risk')));
      expect(titles(first), isNot(contains('Emergency Fund Critical')));
      expect(first.risk.cashRunwayMonths, closeTo(3, 1e-9));

      final day8 = await run([tx('income', salary, 80000, day1), tx('expense', food, 20000, DateTime(2026, 12, 4))],
          DateTime(2026, 12, 8), cash: 60000, budgets: budgets);
      expect(day8.insights.singleWhere((i) => i.title.startsWith('Drift Warning')).impactAmount,
          closeTo(20000 / 8 * 31 - 40000, 0.01), reason: 'from day 7 the pace so far is projected');
    });

    test('on day 3 a usual 45,000 month makes 60,000 of cash a short runway', () async {
      final report = await run([
        for (var month = 9; month <= 11; month++)
          for (var day = 3; day <= 27; day += 3) tx('expense', food, 5000, DateTime(2026, month, day)),
        tx('income', salary, 80000, DateTime(2026, 12, 1)),
        tx('expense', food, 3000, DateTime(2026, 12, 2)),
      ], DateTime(2026, 12, 3), cash: 60000);
      expect(report.risk.cashRunwayMonths, closeTo(60000 / 43000, 1e-9));
      expect(titles(report), contains('Low Cash Runway'));
    });
  });

  test('A6 a paid-off loan keeps its EMI on the record but is no monthly debt', () async {
    final report = await run([...paidAtMonthEnd(), tx('income', salary, 60000, DateTime(2026, 12, 1))],
        DateTime(2026, 12, 10), debts: [carLoan(0, 15000)]);
    expect(report.risk.debtToIncomeRatio, 0);
    expect(report.health.positiveFactors, contains(startsWith('\u2714 No Debt')));

    final owing = await run([...paidAtMonthEnd(), tx('income', salary, 60000, DateTime(2026, 12, 1))],
        DateTime(2026, 12, 10), debts: [carLoan(100000, 15000)]);
    expect(owing.risk.debtToIncomeRatio, closeTo(15000 / 80000, 1e-9), reason: 'on the usual 80,000 before payday');
  });

  test('A7 the pace against a Food budget leaves out unbudgeted rent', () async {
    final day1 = DateTime(2026, 12, 1);
    final report = await run([
      tx('income', salary, 80000, day1), tx('expense', rent, 20000, day1), tx('expense', food, 100, day1),
    ], day1, budgets: [const Budget(id: 1, categoryId: food, month: '2026-12', limitAmount: 6200)]);
    expect(report.velocity.paceDriftPercentage, closeTo(-50, 1e-9), reason: '100 a day against 200 a day');
    expect(report.velocity.isAheadOfPace, isFalse);
    expect(report.velocity.dailyBurnRate, 20100, reason: 'the burn rate still counts all spending');
    expect(report.risk.overspendingProbability, lessThan(0.8));
  });

  test('A7 an overall cap alone is set against all budget-eligible spending', () async {
    final day1 = DateTime(2026, 12, 1);
    final report = await run([tx('income', salary, 80000, day1), tx('expense', food, 20000, DateTime(2026, 12, 4))],
        DateTime(2026, 12, 10), budgets: [const Budget(id: 1, categoryId: overall, month: '2026-12', limitAmount: 31000)]);
    expect(report.velocity.paceDriftPercentage, closeTo(100, 1e-9), reason: '2,000 a day against 1,000 a day');
    expect(report.insights.singleWhere((i) => i.title.startsWith('Drift Warning')).impactAmount,
        closeTo(20000 / 10 * 31 - 31000, 0.01));
  });

  group('R1 an overall cap with a category budget counts the spending once', () {
    test('the pace and the drift warning are set against the cap alone', () async {
      // Usual month: 38,000 in all, Food 25,000 of it on the 15th and rent 13,000 on the 20th.
      final report = await run([
        for (var month = 9; month <= 11; month++) ...[
          tx('income', salary, 80000, DateTime(2026, month, 1)),
          tx('expense', food, 25000, DateTime(2026, month, 15)),
          tx('expense', rent, 13000, DateTime(2026, month, 20)),
        ],
        tx('income', salary, 80000, DateTime(2026, 12, 1)),
        tx('expense', food, 2000, DateTime(2026, 12, 3)),
      ], DateTime(2026, 12, 5), budgets: [
        const Budget(id: 1, categoryId: overall, month: '2026-12', limitAmount: 42000),
        const Budget(id: 2, categoryId: food, month: '2026-12', limitAmount: 20000),
      ]);
      expect(titles(report), isNot(contains(startsWith('Drift Warning'))),
          reason: 'all spending is on course for 2,000 + 38,000 = 40,000, inside the 42,000 cap');
      expect(report.velocity.paceDriftPercentage, closeTo((2000 / 5 - 42000 / 31) / (42000 / 31) * 100, 1e-9),
          reason: '2,000 against the cap, not 2,000 + 2,000 against 62,000');
    });

    /// Food spending on 3 December against an overall cap of [cap] and Food 20,000, on the 5th.
    Future<OrchestratorContext> analysed(double foodSpent, double cap) async {
      final context = OrchestratorContext(FinancialSnapshot(
        transactions: [tx('expense', food, foodSpent, DateTime(2026, 12, 3))], categories: categories,
        budgets: [
          Budget(id: 1, categoryId: overall, month: '2026-12', limitAmount: cap),
          const Budget(id: 2, categoryId: food, month: '2026-12', limitAmount: 20000),
        ],
        goals: const [], debts: const [], accounts: [bank(200000)], selectedMonth: '2026-12',
        selectedDate: DateTime(2026, 12, 5),
      ));
      context.expenseAnalysis = await ExpenseAnalyzer().execute(context);
      await BudgetAnalyzer().execute(context);
      return context;
    }

    test('an overspend inside the cap lowers budget compliance once', () async {
      final context = await analysed(45000, 40000);
      expect(context.totalBudgetLimits, 40000);
      expect(context.budgetedSpent, 45000);
      // Food is 25,000 over, which holds the cap's 5,000: 25,000 of 40,000, not 30,000 of 60,000.
      expect(context.budgetCompliance, closeTo(37.5, 1e-9));
    });

    test('the projected balance takes off what is left of the cap only', () async {
      final context = await analysed(2000, 40000);
      await SpendingPredictor().execute(context);
      final trend = await CashFlowPredictor().execute(context);
      expect(trend['2026-12-31'], closeTo(200000 - 38000, 0.01), reason: 'not the 18,000 left of Food as well');
    });

    test('an overall cap of 0 is no cap: the Food budget is measured alone', () async {
      final context = await analysed(2000, 0);
      expect(context.totalBudgetLimits, 20000);
      expect(context.budgetedSpent, 2000);
    });
  });

  test('A8 an EMI edit is never answered with the report from before it', () async {
    final rows = paidAtMonthEnd();
    final day = DateTime(2026, 12, 10);
    final before = await run(rows, day, debts: [carLoan(300000, 40000)]);
    final after = await run(rows, day, debts: [carLoan(300000, 5000)]);
    expect(titles(before), contains('Dangerous Debt Ratio'));
    expect(after.risk.debtToIncomeRatio, closeTo(5000 / 80000, 1e-9));
    expect(titles(after), isNot(contains('Dangerous Debt Ratio')));
  });

  test('A13 the most urgent insight comes first', () async {
    // Salary 50,000 in, 47,500 spent (5% saved), 1,20,000 of cash: about 2.5 months of runway.
    final day = DateTime(2026, 12, 25);
    final report = await run([
      tx('income', salary, 50000, DateTime(2026, 12, 1)), tx('expense', food, 47500, DateTime(2026, 12, 2)),
    ], day, cash: 120000);
    expect(titles(report), containsAll(['Low Cash Runway', 'Savings Deficit']));
    expect(report.insights.first.priority, 'high');
    expect(titles(report).indexOf('Savings Deficit'), lessThan(titles(report).indexOf('Low Cash Runway')));
  });

  group('A2 C3 the purchase check counts spendable cash, and goal money only for a shortfall', () {
    final emergency = SavingsGoal(id: 1, name: 'UAT_Emergency Fund', targetAmount: 100000, currentAmount: 50000,
        color: 'FFFFFF', icon: 'x', createdAt: DateTime(2026, 1, 1));
    Future<MoneyIntelligenceReport> simulate(double amount, List<Account> accounts) =>
        MoneyIntelligenceOrchestrator.instance.orchestrate(FinancialSnapshot(
          transactions: paidAtMonthEnd(), categories: categories, budgets: const [], goals: [emergency],
          debts: const [], accounts: accounts, selectedMonth: '2026-12', selectedDate: DateTime(2026, 12, 10),
        ), simulatedPurchaseAmount: amount);

    test('5,000 out of 30,000 of cash leaves the 50,000 goal untouched', () async {
      final p = (await simulate(5000, [bank(30000)])).purchase;
      expect(p.isApproved, isTrue);
      expect(p.isSavingsGoalAffected, isFalse);
      expect(p.postPurchaseEmergencyFund, 50000);
      expect(p.explanation, contains('25000 cash'));
    });

    test('40,000 needs 10,000 of the goal, and more than cash plus goal is a plain No', () async {
      final short = (await simulate(40000, [bank(30000)])).purchase;
      expect(short.isApproved, isFalse);
      expect(short.isSavingsGoalAffected, isTrue);
      expect(short.postPurchaseEmergencyFund, 40000);
      expect(short.explanation, contains('emergency fund by ${CurrencyFormatter.symbol}10000'));

      final over = (await simulate(90000, [bank(30000)])).purchase;
      expect(over.isApproved, isFalse);
      expect(over.postPurchaseEmergencyFund, 0);
      expect(over.explanation, contains('exceeds your total cash balance today by ${CurrencyFormatter.symbol}60000'));
    });

    test('V5 right after payday the recovery time uses a usual month of savings', () async {
      // Usual month: 80,000 in, 44,000 out, so 36,000 saved. On the 2nd: salary in, 2,000 spent.
      final rows = [...paidAtMonthEnd(), tx('income', salary, 80000, DateTime(2026, 12, 1)),
          tx('expense', food, 2000, DateTime(2026, 12, 2))];
      final p = (await MoneyIntelligenceOrchestrator.instance.orchestrate(FinancialSnapshot(
        transactions: rows, categories: categories, budgets: const [], goals: const [], debts: const [],
        accounts: [bank(200000)], selectedMonth: '2026-12', selectedDate: DateTime(2026, 12, 2),
      ), simulatedPurchaseAmount: 50000)).purchase;
      // 80,000 less (2,000 so far + 44,000 usually spent after the 2nd) = 34,000 a month.
      expect(p.budgetRecoveryDays, (50000 / (34000 / 30.43)).round());
    });

    test('an investment account is not spendable cash', () async {
      final zerodha = Account(id: 2, name: 'UAT_Zerodha', type: 'Investment', balance: 200000, icon: 'x',
          color: 'FFFFFF', isShared: false, createdAt: DateTime(2026, 1, 1));
      final p = (await simulate(100000, [bank(30000), zerodha])).purchase;
      expect(p.isApproved, isFalse);
      expect(p.explanation, contains('exceeds your total cash balance today by ${CurrencyFormatter.symbol}70000'));
    });
  });
}
