import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/core/finance/ledger_rules.dart';
import 'package:money_manager/models/transaction.dart';
import 'package:money_manager/pages/dashboard/widgets/summary_cards.dart';
import 'package:money_manager/providers/accounts_provider.dart';
import 'package:money_manager/providers/analytics_provider.dart';
import 'package:money_manager/providers/auth_provider.dart';
import 'package:money_manager/providers/categories_provider.dart';
import 'package:money_manager/providers/transactions_provider.dart';

import '../widget/ledger_widget_support.dart';

/// The dashboard Income and Expenses sheets list the rows their header total is made of:
/// no card bills, transfers or goal moves (AN-05). Disposable INR data.
class _Analytics extends AnalyticsNotifier {
  _Analytics(super.ref) {
    state = AnalyticsState(monthlyData: const [], categoryData: const [], netWorthData: const [], hasData: true);
  }

  @override
  void refreshAnalytics() {}
}

void main() {
  final now = DateTime.now();
  Transaction row(int id, String title, double amount, String type, {int? to, String? kind}) => Transaction(
        id: id, accountId: 1, categoryId: 1, title: title, amount: amount, type: type,
        date: DateTime(now.year, now.month, 1), transferToAccountId: to, entryKind: kind,
        isPrivate: false, createdAt: DateTime(2026, 1, 1),
      );
  final rows = [
    row(1, 'UAT_Groceries', 2000, 'expense'),
    row(2, 'UAT_CardBill', 15000, 'expense', to: 2),
    row(3, 'UAT_GoalSave', 5000, 'expense', kind: LedgerRules.goalContribution),
    row(4, 'UAT_Salary', 50000, 'income'),
    row(5, 'UAT_GoalBack', 1000, 'income', kind: LedgerRules.goalWithdrawal),
  ];

  Future<void> openSheet(WidgetTester tester, String card) async {
    tester.view.physicalSize = const Size(1400, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        authProvider.overrideWith((ref) => TestAuth()),
        accountsProvider.overrideWith((_) => TestAccounts([testBank()])),
        categoriesProvider.overrideWith((ref) => TestCategories(ref, [testFood])),
        transactionsProvider.overrideWith((ref) => TestTransactions(ref, rows)),
        analyticsProvider.overrideWith((ref) => _Analytics(ref)),
      ],
      child: const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: SummaryCards(
              totalBalance: 10000, monthlyIncome: 50000, monthlyExpenses: 2000,
              netSavings: 48000, healthScore: 72, currency: 'INR', isLoading: false,
            ),
          ),
        ),
      ),
    ));
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text(card));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('AN-05 the Expenses sheet lists spending, not a card bill or a goal contribution', (tester) async {
    await openSheet(tester, 'EXPENSES');
    expect(find.text('UAT_Groceries'), findsOneWidget);
    expect(find.text('UAT_CardBill'), findsNothing);
    expect(find.text('UAT_GoalSave'), findsNothing);
  });

  testWidgets('AN-05 the Income sheet lists income, not a goal withdrawal', (tester) async {
    await openSheet(tester, 'INCOME');
    expect(find.text('UAT_Salary'), findsOneWidget);
    expect(find.text('UAT_GoalBack'), findsNothing);
  });
}
