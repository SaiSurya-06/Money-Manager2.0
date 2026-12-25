import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/pages/budgets/budgets_page.dart';
import 'package:money_manager/pages/more/chatbot_page.dart';
import 'package:money_manager/pages/dashboard/dashboard_page.dart';
import 'package:money_manager/pages/analytics/trend_analytics_page.dart' show safeToSpendTodayProvider;
import 'package:money_manager/pages/dashboard/widgets/calendar_widget.dart';
import 'package:money_manager/pages/dashboard/widgets/today_summary_card.dart';
import 'package:money_manager/providers/accounts_provider.dart';
import 'package:money_manager/providers/analytics_provider.dart';
import 'package:money_manager/providers/auth_provider.dart';
import 'package:money_manager/providers/categories_provider.dart';
import 'package:money_manager/providers/money_intelligence_provider.dart';
import 'package:money_manager/providers/planning_state_provider.dart';
import 'package:money_manager/providers/transactions_provider.dart';
import 'package:money_manager/core/analytics/models/money_intelligence_report.dart';

import 'ledger_widget_support.dart';

/// Day 5 screens (#60 #63 #95 #116) on disposable INR rows.
class _Report implements MoneyIntelligenceReport {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Analytics extends AnalyticsNotifier {
  _Analytics(super.ref, AnalyticsState initial) {
    state = initial;
  }

  @override
  void refreshAnalytics() {}

  void publish(AnalyticsState next) => state = next;
}

AnalyticsState _figures({bool isLoading = false, bool hasData = true}) => AnalyticsState(
      monthlyData: [],
      categoryData: [],
      netWorthData: [],
      monthlyIncome: 50000,
      monthlyExpenses: 1234.56,
      isLoading: isLoading,
      hasData: hasData,
    );

void main() {
  assistantHistoryTests();
  test('#60 Money Map spinner shows only before this month has figures', () {
    final month = DateTime.now().toIso8601String().substring(0, 7);
    final planning = PlanningState(selectedMonth: month);
    final done = planning.copyWith(isCompleted: true, isLoading: false);
    MoneyIntelligenceState intel({Object? report, String? reportMonth, bool loading = false, String? selected}) =>
        MoneyIntelligenceState(
          report: report as MoneyIntelligenceReport?,
          reportMonth: reportMonth,
          selectedMonth: selected ?? month,
          isLoading: loading,
        );
    final report = _Report();

    expect(moneyMapShowsSpinner(done, intel(loading: true)), isTrue, reason: 'nothing yet');
    expect(moneyMapShowsSpinner(done, intel(report: report, reportMonth: month, loading: true)), isFalse,
        reason: 'a recalculation keeps the tabs');
    expect(moneyMapShowsSpinner(done.copyWith(isLoading: true), intel(report: report, reportMonth: month)), isFalse,
        reason: 'a planning reload keeps the tabs');
    expect(moneyMapShowsSpinner(planning.copyWith(isLoading: true), intel(report: report, reportMonth: month)), isTrue,
        reason: 'a new month resets planning');
    expect(
        moneyMapShowsSpinner(done,
            intel(report: report, reportMonth: '2020-01', loading: true, selected: month)),
        isTrue,
        reason: 'the previous month figures stay hidden');
    expect(moneyMapShowsSpinner(done, intel(report: report, reportMonth: month)), isFalse);
    // A failed recalculation leaves last month's report behind: no spinner, but no old figures either.
    final stale = intel(report: report, reportMonth: '2020-01', selected: month);
    expect(moneyMapShowsSpinner(done, stale), isFalse);
    expect(stale.currentReport, isNull);
    expect(intel(report: report, reportMonth: month).currentReport, same(report));
  });

  group('dashboard', () {
    late _Analytics analytics;

    Future<void> open(WidgetTester tester, AnalyticsState initial) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(600, 500);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      await tester.pumpWidget(ProviderScope(
        overrides: [
          accountsProvider.overrideWith((_) => TestAccounts([testBank()])),
          categoriesProvider.overrideWith((ref) => TestCategories(ref, [testFood])),
          authProvider.overrideWith((_) => TestAuth()),
          transactionsProvider.overrideWith((ref) => TestTransactions(ref, [testExpense(1, 'UAT_Row')])),
          analyticsProvider.overrideWith((ref) => analytics = _Analytics(ref, initial)),
          // Budgets come from the database, which these tests do not open.
          safeToSpendTodayProvider.overrideWithValue((amount: 1500.0, hasLimit: true, capped: false)),
        ],
        child: MaterialApp(theme: ThemeData.dark(), home: const DashboardPage()),
      ));
      // Placeholders and chart animations never settle, so advance by fixed time.
      await tester.pump(const Duration(seconds: 2));
    }

    testWidgets('#63 a refresh updates figures in place; only the first load shows placeholders', (tester) async {
      await open(tester, _figures(isLoading: true, hasData: false));
      expect(find.byType(TodaySummaryCard), findsNothing, reason: 'first load: placeholders');

      analytics.publish(_figures());
      await tester.pump(const Duration(seconds: 2));
      expect(find.byType(TodaySummaryCard), findsOneWidget);
      expect(find.text('SAFE TO SPEND TODAY'), findsOneWidget, reason: 'shown with the net worth');
      expect(find.byTooltip('Quick add by typing'), findsOneWidget);
      expect(find.byTooltip('Add transaction'), findsNothing, reason: 'the full form opens from the Ledger');

      analytics.publish(_figures(isLoading: true));
      await tester.pump();
      expect(find.byType(TodaySummaryCard), findsOneWidget, reason: 'a refresh keeps the cards');
      expect(tester.takeException(), isNull);
    });

    testWidgets('#95 reversing scroll direction rebuilds only the add button', (tester) async {
      var calendarBuilds = 0;
      debugOnRebuildDirtyWidget = (element, builtOnce) {
        if (element.widget is CalendarWidget) calendarBuilds++;
      };
      addTearDown(() => debugOnRebuildDirtyWidget = null);
      await open(tester, _figures());
      final scroll = find.byType(SingleChildScrollView).first;
      calendarBuilds = 0;

      double opacity() => tester.widget<AnimatedOpacity>(find.byType(AnimatedOpacity).first).opacity;
      expect(opacity(), 1.0);
      await tester.drag(scroll, const Offset(0, -150));
      await tester.pump(const Duration(seconds: 1));
      expect(opacity(), 0.0, reason: 'the button hides while scrolling down');
      await tester.drag(scroll, const Offset(0, 150));
      await tester.pump(const Duration(seconds: 1));
      expect(opacity(), 1.0, reason: 'and returns when scrolling back');
      expect(calendarBuilds, 0, reason: 'the calendar is not rebuilt by the direction change');
    });
  });

  testWidgets('#116 a day tap reads that day from the calendar map', (tester) async {
    final day = DateTime(DateTime.now().year, DateTime.now().month, 10);
    await tester.pumpWidget(ProviderScope(
      overrides: [authProvider.overrideWith((_) => TestAuth())],
      child: MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          body: SingleChildScrollView(
            child: CalendarWidget(transactions: [
              testExpense(1, 'UAT_Tenth', date: day, amount: 123.45),
              testExpense(2, 'UAT_Other', date: day.add(const Duration(days: 1))),
            ]),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('10').first);
    await tester.pumpAndSettle();
    expect(find.text('UAT_Tenth'), findsOneWidget);
    expect(find.text('UAT_Other'), findsNothing);
  });
}

void assistantHistoryTests() {
  test('#73 a saved chart is rebuilt from the values stored with the answer, without any query', () {
    final pie = chatChartFromSaved({
      'type': 'pie',
      'shares': {'UAT_Food': 1234.56, 'UAT_Rent': 20000.0},
    }, '₹');
    expect(pie, isA<ChatPieChart>());
    expect((pie as ChatPieChart).categoryShares, {'UAT_Food': 1234.56, 'UAT_Rent': 20000.0});

    final bar = chatChartFromSaved({
      'type': 'bar', 'val1': 1234.56, 'val2': 200.05, 'label1': 'Dec', 'label2': 'Nov',
    }, '₹');
    expect(bar, isA<ChatBarChart>());
    expect((bar as ChatBarChart).val1, 1234.56);
    expect(bar.val2, 200.05);

    expect(chatChartFromSaved(null, '₹'), isNull, reason: 'older rows have no saved values');
    expect(chatChartFromSaved({'type': 'pie', 'shares': <String, double>{}}, '₹'), isNull);
    expect(chatChartFromSaved({'type': 'bar', 'val1': 'x'}, '₹'), isNull, reason: 'a damaged row is skipped');
  });
}
