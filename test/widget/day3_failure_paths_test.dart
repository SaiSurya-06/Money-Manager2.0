import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/models/budget.dart';
import 'package:money_manager/pages/budgets/widgets/track_tab.dart';
import 'package:money_manager/pages/debts/debts_page.dart';
import 'package:money_manager/pages/savings/savings_goals_page.dart';
import 'package:money_manager/providers/accounts_provider.dart';
import 'package:money_manager/providers/analytics_provider.dart';
import 'package:money_manager/providers/auth_provider.dart';
import 'package:money_manager/providers/budgets_provider.dart';
import 'package:money_manager/providers/categories_provider.dart';
import 'package:money_manager/providers/debts_provider.dart';
import 'package:money_manager/providers/planning_state_provider.dart';
import 'package:money_manager/providers/savings_goals_provider.dart';
import 'package:money_manager/providers/transactions_provider.dart';

import 'ledger_widget_support.dart';

class _Budgets extends BudgetsNotifier {
  _Budgets(super.ref) {
    state = BudgetsState(
      budgets: const [Budget(id: 1, categoryId: 1, month: '2026-12', limitAmount: 8000)],
      categorySpendings: const {},
      selectedMonth: '2026-12',
    );
  }

  @override
  Future<void> loadBudgetsForMonth(String month) async {}
}

class _Planning extends PlanningStateNotifier {
  _Planning(super.ref);

  @override
  Future<void> loadPlanningMeta() async {}

  @override
  Future<void> loadWeeklyCheckins() async {}
}

/// Loads as empty; every write is the real one.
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

class _Analytics extends AnalyticsNotifier {
  _Analytics(super.ref);

  @override
  void refreshAnalytics() {}
}

void main() {
  const paths = MethodChannel('plugins.flutter.io/path_provider');

  Future<void> pump(WidgetTester tester, Widget home) async {
    // Storage is unavailable, so the real export and the real saves fail.
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(paths,
        (call) async => throw PlatformException(code: 'unavailable', message: 'storage is offline'));
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(paths, null));
    tester.view.physicalSize = const Size(1400, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        authProvider.overrideWith((ref) => TestAuth()),
        accountsProvider.overrideWith((ref) => TestAccounts([testBank()])),
        transactionsProvider.overrideWith((ref) => TestTransactions(ref, const [])),
        categoriesProvider.overrideWith((ref) => TestCategories(ref, const [testFood])),
        budgetsProvider.overrideWith((ref) => _Budgets(ref)),
        planningStateProvider.overrideWith((ref) => _Planning(ref)),
        debtsProvider.overrideWith((ref) => _Debts(ref)),
        savingsGoalsProvider.overrideWith((ref) => _Goals(ref)),
        analyticsProvider.overrideWith((ref) => _Analytics(ref)),
      ],
      child: MaterialApp(home: home),
    ));
    await settle(tester);
  }

  testWidgets('#56 a failed budget export is shown after the sheet has closed', (tester) async {
    await pump(tester, const Scaffold(body: TrackTab()));
    await tester.tap(find.byTooltip('Export Report'));
    await settle(tester);
    await tester.tap(find.text('Export as CSV Spreadsheet'));
    await settle(tester);

    expect(find.text('Export Monthly Budget Report'), findsNothing);
    expect(find.textContaining('Failed to export CSV'), findsOneWidget);
    // Plain message for the person; the exception text belongs in the log only.
    expect(find.textContaining('storage is offline'), findsNothing);
    expect(find.textContaining('PlatformException'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('#61 a failed debt save shows a plain message and keeps the form open', (tester) async {
    await pump(tester, const DebtsPage());
    await tester.tap(find.text('Add Debt / Loan'));
    await settle(tester);
    Future<void> fill(String label, String value) =>
        tester.enterText(find.widgetWithText(TextFormField, label), value);
    await fill('Name (e.g. Home Loan)', 'UAT_Loan');
    await fill('Original Debt', '100000');
    await fill('Current Balance', '80000');
    await fill('Interest Rate %', '10');
    await fill('Monthly Payment', '5000');
    await tester.ensureVisible(find.text('Track Debt'));
    await tester.tap(find.text('Track Debt'));
    await settle(tester);

    expect(find.textContaining('Failed to add debt'), findsOneWidget);
    expect(find.textContaining('storage is offline'), findsNothing);
    expect(find.text('Track Debt'), findsOneWidget);
    expect(find.text('Debt added successfully.'), findsNothing);
  });

  testWidgets('#61 a failed goal save keeps the form open and shows no raw error text', (tester) async {
    await pump(tester, const SavingsGoalsPage());
    await tester.tap(find.text('Create Savings Goal'));
    await settle(tester);
    await tester.enterText(
        find.widgetWithText(TextFormField, 'Goal Target (e.g. Vacation Fund)'), 'UAT_Goal');
    await tester.enterText(find.widgetWithText(TextFormField, 'Target Amount'), '50000');
    await tester.ensureVisible(find.text('Create Goal'));
    await tester.tap(find.text('Create Goal'));
    await settle(tester);

    expect(find.textContaining('Failed to add savings goal'), findsOneWidget);
    expect(find.textContaining('storage is offline'), findsNothing);
    expect(find.textContaining('PlatformException'), findsNothing);
    expect(find.text('Create Goal'), findsOneWidget);
    expect(find.text('Savings goal created.'), findsNothing);
  });
}

/// Fixed pumps: a toast keeps a timer running, so pumpAndSettle is not used.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 120));
  }
}
