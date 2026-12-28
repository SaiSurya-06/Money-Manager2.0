import 'package:money_manager/pages/debts/debts_page.dart';
import 'package:money_manager/models/debt_loan.dart';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:money_manager/core/analytics/budget_recovery.dart';
import 'package:money_manager/core/database/daos/category_dao.dart';
import 'package:money_manager/core/utils/currency_formatter.dart';
import 'package:money_manager/models/budget.dart';
import 'package:money_manager/models/category.dart';
import 'package:money_manager/pages/budgets/widgets/adjust_tab.dart';
import 'package:money_manager/pages/budgets/widgets/budget_recovery_indicator.dart';
import 'package:money_manager/pages/budgets/widgets/plan_tab.dart';
import 'package:money_manager/pages/budgets/widgets/planning_wizard.dart';
import 'package:money_manager/pages/categories/category_form.dart';
import 'package:money_manager/pages/more/more_page.dart';
import 'package:money_manager/pages/savings/savings_goals_page.dart';
import 'package:money_manager/providers/accounts_provider.dart';
import 'package:money_manager/providers/analytics_provider.dart';
import 'package:money_manager/providers/auth_provider.dart';
import 'package:money_manager/providers/budgets_provider.dart';
import 'package:money_manager/providers/categories_provider.dart';
import 'package:money_manager/providers/planning_state_provider.dart';
import 'package:money_manager/providers/transactions_provider.dart';
import 'package:money_manager/widgets/common/analytics_load_guard.dart';

import 'ledger_widget_support.dart';

class _Budgets extends BudgetsNotifier {
  _Budgets(super.ref) {
    state = BudgetsState(
      budgets: const [
        Budget(id: 1, categoryId: 1, month: '2026-12', limitAmount: 8000),
        Budget(id: 2, categoryId: 2, month: '2026-12', limitAmount: 15000),
      ],
      categorySpendings: const {},
      selectedMonth: '2026-12',
    );
  }

  String? refuse;
  final transfers = <List<int>>[];

  @override
  Future<void> loadBudgetsForMonth(String month) async {}

  @override
  Future<String?> transferBudget(int fromId, int toId, int amountMinor) async {
    transfers.add([fromId, toId, amountMinor]);
    return refuse;
  }
}

class _Planning extends PlanningStateNotifier {
  _Planning(super.ref, PlanningState initial) {
    state = initial;
  }

  bool saves = true;

  @override
  Future<void> loadPlanningMeta() async {}

  @override
  Future<void> loadWeeklyCheckins() async {}

  @override
  Future<bool> commitPlanToDatabase() async => saves;
}

class _Categories extends TestCategories {
  _Categories(super.ref, super.categories);

  final deleted = <CategoryDeleteAction>[];
  final added = <Category>[];

  @override
  Future<int?> addCategory(Category category) async {
    added.add(category);
    return null;
  }

  @override
  Future<CategoryUsage> getUsage(int id) async => const CategoryUsage(
        transactionCount: 3,
        transactionTotalMinor: 125000,
        budgetCount: 1,
        childCategoryCount: 0,
        subcategoryReferenceCount: 0,
        templateCount: 0,
      );
}

class _Analytics extends AnalyticsNotifier {
  _Analytics(super.ref, {required bool hasData}) {
    state = AnalyticsState(
      monthlyData: const [],
      categoryData: const [],
      netWorthData: const [],
      hasData: hasData,
      errorMessage: 'Your figures could not be loaded.',
    );
  }

  int retries = 0;

  @override
  void refreshAnalytics() => retries++;
}

const _rent = Category(id: 2, name: 'Rent', icon: 'home', color: '1E88E5', isDefault: true);

void main() {
  late _Budgets budgets;
  late _Planning planning;
  late _Categories categories;

  Future<void> pump(
    WidgetTester tester,
    Widget home, {
    PlanningState? plan,
    List<Category> cats = const [testFood, _rent],
    double width = 800,
  }) async {
    tester.view.physicalSize = Size(width, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        authProvider.overrideWith((ref) => TestAuth()),
        accountsProvider.overrideWith((ref) => TestAccounts([testBank()])),
        transactionsProvider.overrideWith((ref) => TestTransactions(ref, const [])),
        categoriesProvider.overrideWith((ref) => categories = _Categories(ref, cats)),
        budgetsProvider.overrideWith((ref) => budgets = _Budgets(ref)),
        planningStateProvider.overrideWith((ref) => planning = _Planning(
            ref, plan ?? PlanningState(selectedMonth: '2026-12', isCompleted: true))),
      ],
      child: MaterialApp(home: home),
    ));
    await tester.pump();
    final container = ProviderScope.containerOf(tester.element(find.byType(MaterialApp)));
    container.read(categoriesProvider);
    container.read(budgetsProvider);
    container.read(planningStateProvider);
  }

  group('#19 moving money between budgets', () {
    Future<void> shift(WidgetTester tester) async {
      await tester.tap(find.text('From Category'));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('Rent (Max:').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('To Category'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Food').last);
      await tester.pumpAndSettle();
      await tester.enterText(
          find.widgetWithText(TextField, 'Reallocation Amount'), '1234.56');
      await tester.pump();
      await tester.tap(find.text('Confirm Shift'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
    }

    testWidgets('has no control that suggests a move it cannot make (#21)', (tester) async {
      await pump(tester, const Scaffold(body: AdjustTab()));
      expect(find.text('Apply Suggestion'), findsNothing);
    });

    testWidgets('sends the exact paise and reports success when saved', (tester) async {
      await pump(tester, const Scaffold(body: AdjustTab()));
      await shift(tester);
      expect(budgets.transfers, [
        [2, 1, 123456]
      ]);
      expect(find.text('Budget reallocated successfully!'), findsOneWidget);
    });

    testWidgets('shows the reason and no success when not saved', (tester) async {
      await pump(tester, const Scaffold(body: AdjustTab()));
      budgets.refuse = 'The budgets could not be saved. Nothing was moved.';
      await shift(tester);
      expect(find.text('The budgets could not be saved. Nothing was moved.'), findsOneWidget);
      expect(find.text('Budget reallocated successfully!'), findsNothing);
    });
  });

  group('#22 saving the plan', () {
    Future<void> save(WidgetTester tester) async {
      final button = find.text('Save Plan Changes');
      await tester.ensureVisible(button);
      await tester.pumpAndSettle();
      await tester.tap(button);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
    }

    testWidgets('success is shown only when the plan was stored', (tester) async {
      await pump(tester, const Scaffold(body: PlanTab()));
      await save(tester);
      expect(find.text('Plan saved successfully!'), findsOneWidget);
    });

    testWidgets('a failed save shows an error', (tester) async {
      await pump(tester, const Scaffold(body: PlanTab()));
      planning.saves = false;
      await save(tester);
      expect(find.textContaining('The plan could not be saved'), findsOneWidget);
      expect(find.text('Plan saved successfully!'), findsNothing);
    });
  });

  testWidgets('#23 a loaded allocation is on the plan screen at first build', (tester) async {
    await pump(tester, const Scaffold(body: PlanTab()),
        plan: PlanningState(
            selectedMonth: '2026-12', isCompleted: true, categoryBudgets: const {'Food': 8123}));
    await tester.pumpAndSettle();
    expect(find.textContaining('8123'), findsWidgets);
  });

  group('#57 planning wizard', () {
    testWidgets('can be cancelled from the first step', (tester) async {
      var cancelled = 0;
      await pump(tester, PlanningWizard(onCompleted: () {}, onCancel: () => cancelled++),
          plan: PlanningState(selectedMonth: '2026-12'));
      await tester.tap(find.byTooltip('Cancel planning'));
      expect(cancelled, 1);
    });

    testWidgets('adding a name that exists keeps its limit', (tester) async {
      await pump(tester, PlanningWizard(onCompleted: () {}, onCancel: () {}),
          plan: PlanningState(
              selectedMonth: '2026-12', currentStep: 3, salary: 80000, categoryBudgets: const {'Rent': 8000}));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Add Category to Needs'));
      await tester.tap(find.text('Add Category to Needs'));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, 'Category Name'), 'rent');
      await tester.tap(find.widgetWithText(ElevatedButton, 'Add'));
      await tester.pumpAndSettle();
      expect(find.textContaining('already exists'), findsOneWidget);
      final container = ProviderScope.containerOf(tester.element(find.byType(PlanningWizard)));
      expect(container.read(planningStateProvider).categoryBudgets, {'Rent': 8000});
    });

    testWidgets('lists categories that arrive after the first build', (tester) async {
      await pump(tester, PlanningWizard(onCompleted: () {}, onCancel: () {}),
          plan: PlanningState(selectedMonth: '2026-12', currentStep: 3, salary: 80000),
          cats: const []);
      await tester.pumpAndSettle();
      expect(find.text('Rent'), findsNothing);
      categories.setCategories(const [
        Category(id: 7, name: 'Rent', icon: 'home', color: '#1E88E5', isDefault: true),
      ]);
      await tester.pumpAndSettle();
      expect(find.text('Rent'), findsWidgets);
      expect(categories.added, isEmpty, reason: 'showing the step must never create a category');
    });
  });

  group('#59 Budget Blueprint', () {
    testWidgets('is in the More grid', (tester) async {
      tester.view.physicalSize = const Size(800, 2600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(ProviderScope(
        overrides: [authProvider.overrideWith((ref) => TestAuth())],
        child: const MaterialApp(home: MorePage()),
      ));
      await tester.pump(const Duration(seconds: 2));
      expect(find.text('Budget Blueprint'), findsOneWidget);
    });

    testWidgets('is found by search', (tester) async {
      await tester.pumpWidget(ProviderScope(
        overrides: [authProvider.overrideWith((ref) => TestAuth())],
        child: const MaterialApp(home: MorePage()),
      ));
      await tester.enterText(find.byType(TextField).first, 'blueprint');
      await tester.pump(const Duration(seconds: 2));
      expect(find.text('Budget Blueprint'), findsOneWidget);
    });

    testWidgets('its card opens the /budget-blueprint route', (tester) async {
      tester.view.physicalSize = const Size(800, 2600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final router = GoRouter(routes: [
        GoRoute(path: '/', builder: (_, __) => const MorePage()),
        GoRoute(path: '/budget-blueprint', builder: (_, __) => const Text('BLUEPRINT ROUTE')),
      ]);
      await tester.pumpWidget(ProviderScope(
        overrides: [authProvider.overrideWith((ref) => TestAuth())],
        child: MaterialApp.router(routerConfig: router),
      ));
      await tester.pump(const Duration(seconds: 2));
      await tester.tap(find.text('Budget Blueprint'));
      await tester.pumpAndSettle();
      expect(find.text('BLUEPRINT ROUTE'), findsOneWidget);
    });
  });

  testWidgets('#54 deleting from the edit screen offers the real choices', (tester) async {
    // The test font overflows rows that fit on a phone; everything else still fails the test.
    final errors = <String>[];
    final original = FlutterError.onError;
    FlutterError.onError = (details) {
      final text = details.exceptionAsString();
      if (!text.contains('overflowed by')) errors.add(text);
    };
    try {
      await pump(tester, const Scaffold(body: CategoryForm(category: _rent)),
          cats: const [_rent], width: 1000);
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      final delete = find.text('Delete Category');
      await tester.ensureVisible(delete);
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(delete);
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
    } finally {
      FlutterError.onError = original;
    }
    expect(errors, isEmpty);
    expect(find.textContaining('automatically reassigned'), findsNothing);
    expect(find.text('Archive category (recommended)'), findsOneWidget);
    expect(find.text('Move to Uncategorized'), findsOneWidget);
    expect(find.text('Move to another category'), findsOneWidget);
  });

  group('#29 load failure', () {
    Future<void> show(WidgetTester tester, {required bool hasData}) => tester.pumpWidget(
          ProviderScope(
            overrides: [
              accountsProvider.overrideWith((ref) => TestAccounts(const [])),
              transactionsProvider.overrideWith((ref) => TestTransactions(ref, const [])),
              analyticsProvider.overrideWith((ref) => _Analytics(ref, hasData: hasData)),
            ],
            child: const MaterialApp(
              home: Scaffold(body: AnalyticsLoadGuard(child: Text('Health score 100'))),
            ),
          ),
        );

    testWidgets('before anything loaded, no figures or score are shown', (tester) async {
      await show(tester, hasData: false);
      expect(find.text('Health score 100'), findsNothing);
      expect(find.text('Your figures could not be loaded.'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
    });

    testWidgets('after a good load, the last figures stay with a notice', (tester) async {
      await show(tester, hasData: true);
      expect(find.text('Health score 100'), findsOneWidget);
      expect(find.textContaining('Showing the last figures that loaded'), findsOneWidget);
    });
  });

  group('#61 debt schedule', () {
    Future<void> show(WidgetTester tester, DebtLoan debt) async {
      tester.view.physicalSize = const Size(1400, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: AmortizationScheduleWidget(debt: debt, currency: 'INR'),
          ),
        ),
      ));
    }

    DebtLoan debt(double payment, DateTime start) => DebtLoan(
        name: 'UAT_Loan', type: 'loan', balance: 100000, originalAmount: 100000,
        interestRate: 24, monthlyPayment: payment, startDate: start, createdAt: DateTime.now());

    testWidgets('warns when the payment does not cover the interest', (tester) async {
      await show(tester, debt(500, DateTime.now()));
      expect(find.textContaining('does not cover the interest'), findsOneWidget);
    });

    testWidgets('starts from the start date of a loan that has not begun', (tester) async {
      final start = DateTime(DateTime.now().year + 3, 5, 10);
      await show(tester, debt(20000, start));
      final tile = find.textContaining('Amortization Schedule');
      await tester.tap(tile);
      await tester.pumpAndSettle();
      expect(find.text('Jun ${start.year}'), findsOneWidget);
    });

  });

  group('#62 reductions are confirmed before they are applied', () {
    final applied = <Map<int, int>>[];
    var saves = true;

    Future<void> open(WidgetTester tester) async {
      applied.clear();
      saves = true;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => confirmAndApplyReductions(
                context,
                changes: {1: 650000, 2: 1400000}, // new limits in paise
                names: {1: 'Dining', 2: 'Shopping'},
                before: {1: 8000.0, 2: 15000.0},
                currency: 'INR',
                apply: (limits) async {
                  applied.add(limits);
                  return saves;
                },
              ),
              child: const Text('Optimise'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('Optimise'));
      await tester.pumpAndSettle();
    }

    testWidgets('the owner sees each budget with its old and new limit, and nothing is saved yet', (tester) async {
      await open(tester);

      expect(find.text('Reduce these budgets?'), findsOneWidget);
      expect(find.textContaining('Dining'), findsOneWidget);
      expect(find.textContaining('Shopping'), findsOneWidget);
      expect(find.textContaining('₹8,000'), findsOneWidget);
      expect(find.textContaining('₹6,500'), findsOneWidget);
      expect(applied, isEmpty);
    });

    testWidgets('Cancel applies nothing', (tester) async {
      await open(tester);

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      expect(applied, isEmpty);
      expect(find.textContaining('reduced'), findsNothing);
    });

    testWidgets('Apply saves exactly the shown limits and says how many budgets changed', (tester) async {
      await open(tester);

      await tester.tap(find.text('Apply'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(applied, [
        {1: 650000, 2: 1400000},
      ]);
      expect(find.text('2 budgets reduced.'), findsOneWidget);
    });

    testWidgets('a failed save is reported and not announced as done', (tester) async {
      await open(tester);
      saves = false;

      await tester.tap(find.text('Apply'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('The budgets could not be saved. Nothing was changed.'), findsOneWidget);
      expect(find.textContaining('reduced.'), findsNothing);
    });
  });

  group('#44 amounts in text follow the profile currency', () {
    tearDown(() => CurrencyFormatter.displayCurrency = 'USD');

    test('the symbol changes with the currency', () {
      CurrencyFormatter.displayCurrency = 'USD';
      expect(CurrencyFormatter.symbol, r'$');
      CurrencyFormatter.displayCurrency = 'INR';
      expect(CurrencyFormatter.symbol, '₹');
    });

    test('no screen or message builder writes a fixed rupee or dollar sign', () {
      final offenders = <String>[];
      for (final file in Directory('lib').listSync(recursive: true).whereType<File>()) {
        final path = file.path.replaceAll('\\', '/');
        if (!path.endsWith('.dart') ||
            path.endsWith('.g.dart') ||
            path.endsWith('.freezed.dart') ||
            path.endsWith('/currency_formatter.dart') ||
            path.endsWith('/money.dart') ||
            path.endsWith('/pdf_report_helper.dart')) {
          continue;
        }
        for (final line in file.readAsLinesSync()) {
          // Input parsers may still recognise a typed rupee sign.
          if ((line.contains('₹') && !line.contains(r'(?:')) ||
              line.contains(r'\$$') ||
              line.contains('Icons.attach_money')) {
            offenders.add('$path: $line');
          }
        }
      }
      expect(offenders, isEmpty);
    });
  });

  group('#52 stored hundredths in zero-decimal currencies', () {
    test('conversion to each currency', () {
      expect(CurrencyFormatter.fromStored(130000, 'JPY'), 1300);
      expect(CurrencyFormatter.fromStored(130000, 'KRW'), 1300);
      expect(CurrencyFormatter.fromStored(130000, 'INR'), 130000);
      expect(CurrencyFormatter.fromStored(130000, 'KWD'), 1300000);
    });

    testWidgets('budget recovery shows 1,300 yen, not 130,000', (tester) async {
      await tester.pumpWidget(const MaterialApp(
        home: Scaffold(
          body: BudgetRecoveryIndicator(
            currency: 'JPY',
            projection: BudgetRecoveryProjection(overspentMinor: 130000),
          ),
        ),
      ));
      expect(find.textContaining('1,300'), findsWidgets);
      expect(find.textContaining('130,000'), findsNothing);
    });
  });
}
