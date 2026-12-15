import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/models/category.dart';
import 'package:money_manager/models/transaction.dart';
import 'package:money_manager/pages/transactions/transaction_form.dart';
import 'package:money_manager/providers/accounts_provider.dart';
import 'package:money_manager/providers/auth_provider.dart';
import 'package:money_manager/providers/categories_provider.dart';
import 'package:money_manager/providers/transactions_provider.dart';

import 'ledger_widget_support.dart';

/// #47 amount entry and save messages, #50 auto-category never overrides a choice.
void main() {
  const rent = Category(
      id: 2, name: 'Rent', icon: 'home', color: '#8E24AA', isDefault: false,
      type: 'expense');
  const food = Category(
      id: 1, name: 'Food', icon: 'restaurant', color: '#E53935',
      isDefault: true, type: 'expense');

  late TestTransactions txs;

  Future<void> openForm(WidgetTester tester, {Transaction? edit}) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 2400);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        accountsProvider.overrideWith((_) => TestAccounts([testBank()])),
        categoriesProvider
            .overrideWith((ref) => TestCategories(ref, [food, rent])),
        authProvider.overrideWith((_) => TestAuth()),
        transactionsProvider
            .overrideWith((ref) => txs = TestTransactions(ref, [])),
      ],
      child: MaterialApp(
        theme: ThemeData.dark(),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute<void>(
                    builder: (_) =>
                        Scaffold(body: TransactionForm(transaction: edit))),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    // Providers are lazy: make sure this test's notifier exists before it is used.
    ProviderScope.containerOf(tester.element(find.byType(TransactionForm)))
        .read(transactionsProvider);
  }

  Future<void> enter(WidgetTester tester, String label, String text) async {
    await tester.enterText(find.widgetWithText(TextFormField, label), text);
    await tester.pump();
  }

  Future<void> submit(WidgetTester tester, String button) async {
    final b = find.text(button).last; // the title and the button share the words
    await tester.ensureVisible(b);
    await tester.tap(b);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
  }

  // Lets the 3 second toast and its timers finish.
  Future<void> drain(WidgetTester tester) =>
      tester.pump(const Duration(seconds: 4)).then((_) => tester.pumpAndSettle());

  testWidgets('#47 bad amounts are refused beside the field and nothing is saved',
      (tester) async {
    await openForm(tester);
    await enter(tester, 'Title', 'UAT_Amount');

    final cases = {
      'abc': 'Enter digits with up to 2 decimals, for example 250.50',
      '1e-5': 'Enter digits with up to 2 decimals, for example 250.50',
      '0.001': 'Enter digits with up to 2 decimals, for example 250.50',
      '0': 'Amount must be greater than zero',
      '': 'Please enter an amount',
    };
    for (final c in cases.entries) {
      await enter(tester, 'Amount', c.key);
      await submit(tester, 'Log Transaction');
      expect(find.text(c.value), findsOneWidget, reason: 'amount "${c.key}"');
    }
    expect(txs.added, isEmpty);
    await drain(tester);
  });

  testWidgets('#47 a valid amount saves exactly and says so', (tester) async {
    await openForm(tester);
    await enter(tester, 'Title', 'UAT_Amount');
    await enter(tester, 'Amount', '250.50');
    await submit(tester, 'Log Transaction');

    expect(txs.added.single['amount'], 250.50);
    expect(find.text('Transaction logged successfully!'), findsOneWidget);
    await drain(tester);
  });

  testWidgets('#47 a failed save shows the reason and keeps the form open',
      (tester) async {
    await openForm(tester);
    txs.failWith = 'Account is archived.';
    await enter(tester, 'Title', 'UAT_Amount');
    await enter(tester, 'Amount', '100');
    await submit(tester, 'Log Transaction');

    expect(find.text('Account is archived.'), findsOneWidget);
    expect(find.text('Log Transaction'), findsOneWidget,
        reason: 'the form must stay open so nothing typed is lost');
    expect(find.text('Transaction logged successfully!'), findsNothing);
    await drain(tester);
  });

  testWidgets('#47 an edit saves and says updated', (tester) async {
    await openForm(tester,
        edit: testExpense(5, 'UAT_Edit', amount: 200, categoryId: 1));
    await enter(tester, 'Amount', '300.25');
    await submit(tester, 'Save Changes');

    expect(txs.updated.single.amount, 300.25);
    expect(find.text('Transaction updated successfully!'), findsOneWidget);
    await drain(tester);
  });

  testWidgets('#50 typing a title suggests a category only before a choice',
      (tester) async {
    await openForm(tester);
    // Nothing chosen yet: the title names a category, so it is suggested.
    await enter(tester, 'Title', 'Rent for March');
    await tester.pump(const Duration(milliseconds: 700));
    await tester.pumpAndSettle();
    expect(find.text('Rent'), findsOneWidget, reason: 'suggestion applied');

    // The user picks Food by hand; a later title must not change it.
    await tester.tap(find.text('Rent'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Food').last);
    await tester.pumpAndSettle();
    await enter(tester, 'Title', 'Rent for April');
    await tester.pump(const Duration(milliseconds: 700));
    await tester.pumpAndSettle();
    expect(find.text('Food'), findsOneWidget);
    expect(find.text('Rent'), findsNothing,
        reason: 'a manual choice is never overridden');
  });
}
