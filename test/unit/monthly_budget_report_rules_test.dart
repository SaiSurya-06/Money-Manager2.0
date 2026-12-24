import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/core/analytics/daily_budget_calculator.dart';
import 'package:money_manager/core/services/monthly_pdf_report_service.dart';
import 'package:money_manager/models/budget.dart';
import 'package:money_manager/models/category.dart';
import 'package:money_manager/models/transaction.dart';

/// The budget performance PDF (MR-01, MR-02, MR-V3). Disposable INR data, amounts in rupees.
void main() {
  const categories = [
    Category(id: 2, name: 'UAT_Groceries', icon: 'x', color: '000000', isDefault: true, type: 'expense'),
    Category(id: 3, name: 'UAT_Rent', icon: 'x', color: '000000', isDefault: true, type: 'expense'),
    Category(id: 9, name: 'UAT_Ravi', icon: 'x', color: '000000', isDefault: false, type: 'person'),
  ];
  Transaction row(int id, int category, double amount, DateTime date, {int? parent}) => Transaction(
        id: id, accountId: 1, categoryId: category, title: 'UAT_$id', amount: amount,
        type: 'expense', date: date, isPrivate: false, createdAt: date, parentId: parent,
      );
  DailyBudgetMonthSummary daily(BudgetReportFigures figures, int year, int month) =>
      DailySpendingCalculator.calculate(
        year: year, month: month, monthlyBudgetMinor: figures.plannedMinor,
        transactions: figures.comparedRows, referenceDate: DateTime(year, month + 1, 0),
      );

  final november = [
    row(1, 3, 20000, DateTime(2026, 11, 1)),
    row(2, 2, 3000, DateTime(2026, 11, 3)),
    row(3, 9, 1000, DateTime(2026, 11, 4)),
  ];

  test('the daily rollover charges only the spending the summary compares', () {
    final figures = BudgetReportFigures.compute(
      transactions: november, categories: categories, year: 2026, month: 11,
      budgets: const [Budget(id: 1, categoryId: 2, limitAmount: 5000, month: '2026-11')],
    );
    final days = daily(figures, 2026, 11);

    expect(figures.comparedSpentMinor, 300000);
    expect(days.totalSpentMinor, 300000, reason: 'rent has no budget and Ravi is a person');
    expect(days.days.where((d) => d.isOverBudget), hasLength(15),
        reason: 'the 3,000 spent on the 3rd is paid back from the allowance of later days');
  });

  test('a split counts by part, dated like its parent', () {
    final figures = BudgetReportFigures.compute(
      transactions: [
        row(10, 3, 10000, DateTime(2026, 11, 8)),
        row(11, 2, 6000, DateTime(2026, 11, 8), parent: 10),
        row(12, 3, 4000, DateTime(2026, 11, 8), parent: 10),
      ],
      categories: categories, year: 2026, month: 11,
      budgets: const [Budget(id: 1, categoryId: 2, limitAmount: 9000, month: '2026-11')],
    );

    expect(daily(figures, 2026, 11).days[7].actualSpentMinor, 600000);
    expect(figures.unbudgetedMinor, 400000);
  });

  test('a month with no budget and no spending plan has nothing to compare', () {
    BudgetReportFigures figures(int fallback) => BudgetReportFigures.compute(
          transactions: november, categories: categories, year: 2026, month: 11,
          budgets: const [], fallbackSpendingBudgetMinor: fallback,
        );

    expect(figures(0).hasPlan, isFalse);
    expect(figures(3000000).hasPlan, isTrue);
  });

  test('the peak overspend is what a day spent above what it still had', () {
    final figures = BudgetReportFigures.compute(
      transactions: [row(20, 2, 5000, DateTime(2026, 12, 1)), row(21, 2, 1500, DateTime(2026, 12, 2))],
      categories: categories, year: 2026, month: 12,
      budgets: const [Budget(id: 1, categoryId: 2, limitAmount: 31000, month: '2026-12')],
    );
    final days = daily(figures, 2026, 12).days;

    expect(BudgetReportFigures.ownOverspendMinor(days[0]), 400000, reason: '5,000 against 1,000');
    expect(BudgetReportFigures.ownOverspendMinor(days[1]), 150000,
        reason: 'the deficit carried in from the 1st is not the 2nd overspending');
    expect(BudgetReportFigures.ownOverspendMinor(days[2]), 0, reason: 'nothing spent on the 3rd');
  });
}
