import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/models/budget.dart';
import 'package:money_manager/models/category.dart';
import 'package:money_manager/pages/budgets/budgets_page.dart';
import 'package:money_manager/pages/budgets/widgets/adjust_tab.dart';
import 'package:money_manager/pages/budgets/widgets/plan_tab.dart';
import 'package:money_manager/pages/budgets/widgets/track_tab.dart';
import 'package:money_manager/providers/analytics_provider.dart';
import 'package:money_manager/providers/accounts_provider.dart';
import 'package:money_manager/providers/auth_provider.dart';
import 'package:money_manager/providers/budgets_provider.dart';
import 'package:money_manager/providers/categories_provider.dart';
import 'package:money_manager/providers/debts_provider.dart';
import 'package:money_manager/providers/money_intelligence_provider.dart';
import 'package:money_manager/pages/budgets/widgets/review_tab.dart';
import 'package:money_manager/providers/planning_state_provider.dart';
import 'package:money_manager/providers/savings_goals_provider.dart';
import 'package:money_manager/providers/transactions_provider.dart';

import 'ledger_widget_support.dart';

class _Budgets extends BudgetsNotifier {
  _Budgets(super.ref) {
    state = BudgetsState(
        budgets: const [Budget(id: 1, categoryId: 1, month: '2026-12', limitAmount: 8000)],
        categorySpendings: const {1: 250.0},
        selectedMonth: '2026-12',
        hasData: true);
  }

  final months = <String>[];

  /// What every transaction change does: reload with the old figures in place.
  void startReload() => state = state.copyWith(isLoading: true);

  @override
  Future<void> loadBudgetsForMonth(String month) async {}

  @override
  void selectMonth(String month) => months.add(month);
}

class _Planning extends PlanningStateNotifier {
  _Planning(super.ref, PlanningState initial) {
    state = initial;
  }

  final months = <String>[];
  int resets = 0;
  String? failWith;

  @override
  Future<void> loadPlanningMeta() async {}

  @override
  Future<void> loadWeeklyCheckins() async {}

  @override
  Future<void> changeMonth(String month) async => months.add(month);

  @override
  Future<bool> resetPlanForMonth() async {
    resets++;
    return true;
  }

  @override
  Future<bool> commitPlanToDatabase() async {
    if (failWith == null) return true;
    state = state.copyWith(saveError: failWith);
    return false;
  }
}

class _Intel extends MoneyIntelligenceNotifier {
  _Intel(super.ref) : super(calculateOnStart: false);

  final months = <String>[];

  @override
  Future<void> selectMonth(String month) async => months.add(month);
}

class _Categories extends TestCategories {
  _Categories(super.ref, super.categories);

  int writes = 0;

  @override
  Future<int?> addCategory(Category category) async {
    writes++;
    return 99;
  }

  @override
  Future<bool> updateCategory(Category category) async {
    writes++;
    return true;
  }
}

class _Analytics extends AnalyticsNotifier {
  _Analytics(super.ref);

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

const _rent = Category(id: 2, name: 'Rent', icon: 'home', color: '1E88E5', isDefault: true, type: 'expense');
const _friend = Category(id: 3, name: 'Asha', icon: 'person', color: '1E88E5', isDefault: false, type: 'person');
const _cardPayment = Category(
    id: 4, name: 'Credit Card Payment', icon: 'credit_card', color: 'E53935', isDefault: true, type: 'expense');
const _salary = Category(id: 5, name: 'Salary', icon: 'payments', color: '4CAF50', isDefault: true, type: 'income');

void main() {
  late _Budgets budgets;
  late _Planning planning;
  late _Intel intel;
  late _Categories categories;
  late ProviderContainer container;

  Future<void> pump(
    WidgetTester tester,
    Widget home, {
    PlanningState? plan,
    List<Category> cats = const [testFood, _rent],
  }) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const paths = MethodChannel('plugins.flutter.io/path_provider');
    // Storage is unavailable, so the first-plan guide shows every time.
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        paths, (call) async => throw PlatformException(code: 'unavailable'));
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(paths, null));
    await tester.pumpWidget(ProviderScope(
      overrides: [
        authProvider.overrideWith((ref) => TestAuth()),
        accountsProvider.overrideWith((ref) => TestAccounts([testBank()])),
        transactionsProvider.overrideWith((ref) => TestTransactions(ref, const [])),
        categoriesProvider.overrideWith((ref) => categories = _Categories(ref, cats)),
        budgetsProvider.overrideWith((ref) => budgets = _Budgets(ref)),
        analyticsProvider.overrideWith((ref) => _Analytics(ref)),
        debtsProvider.overrideWith((ref) => _Debts(ref)),
        savingsGoalsProvider.overrideWith((ref) => _Goals(ref)),
        moneyIntelligenceProvider.overrideWith((ref) => intel = _Intel(ref)),
        planningStateProvider.overrideWith((ref) => planning =
            _Planning(ref, plan ?? PlanningState(selectedMonth: '2026-12', isCompleted: true))),
      ],
      child: MaterialApp(home: home),
    ));
    await tester.pump();
    container = ProviderScope.containerOf(tester.element(find.byType(MaterialApp)));
    container.read(categoriesProvider);
    container.read(budgetsProvider);
    container.read(planningStateProvider);
    container.read(moneyIntelligenceProvider);
    await tester.pumpAndSettle();
  }

  PlanningState state() => container.read(planningStateProvider);

  group('#13 a month with no plan', () {
    testWidgets('has a month picker that moves the plan, the Money Map and the budgets', (tester) async {
      await pump(tester, const BudgetsPage(), plan: PlanningState(selectedMonth: '2026-12'));
      expect(find.text("Let's Plan Your Budget"), findsOneWidget);
      expect(find.byTooltip('Select Month'), findsOneWidget);

      await tester.tap(find.byTooltip('Select Month'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Mar'));
      await tester.pump();
      await tester.tap(find.text('Select'));
      await tester.pumpAndSettle();

      expect(budgets.months, ['2026-03']);
      expect(planning.months, ['2026-03']);
      expect(intel.months, ['2026-03']);
    });

    testWidgets('cancelling the wizard lands on a page that still has the picker', (tester) async {
      await pump(tester, const BudgetsPage(), plan: PlanningState(selectedMonth: '2026-12'));
      await tester.tap(find.text("Let's Plan Your Budget"));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Skip guide'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Cancel planning'), findsOneWidget);

      await tester.tap(find.byTooltip('Cancel planning'));
      await tester.pumpAndSettle();
      expect(find.text("Let's Plan Your Budget"), findsOneWidget);
      expect(find.byTooltip('Select Month'), findsOneWidget);
    });
  });

  group('#21 the Review tab offers no reminder it cannot set', () {
    testWidgets('the Weekly Review screen shows no alert or "when August starts" control', (tester) async {
      await pump(tester, const BudgetsPage());
      await tester.tap(find.text('Review'));
      await tester.pumpAndSettle();

      expect(find.text('Weekly Review'), findsOneWidget, reason: 'the Review tab is open');
      expect(find.textContaining(RegExp('Set Alert|Alert Reminder|When August starts')), findsNothing);
    });
  });

  testWidgets('the Weekly Review asks what went wrong after a bad week only', (tester) async {
    final now = DateTime.now().toIso8601String().substring(0, 7);
    await pump(tester, const Scaffold(body: ReviewTab()), plan: PlanningState(selectedMonth: now, isCompleted: true));
    await tester.tap(find.text('😟'));
    await tester.pumpAndSettle();
    expect(find.text('What unexpected events happened?'), findsOneWidget);
    await tester.tap(find.text('😀'));
    await tester.pumpAndSettle();
    expect(find.text('Any specific drivers this week?'), findsOneWidget);
  });

  group('#34 a reload keeps the tabs on screen', () {
    for (final (name, tab) in [
      ('Track', const TrackTab()),
      ('Adjust', const AdjustTab()),
    ]) {
      testWidgets('$name keeps its widgets and shows no spinner while budgets reload', (tester) async {
        await pump(tester, Scaffold(body: tab));
        final before = tester.state(find.byType(tab.runtimeType));
        expect(find.byType(CircularProgressIndicator), findsNothing);

        budgets.startReload();
        await tester.pump();
        expect(container.read(budgetsProvider).isLoading, isTrue);
        expect(find.byType(CircularProgressIndicator), findsNothing);
        expect(tester.state(find.byType(tab.runtimeType)), same(before));
      });
    }
  });

  group('#29 #30 #32 #33 plan tab', () {
    testWidgets('#32 Reset Plan asks first and resets only when confirmed', (tester) async {
      await pump(tester, const Scaffold(body: PlanTab()));
      await tester.tap(find.text('Reset Plan'));
      await tester.pumpAndSettle();
      expect(find.text("Reset this month's plan?"), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(planning.resets, 0);

      await tester.tap(find.text('Reset Plan'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ElevatedButton, 'Reset Plan'));
      await tester.pumpAndSettle();
      expect(planning.resets, 1);
    });

    testWidgets('#33 person categories, income and Credit Card Payment are not listed', (tester) async {
      await pump(tester, const Scaffold(body: PlanTab()),
          cats: const [testFood, _rent, _friend, _cardPayment, _salary]);
      expect(find.text('Food'), findsOneWidget);
      expect(find.text('Rent'), findsOneWidget);
      expect(find.text('Asha'), findsNothing);
      expect(find.text('Credit Card Payment'), findsNothing);
      expect(find.text('Salary'), findsNothing);
    });

    testWidgets('#33 a rename is staged: the category is untouched until the plan is saved', (tester) async {
      await pump(tester, const Scaffold(body: PlanTab()));
      await tester.tap(find.byTooltip('Rename Category').first);
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, 'New Name'), 'Groceries');
      await tester.tap(find.text('Rename'));
      await tester.pumpAndSettle();

      expect(state().pendingRenames, {1: 'Groceries'});
      expect(categories.writes, 0);
      expect(container.read(categoriesProvider).categories.first.name, 'Food');
      expect(find.text('Groceries'), findsOneWidget);
      expect(find.text('Food'), findsNothing);
    });

    testWidgets('#33 Add Category is staged: nothing is written until the plan is saved', (tester) async {
      await pump(tester, const Scaffold(body: PlanTab()));
      await tester.ensureVisible(find.text('Add Category'));
      await tester.tap(find.text('Add Category'));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, 'Category Name'), 'Pet care');
      await tester.tap(find.widgetWithText(ElevatedButton, 'Add'));
      await tester.pumpAndSettle();

      expect(categories.writes, 0);
      expect(state().categoryBudgets.containsKey('Pet care'), isTrue);
      expect(state().customCategoryGroups['Pet care'], 'Wants');
      expect(find.text('Pet care'), findsOneWidget);
    });

    testWidgets('#30 a plan of three 33.33% shares can be saved', (tester) async {
      await pump(tester, const Scaffold(body: PlanTab()),
          plan: PlanningState(
              selectedMonth: '2026-12',
              isCompleted: true,
              needsPct: 33.33,
              wantsPct: 33.33,
              savingsPct: 33.33));
      final save = find.ancestor(
          of: find.text('Save Plan Changes'), matching: find.bySubtype<ElevatedButton>());
      await tester.ensureVisible(save);
      expect(tester.widget<ElevatedButton>(save).onPressed, isNotNull);
    });

    testWidgets('#29 a failed save keeps the entries on screen with the reason beside them', (tester) async {
      await pump(tester, const Scaffold(body: PlanTab()),
          plan: PlanningState(selectedMonth: '2026-12', isCompleted: true, categoryBudgets: const {'Food': 8123}));
      planning.failWith = 'The disk is full.';
      final save = find.text('Save Plan Changes');
      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.text('The disk is full.'), findsOneWidget);
      expect(find.byType(PlanTab), findsOneWidget);
      expect(find.text('8123'), findsOneWidget);
      expect(state().errorMessage, isNull);
    });
  });
}
