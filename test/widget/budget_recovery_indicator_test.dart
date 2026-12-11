import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/core/analytics/daily_budget_calculator.dart';
import 'package:money_manager/core/theme/app_theme.dart';
import 'package:money_manager/pages/budgets/widgets/money_map_overview.dart';

void main() {
  DailyBudgetMonthSummary summary({required int spentDay1, int budget = 1500000}) {
    // June 2026 (30 days), 500/day, reference day 1.
    final days = <DailyBudgetDay>[];
    for (var d = 1; d <= 30; d++) {
      final isToday = d == 1;
      final spent = isToday ? spentDay1 : 0;
      days.add(DailyBudgetDay(
        date: DateTime(2026, 6, d), dayNumber: d, baseAllowanceMinor: 50000,
        carriedInMinor: 0, availableMinor: 50000, actualSpentMinor: spent,
        carriedOutMinor: isToday ? 50000 - spent : 0,
        status: isToday ? (spent > 50000 ? 'over' : 'under') : 'future',
        transactions: const [],
      ));
    }
    return DailyBudgetMonthSummary(
      totalBudgetMinor: budget, totalSpentMinor: spentDay1,
      netRolloverBalanceMinor: 50000 - spentDay1, totalDays: 30, currentDay: 1, days: days,
    );
  }

  Future<void> pump(WidgetTester tester, DailyBudgetMonthSummary s, {bool dark = false}) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 740);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
      theme: dark ? AppTheme.darkTheme : AppTheme.lightTheme,
      home: Scaffold(
        body: SingleChildScrollView(
          child: MoneyMapOverview(
            summary: s, currency: 'INR', incomeMinor: 5000000, allocatedMinor: 3000000,
            currentMonth: true, futureMonth: false,
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  for (final dark in [false, true]) {
    testWidgets('shows recovery indicator only when overspent (dark=$dark)', (tester) async {
      await pump(tester, summary(spentDay1: 180000), dark: dark); // -1,300
      expect(find.text('Budget recovery in 3 days'), findsOneWidget);
      expect(find.textContaining('Overspent by'), findsOneWidget);
      expect(find.text('Overspent by ₹1,300.00'), findsOneWidget);
      expect(find.textContaining('Available on 4 Jun'), findsOneWidget);
      expect(find.text('Assumes no additional spending.'), findsOneWidget);

      await tester.tap(find.byTooltip('How recovery is calculated'));
      await tester.pumpAndSettle();
      expect(find.text('Budget recovery'), findsOneWidget);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();

      await pump(tester, summary(spentDay1: 50000), dark: dark); // exactly zero
      expect(find.textContaining('Budget recovery'), findsNothing);
      await pump(tester, summary(spentDay1: 10000), dark: dark); // positive
      expect(find.textContaining('Budget recovery'), findsNothing);
    });
  }

  testWidgets('deficit beyond remaining allocations shows the no-recovery message', (tester) async {
    await pump(tester, summary(spentDay1: 2000000));
    expect(find.text('Budget will not recover within this month at the current allocation.'),
        findsOneWidget);
  });
}
