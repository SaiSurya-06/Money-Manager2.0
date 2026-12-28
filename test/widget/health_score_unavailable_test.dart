import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/pages/dashboard/widgets/summary_cards.dart';
import 'package:money_manager/pages/more/widgets/health_score_component.dart';
import 'package:money_manager/providers/accounts_provider.dart';
import 'package:money_manager/providers/analytics_provider.dart';
import 'package:money_manager/providers/auth_provider.dart';
import 'package:money_manager/providers/categories_provider.dart';
import 'package:money_manager/providers/transactions_provider.dart';
import 'package:money_manager/widgets/common/analytics_load_guard.dart';

import 'ledger_widget_support.dart';

class _Fixed extends AnalyticsNotifier {
  _Fixed(super.ref, AnalyticsState fixed) {
    state = fixed;
  }

  @override
  void refreshAnalytics() {}
}

/// Loaded figures (a null score then means no records), or a failed first load.
AnalyticsState _figures({bool failed = false}) => AnalyticsState(
      monthlyData: const [],
      categoryData: const [],
      netWorthData: const [],
      hasData: !failed,
      errorMessage: failed ? 'Your figures could not be loaded.' : null,
    );

void main() {
  Future<void> dashboardCard(WidgetTester tester, double? score, {bool failed = false}) async {
    tester.view.physicalSize = const Size(1400, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        authProvider.overrideWith((ref) => TestAuth()),
        // The card reads the analytics state, so stub the ledger it listens to, as day5 does.
        accountsProvider.overrideWith((_) => TestAccounts([testBank()])),
        categoriesProvider.overrideWith((ref) => TestCategories(ref, [testFood])),
        transactionsProvider.overrideWith((ref) => TestTransactions(ref, const [])),
        analyticsProvider.overrideWith((ref) => _Fixed(ref, _figures(failed: failed))),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: SummaryCards(
              totalBalance: 92192.07, monthlyIncome: 80000, monthlyExpenses: 30000,
              netSavings: 50000, healthScore: score, currency: 'INR', isLoading: false,
            ),
          ),
        ),
      ),
    ));
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('the dashboard card says Unavailable when the figures failed to load', (tester) async {
    await dashboardCard(tester, null, failed: true);
    expect(find.text('Unavailable'), findsOneWidget);
    expect(find.text('--'), findsOneWidget);
    for (final invented in ['100', '0', 'Excellent', 'Critical']) {
      expect(find.text(invented), findsNothing);
    }
  });

  testWidgets('with no records the dashboard card asks for them instead of an error (AN-14)', (tester) async {
    await dashboardCard(tester, null);
    expect(find.text('Add income and spending to get a score'), findsOneWidget);
    expect(find.text('Unavailable'), findsNothing);
    expect(find.text('--'), findsOneWidget);
    for (final invented in ['100', '0', 'Excellent', 'Critical']) {
      expect(find.text(invented), findsNothing);
    }
  });

  testWidgets('the dashboard card shows a calculated score', (tester) async {
    await dashboardCard(tester, 72);
    expect(find.text('72'), findsOneWidget);
    expect(find.text('Good'), findsOneWidget);
    expect(find.text('Unavailable'), findsNothing);
  });

  testWidgets('a failed first load says the score is unavailable', (tester) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [analyticsProvider.overrideWith((ref) => _Fixed(ref, _figures(failed: true)))],
      child: const MaterialApp(
        home: Scaffold(body: AnalyticsLoadGuard(child: Text('figures'))),
      ),
    ));
    expect(find.text('The health score is unavailable.'), findsOneWidget);
    expect(find.text('figures'), findsNothing);
  });

  group('assistant', () {
    Future<void> card(WidgetTester tester, Map<String, dynamic> data) => tester.pumpWidget(
        MaterialApp(home: Scaffold(body: Center(child: HealthScoreComponent(data: data)))));

    testWidgets('shows the calculated score and no other scores', (tester) async {
      await card(tester, {'overallScore': 72.0, 'source': 'financial_health'});
      expect(find.text('72'), findsOneWidget);
      for (final label in ['Savings', 'Budget', 'Emergency']) {
        expect(find.text(label), findsNothing);
      }
    });

    testWidgets('says unavailable when there is no score', (tester) async {
      await card(tester, {'overallScore': null, 'source': 'financial_health'});
      expect(find.text('Health score unavailable'), findsOneWidget);
      expect(find.text('0'), findsNothing);
    });

    testWidgets('does not show a score saved by an older build', (tester) async {
      await card(tester, {'overallScore': 88.0, 'savingsScore': 100.0, 'budgetScore': 64.0});
      expect(find.text('Health score unavailable'), findsOneWidget);
      expect(find.text('88'), findsNothing);
    });

    test('scores are removed from text saved by an older build', () {
      expect(withoutLegacyScores('Your overall Health Score is **88/100**. Rent rose.'),
          'Your overall Health Score is unavailable. Rent rose.');
      expect(
          withoutLegacyScores('Summary:\n- **Savings Rate**: 100.0%\n- **Net Worth**: 5'),
          'Summary:\n- **Net Worth**: 5');
    });
  });
}
