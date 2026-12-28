import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/pages/analytics/widgets/monthly_reports_tab.dart';
import 'package:money_manager/pages/analytics/widgets/overview_tab.dart';
import 'package:money_manager/providers/accounts_provider.dart';
import 'package:money_manager/providers/analytics_provider.dart';
import 'package:money_manager/providers/auth_provider.dart';
import 'package:money_manager/providers/categories_provider.dart';
import 'package:money_manager/providers/transactions_provider.dart';

import 'ledger_widget_support.dart';

/// Audit v2 No. 21 and 75: the Trend Analytics tabs once showed alert buttons that did nothing.
/// These tests open the real tabs and look at what is on screen instead of searching the source text.
class _Analytics extends AnalyticsNotifier {
  _Analytics(super.ref) {
    state = AnalyticsState(
        monthlyData: [], categoryData: [], netWorthData: [], isLoading: false, hasData: true);
  }

  @override
  void refreshAnalytics() {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final (name, tab) in [
    ('Overview', const OverviewTab()),
    ('Monthly Reports', const MonthlyReportsTab()),
  ]) {
    testWidgets('the $name tab offers no alert or reminder control (#21)', (tester) async {
      tester.view.physicalSize = const Size(1600, 3200);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(ProviderScope(
        overrides: [
          authProvider.overrideWith((_) => TestAuth()),
          accountsProvider.overrideWith((_) => TestAccounts([testBank()])),
          categoriesProvider.overrideWith((ref) => TestCategories(ref, [testFood])),
          transactionsProvider.overrideWith((ref) => TestTransactions(ref, [testExpense(1, 'UAT lunch')])),
          analyticsProvider.overrideWith((ref) => _Analytics(ref)),
        ],
        child: MaterialApp(home: Scaffold(body: tab)),
      ));
      await tester.pump(const Duration(seconds: 1));

      expect(tester.takeException(), isNull, reason: 'the tab builds without a framework error');
      expect(find.byType(tab.runtimeType), findsOneWidget);
      expect(find.textContaining(RegExp('Set Alert|Alert Reminder')), findsNothing);
    });
  }
}
