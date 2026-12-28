import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:money_manager/models/budget.dart';
import 'package:money_manager/pages/analytics/trend_analytics_page.dart';
import 'package:money_manager/pages/analytics/widgets/budgets_tab.dart';
import 'package:money_manager/pages/analytics/widgets/trends_tab.dart';
import 'package:money_manager/providers/accounts_provider.dart';
import 'package:money_manager/providers/analytics_provider.dart';
import 'package:money_manager/providers/auth_provider.dart';
import 'package:money_manager/providers/categories_provider.dart';
import 'package:money_manager/providers/debts_provider.dart';
import 'package:money_manager/providers/savings_goals_provider.dart';
import 'package:money_manager/providers/transactions_provider.dart';

import '../widget/ledger_widget_support.dart';

/// AN-10: the Trends tab's six-month chart names each month once on a phone-width screen.
/// Without a set interval fl_chart steps half a month there, so each name showed twice.
/// Disposable INR data.
class _Analytics extends AnalyticsNotifier {
  _Analytics(super.ref) {
    state = AnalyticsState(monthlyData: const [], categoryData: const [], netWorthData: const [], hasData: true);
  }

  @override
  void refreshAnalytics() {}
}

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

void main() {
  test('the Cumulative Budget Usage axis draws no end label on top of the gridline next to it', () {
    expect([for (final v in [0.0, 50.0, 100.0, 150.0, 154.0]) budgetAxisLabelShown(v, 50)],
        [true, true, true, true, false]);
    expect(budgetAxisLabelShown(37.5, 12.5), isTrue);
  });

  testWidgets('AN-10 each month is named once under the Trends chart at 360 dp', (tester) async {
    tester.view.physicalSize = const Size(720, 1600); // 360 x 800 dp
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final now = DateTime.now();
    await tester.pumpWidget(ProviderScope(
      overrides: [
        authProvider.overrideWith((ref) => TestAuth()),
        accountsProvider.overrideWith((_) => TestAccounts([testBank()])),
        categoriesProvider.overrideWith((ref) => TestCategories(ref, [testFood])),
        transactionsProvider.overrideWith((ref) => TestTransactions(ref, [
              testExpense(1, 'UAT_Groceries', date: DateTime(now.year, now.month - 2, 3), amount: 4000),
              testExpense(2, 'UAT_Groceries', date: DateTime(now.year, now.month, 1), amount: 2500),
            ])),
        debtsProvider.overrideWith((ref) => _Debts(ref)),
        savingsGoalsProvider.overrideWith((ref) => _Goals(ref)),
        analyticsProvider.overrideWith((ref) => _Analytics(ref)),
        currentMonthBudgetsProvider.overrideWith((ref) async => (budgets: <Budget>[], limitMinor: 0)),
      ],
      child: const MaterialApp(
        home: Scaffold(body: SingleChildScrollView(padding: EdgeInsets.all(16), child: TrendsTab())),
      ),
    ));
    await tester.pump(const Duration(seconds: 1));

    expect(tester.takeException(), isNull, reason: 'the tab builds without a framework error');
    for (var back = 5; back >= 0; back--) {
      final month = DateFormat('MMM').format(DateTime(now.year, now.month - back));
      expect(find.text(month), findsOneWidget, reason: month);
    }
  });
}
