import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/models/account.dart';
import 'package:money_manager/models/debt_loan.dart';
import 'package:money_manager/pages/dashboard/widgets/chart_section.dart';
import 'package:money_manager/pages/debts/debts_page.dart';
import 'package:money_manager/providers/accounts_provider.dart';
import 'package:money_manager/providers/analytics_provider.dart';
import 'package:money_manager/providers/auth_provider.dart';
import 'package:money_manager/providers/debts_provider.dart';

import 'ledger_widget_support.dart';

class _Debts extends DebtsNotifier {
  _Debts(super.ref);

  final saved = <DebtLoan>[];

  @override
  Future<void> loadDebts() async {
    state = DebtsState(debts: const [], isLoading: false);
  }

  @override
  Future<bool> deleteDebt(int id) async => false;

  @override
  Future<bool> updateDebt(DebtLoan debt) async {
    saved.add(debt);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    return true;
  }
}

Account _card({bool archived = false}) => Account(
      id: 2,
      name: 'UAT_Visa',
      type: 'Credit Card',
      balance: -18765.43,
      icon: 'credit_card',
      color: '#E53935',
      isShared: false,
      isArchived: archived,
      createdAt: DateTime(2026, 1, 1),
    );

DebtLoan _debt(int? link) => DebtLoan(
      id: 7,
      name: 'UAT_Dues',
      type: 'credit_card',
      balance: 18000,
      originalAmount: 20000,
      interestRate: 36,
      monthlyPayment: 2000,
      startDate: DateTime(2026, 1, 1),
      createdAt: DateTime(2026, 1, 1),
      linkedAccountId: link,
    );

void main() {
  Future<_Debts> pumpForm(WidgetTester tester, DebtLoan debt, List<Account> accounts) async {
    tester.view.physicalSize = const Size(1400, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    late _Debts notifier;
    await tester.pumpWidget(ProviderScope(
      overrides: [
        authProvider.overrideWith((ref) => TestAuth()),
        accountsProvider.overrideWith((ref) => TestAccounts(accounts)),
        debtsProvider.overrideWith((ref) => notifier = _Debts(ref)),
      ],
      child: MaterialApp(home: Scaffold(body: DebtFormSheet(debt: debt))),
    ));
    ProviderScope.containerOf(tester.element(find.byType(DebtFormSheet)))
        .read(debtsProvider);
    await settle(tester);
    return notifier;
  }

  Future<void> chooseAndSave(WidgetTester tester, String from, String to) async {
    await tester.tap(find.text(from));
    await settle(tester);
    await tester.tap(find.text(to).last);
    await settle(tester);
    await tester.ensureVisible(find.text('Save Changes'));
    await tester.tap(find.text('Save Changes'));
    await settle(tester);
  }

  testWidgets('#66 an existing debt can be linked to a card', (tester) async {
    final debts = await pumpForm(tester, _debt(null), [testBank(), _card()]);
    await chooseAndSave(tester, 'Not linked', 'UAT_Visa');
    expect(debts.saved.single.linkedAccountId, 2);
  });

  testWidgets('#66 a linked debt can be unlinked', (tester) async {
    final debts = await pumpForm(tester, _debt(2), [testBank(), _card()]);
    await chooseAndSave(tester, 'UAT_Visa', 'Not linked');
    expect(debts.saved.single.linkedAccountId, isNull);
  });

  testWidgets('a double tap saves a debt once', (tester) async {
    final debts = await pumpForm(tester, _debt(null), [testBank()]);
    await tester.ensureVisible(find.text('Save Changes'));
    await tester.tap(find.text('Save Changes'));
    await tester.tap(find.text('Save Changes'));
    await settle(tester);
    expect(debts.saved, hasLength(1));
  });

  testWidgets('a debt that could not be deleted says so and stays open', (tester) async {
    await pumpForm(tester, _debt(null), [testBank()]);
    await tester.ensureVisible(find.text('Stop Tracking'));
    await tester.tap(find.text('Stop Tracking'));
    await settle(tester);
    await tester.tap(find.text('Delete'));
    await settle(tester);
    expect(find.text('The debt could not be deleted.'), findsOneWidget);
    expect(find.text('Stop Tracking'), findsOneWidget);
  });

  testWidgets('#66 an account that is neither a card nor owing is not offered', (tester) async {
    await pumpForm(tester, _debt(null), [testBank(), _card()]);
    await tester.tap(find.text('Not linked'));
    await settle(tester);
    expect(find.text('UAT_Visa'), findsWidgets);
    expect(find.text('UAT_Bank'), findsNothing);
  });

  testWidgets('#66 a debt linked to an archived account opens', (tester) async {
    await pumpForm(tester, _debt(2), [_card(archived: true)]);
    expect(find.text('UAT_Visa (archived)'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('#66 a debt linked to a deleted account opens as not linked', (tester) async {
    await pumpForm(tester, _debt(99), [testBank()]);
    expect(find.text('Not linked'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('#28 the chart is labelled Account net worth and fits a phone', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      overrides: [authProvider.overrideWith((ref) => TestAuth())],
      child: MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: ChartSection(
              monthlyData: const [],
              categoryData: const [],
              incomeCategoryData: const [],
              personCategoryData: const [],
              personIncomeCategoryData: const [],
              netWorthData: [
                NetWorthPoint(date: DateTime(2026, 12, 15), amount: 31234.57),
                NetWorthPoint(date: DateTime(2026, 12, 16), amount: 31234.57),
              ],
              isLoading: false,
            ),
          ),
        ),
      ),
    ));
    await settle(tester);
    // Tab and axis title.
    expect(find.text('Account net worth'), findsNWidgets(2));
    expect(find.text('Net Worth'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}

/// Fixed pumps: a toast keeps a timer running, so pumpAndSettle is not used.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 120));
  }
}
