import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/core/analytics/daily_budget_calculator.dart';
import 'package:money_manager/models/transaction.dart';
import 'package:money_manager/pages/analytics/widgets/overview_tab.dart';
import 'package:money_manager/theme/app_theme.dart';

/// MAP-2: Safe to Spend Today never offers more than the month has left once
/// spending recorded for later this month is counted. INR, figures in paise.
void main() {
  Transaction expense(DateTime date, double amount) => Transaction(
      accountId: 1, categoryId: 10, title: 'UAT_Rent', type: 'expense',
      amount: amount, date: date, createdAt: date,
      isBudgetIncluded: true, isPrivate: false);

  test('rent entered for the 28th caps today at what the month has left', () {
    final summary = DailySpendingCalculator.calculate(
      year: 2026, month: 11, monthlyBudgetMinor: 3000000,
      transactions: [expense(DateTime(2026, 11, 28), 25000)],
      referenceDate: DateTime(2026, 11, 15),
    );
    expect(summary.today!.remainingMinor, 1500000);
    expect(summary.remainingMinor, 500000);
    expect(summary.safeTodayMinor, 500000);
  });

  test('without later-dated spending it is today\'s allowance left', () {
    final summary = DailySpendingCalculator.calculate(
      year: 2026, month: 11, monthlyBudgetMinor: 3000000,
      transactions: [expense(DateTime(2026, 11, 3), 7300)],
      referenceDate: DateTime(2026, 11, 15),
    );
    expect(summary.safeTodayMinor, 770000);
    expect(summary.remainingMinor, 2270000);
  });

  test('a month that has not started has no figure for today', () {
    final summary = DailySpendingCalculator.calculate(
      year: 2026, month: 12, monthlyBudgetMinor: 3000000,
      transactions: const [], referenceDate: DateTime(2026, 11, 15),
    );
    expect(summary.safeTodayMinor, isNull);
  });

  test('Trend Analytics words Safe to Spend Today as the Money Map does, and zero is not green', () {
    expect(safeTodayNote(0, hasLimit: false, capped: false), (subtitle: 'Set a budget or plan to see this', color: null));
    expect(safeTodayNote(0, hasLimit: true, capped: false), (subtitle: 'Nothing left to spend today', color: null));
    expect(safeTodayNote(354.84, hasLimit: true, capped: true), (subtitle: 'Keep budget compliance', color: Colors.green));
    expect(safeTodayNote(-1000, hasLimit: true, capped: false),
        (subtitle: 'Nothing left to spend today', color: AppColors.expense));
    expect(safeTodayNote(-1000, hasLimit: true, capped: true),
        (subtitle: 'Spending recorded for later this month uses the rest of this month’s budget', color: AppColors.expense));
  });
}
