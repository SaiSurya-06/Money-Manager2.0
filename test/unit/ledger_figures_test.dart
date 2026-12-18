import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/core/analytics/ai_analyst.dart';
import 'package:money_manager/core/analytics/analyzers/budget_analyzer.dart';
import 'package:money_manager/core/analytics/analyzers/health_calculator.dart';
import 'package:money_manager/core/analytics/analyzers/income_analyzer.dart';
import 'package:money_manager/core/analytics/analyzers/stability_analyzer.dart';
import 'package:money_manager/core/analytics/analyzers/subscription_analyzer.dart';
import 'package:money_manager/core/analytics/capability.dart';
import 'package:money_manager/core/analytics/financial_snapshot.dart';
import 'package:money_manager/core/analytics/goal_odds.dart';
import 'package:money_manager/core/services/blueprint_pdf_service.dart';
import 'package:money_manager/core/services/diagnostic_pdf_service.dart';
import 'package:money_manager/core/services/monthly_pdf_report_service.dart';
import 'package:money_manager/models/budget.dart';
import 'package:money_manager/models/category.dart';
import 'package:money_manager/models/diagnostic_profile.dart';
import 'package:money_manager/models/diagnostic_report.dart';
import 'package:money_manager/models/savings_goal.dart';
import 'package:money_manager/models/transaction.dart';
import 'package:money_manager/pages/analytics/widgets/lifestyle_inflation_tab.dart';
import 'package:money_manager/pages/analytics/widgets/merchants_tags_tab.dart';
import 'package:money_manager/pages/dashboard/widgets/chart_section.dart';
import 'package:money_manager/providers/analytics_provider.dart';

/// Audit v2 No. 52, 53, 55, 62, 64, 65, 69, 70, 94, 95, 96, 106, 117: the figures behind the
/// analytics, report and PDF screens, on disposable INR data. Dates are fixed, so nothing here
/// depends on the day the test runs.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final created = DateTime(2027, 1, 1);

  Transaction row(int id, double amount, DateTime date,
          {int cat = 1,
          String type = 'expense',
          String title = 'UAT row',
          int? parent,
          bool budget = true,
          String tags = '',
          String? note,
          String recurrence = 'none'}) =>
      Transaction(
        id: id, accountId: 1, categoryId: cat, title: title, amount: amount, type: type,
        date: date, parentId: parent, isBudgetIncluded: budget, tags: tags, note: note,
        recurrence: recurrence, isPrivate: false, createdAt: created,
      );

  Category category(int id, String name, {String type = 'expense'}) =>
      Category(id: id, name: name, icon: 'x', color: '000000', isDefault: false, type: type);

  FinancialSnapshot snapshot(List<Transaction> rows, {String month = '2027-02'}) => FinancialSnapshot(
        transactions: rows, categories: [category(1, 'Food')], budgets: const [], goals: const [],
        debts: const [], accounts: const [], selectedMonth: month, selectedDate: DateTime(2027, 2, 10),
      );

  final feb = DateTime(2027, 2, 10);

  group('#62 budget report compares like with like', () {
    test('people, unbudgeted spending and entries excluded from budgets are kept apart', () {
      final figures = BudgetReportFigures.compute(
        transactions: [
          row(1, 1000, feb), // Food, budgeted
          row(2, 400, feb, budget: false), // Food, excluded from budgets
          row(3, 250, feb, cat: 3), // person
          row(4, 300, feb, cat: 2), // Other, no budget
          row(5, 999, DateTime(2027, 3, 1)), // next month
        ],
        budgets: const [Budget(categoryId: 1, month: '2027-02', limitAmount: 5000)],
        categories: [category(1, 'Food'), category(2, 'Other'), category(3, 'Asha', type: 'person')],
        year: 2027,
        month: 2,
      );
      expect(figures.spentByCatMinor, {1: 100000, 2: 30000});
      expect(figures.plannedMinor, 500000);
      expect(figures.comparedSpentMinor, 100000);
      expect(figures.unbudgetedMinor, 30000);
      expect(figures.excludedCount, 1);
      expect(figures.excludedMinor, 40000);
    });
  });

  group('#64 budget spending by day', () {
    test('only this month, budget-included rows count and a split counts by part', () {
      final rows = [
        row(1, 100, DateTime(2027, 2, 3)),
        row(2, 50, DateTime(2027, 2, 3), budget: false),
        row(3, 20, DateTime(2027, 2, 5)),
        row(4, 70, DateTime(2027, 3, 1)),
        row(5, 90, DateTime(2027, 2, 7), cat: 2), // split parent in another category
        row(6, 60, DateTime(2027, 2, 7), parent: 5),
        row(7, 30, DateTime(2027, 2, 7), cat: 2, parent: 5),
        row(8, 40, DateTime(2027, 2, 9), type: 'income'),
      ];
      expect(budgetSpentByDay(rows, 1, '2027-02'), {3: 10000, 5: 2000, 7: 6000});
      expect(budgetSpentMinor(rows, 1, '2027-02'), 18000);
      expect(budgetSpentMinor(rows, 2, '2027-02'), 3000);
    });
  });

  group('#69 lifestyle comparison covers the same stretch of each period', () {
    final now = DateTime(2027, 3, 10);
    final rows = [
      row(1, 100, DateTime(2027, 2, 5)),
      row(2, 200, DateTime(2027, 2, 20)), // after the 10th, left out
      row(3, 50, DateTime(2026, 1, 5)),
      row(4, 60, DateTime(2026, 3, 9)),
      row(5, 70, DateTime(2026, 3, 11)), // after the 10th, left out
      row(6, 80, DateTime(2026, 4, 1)), // after this month in the year, left out
    ];

    test('a month is compared up to the same day', () {
      expect(lifestyleSpendIn(rows, 1, now, 2027, 2, wholeYear: false), 100);
    });

    test('a year is compared up to the same date', () {
      expect(lifestyleSpendIn(rows, 1, now, 2026, 3, wholeYear: true), 110);
    });
  });

  group('#70 goal odds share the surplus between open goals', () {
    final now = DateTime(2027, 1, 15);
    SavingsGoal goal(int id) => SavingsGoal(
        id: id, name: 'Goal $id', targetAmount: 80000, targetDate: DateTime(2028, 1, 15),
        color: '000000', icon: 'x', createdAt: created);

    test('one goal fed by 10,000 a month reaches 80,000 in a year; two share it and do not', () {
      final one = GoalOdds.simulate([goal(1)], [10000], 10000, now: now, random: math.Random(7));
      expect(one[1], 1.0);
      final two = GoalOdds.simulate([goal(1), goal(2)], [10000], 10000, now: now, random: math.Random(7));
      expect(two[1], 0.0);
      expect(two[2], 0.0);
    });

    test('the cache key changes with the inputs and not otherwise', () {
      expect(GoalOdds.inputsKey([goal(1)], [10000], 5), GoalOdds.inputsKey([goal(1)], [10000], 5));
      expect(GoalOdds.inputsKey([goal(1)], [10000], 5), isNot(GoalOdds.inputsKey([goal(1)], [10000], 6)));
      expect(GoalOdds.inputsKey([goal(1)], [10000], 5), isNot(GoalOdds.inputsKey([goal(1), goal(2)], [10000], 5)));
    });
  });

  group('#95 forecast and goals say so when there is too little to go on', () {
    test('fewer than four months give no confidence', () {
      final history = [
        for (final m in ['Nov', 'Dec', 'Jan']) MonthlyComparison(month: m, income: 5000, expense: 3000),
      ];
      final forecast = AiAnalyst.calculateForecast(history, {});
      expect(forecast.confidenceRating, 'Low');
      expect(forecast.rSquared, 0);
    });

    test('a goal with no target date is not "On Track" and has no probability', () {
      final goal = SavingsGoal(
          id: 1, name: 'Trip', targetAmount: 50000, color: '000000', icon: 'x', createdAt: created);
      final projection = AiAnalyst.projectSavingsTimeline([goal], 1000, const []).single;
      expect(projection.status, 'No target date');
      expect(projection.probability, -1);
    });
  });

  group('#96 and #53 analyzers on an empty or ordinary month', () {
    test('no income and no spending is "Not enough data", not a score', () async {
      final health = await HealthCalculator().execute(OrchestratorContext(snapshot(const [])));
      expect(health.rating, 'Not enough data');
      expect(health.confidence, 0);
    });

    test('rent is not a subscription, the gym is not unused unless marked, and nothing is invented', () async {
      final rows = [
        row(1, 20000, feb, title: 'Rent', recurrence: 'monthly'),
        row(2, 1500, feb, title: 'Gym membership'),
        row(3, 649, feb, title: 'Netflix', tags: 'unused'),
      ];
      final context = OrchestratorContext(snapshot(rows));
      final plain = await SubscriptionAnalyzer().execute(context);
      expect(plain.activeSubscriptions.map((s) => s.title), ['Gym membership', 'Netflix']);
      expect(plain.activeSubscriptions.map((s) => s.isUnused), [false, true]);
      expect((plain.totalSubscriptionSpend * 100).round(), 214900);
      expect(plain.detectedLeaks, hasLength(1), reason: 'only the one marked unused, no income to compare');

      context.incomeAnalysis =
          const IncomeAnalysis(totalIncome: 10000, incomeTransactions: [], incomeBySource: {});
      final withIncome = await SubscriptionAnalyzer().execute(context);
      expect(withIncome.detectedLeaks, hasLength(2), reason: '2,149 is over a tenth of 10,000');
    });
  });

  group('#94 income stability uses completed months only, zero months included', () {
    test('a missing month lowers stability and the running month is ignored', () async {
      final rows = [
        row(1, 5000, DateTime(2026, 11, 28), type: 'income'),
        row(2, 5000, DateTime(2027, 1, 28), type: 'income'),
        row(3, 100, DateTime(2027, 2, 2), type: 'income'), // the running month
      ];
      final result = await StabilityAnalyzer().execute(OrchestratorContext(snapshot(rows)));
      expect(result.incomeType, 'Seasonal');
      expect(result.stabilityScore, lessThan(50));
    });
  });

  group('#52 the snapshot key follows every edit the insights read', () {
    String key(Transaction t) => snapshot([t]).snapshotId;
    final base = row(1, 100, feb);

    test('category, type, date and budget flag each change the key', () {
      expect(key(base), key(row(1, 100, feb)));
      expect(key(base), isNot(key(row(1, 100, feb, cat: 2))));
      expect(key(base), isNot(key(row(1, 100, feb, type: 'income'))));
      expect(key(base), isNot(key(row(1, 100, DateTime(2027, 2, 11)))));
      expect(key(base), isNot(key(row(1, 100, feb, budget: false))));
    });
  });

  group('#106 small chart and label rules', () {
    test('a merchant keeps names that start with a digit and drops trailing order numbers', () {
      expect(normalizeMerchantTitle('1mg'), '1mg');
      expect(normalizeMerchantTitle('7-Eleven'), '7-eleven');
      expect(normalizeMerchantTitle('Swiggy 123'), 'swiggy');
      expect(normalizeMerchantTitle('Big Bazaar 4521 order'), 'big bazaar');
    });

    test('the net worth chart shows about four labels at any size', () {
      expect(netWorthChartInterval((min: 0.0, max: 1000.0)), 250);
      expect(netWorthChartInterval((min: -50000.0, max: 150000.0)), 50000);
      expect(netWorthChartInterval((min: 0.0, max: 3.0)), 1);
    });
  });

  group('#65 and #117 PDFs', () {
    test('the Blueprint report is a real PDF in the bundled NotoSans, which has the rupee sign', () async {
      const figures = BlueprintFigures(
        strategy: '50/30/20', income: 100000, fixedExpenses: 30000, savingsGoal: 20000,
        targetNeeds: 50000, targetWants: 30000, targetSavings: 20000,
        actualNeedsAvg: 45000.5, actualWantsAvg: 28000.25,
      );
      final bytes = await BlueprintPdfService.build(figures, '₹');
      expect(latin1.decode(bytes.sublist(0, 5)), '%PDF-');
      expect(latin1.decode(bytes, allowInvalid: true), contains('NotoSans'));
    });

    test('a long action checklist flows over more pages and does not fail', () async {
      final profile = DiagnosticProfile.empty()
          .copyWith(income: IncomeSection.empty().copyWith(monthlyBaseSalary: 50000.0));
      final report = await AiAnalyst.generateDiagnosticReport(profile);
      Future<int> pages(int items) async {
        final long = report.copyWith(checklist: [
          for (var i = 0; i < items; i++)
            ActionItem(
                priority: i + 1,
                title: 'Step ${i + 1}',
                description: 'A plain sentence that explains step ${i + 1} of the plan in full.',
                category: ActionCategory.savings),
        ]);
        final document = await DiagnosticPdfService.buildDocument(profile, long, 'INR');
        await document.save();
        return document.document.pdfPageList.pages.length;
      }

      final short = await pages(2);
      final long = await pages(80);
      expect(long, greaterThan(short));
    });
  });
}
