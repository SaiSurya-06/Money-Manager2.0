import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/pages/transactions/transactions_page.dart';
import 'package:money_manager/providers/accounts_provider.dart';
import 'package:money_manager/providers/auth_provider.dart';
import 'package:money_manager/providers/categories_provider.dart';
import 'package:money_manager/providers/transactions_provider.dart';

import 'ledger_widget_support.dart';

/// #18: swipe-delete asks for confirmation, then offers a working Undo even
/// though the delete reloads the list.
void main() {
  testWidgets('swipe-delete shows Undo and Undo restores the entry',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 900);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    late TestTransactions txs;
    await tester.pumpWidget(ProviderScope(
      overrides: [
        accountsProvider.overrideWith((_) => TestAccounts([testBank()])),
        categoriesProvider
            .overrideWith((ref) => TestCategories(ref, [testFood])),
        authProvider.overrideWith((_) => TestAuth()),
        transactionsProvider.overrideWith((ref) => txs = TestTransactions(ref, [
              testExpense(1, 'UAT_Swipe_Test', amount: 250),
              testExpense(2, 'UAT_Stays_Put', amount: 400),
            ])),
      ],
      child: MaterialApp(
        theme: ThemeData.dark(),
        home: const Scaffold(body: TransactionsPage()),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('UAT_Swipe_Test'), findsOneWidget);

    await tester.drag(find.text('UAT_Swipe_Test'), const Offset(-600, 0));
    await tester.pumpAndSettle();
    expect(find.text('Delete Transaction'), findsOneWidget);
    expect(txs.deleted, isEmpty, reason: 'nothing is deleted before confirming');

    await tester.tap(find.widgetWithText(ElevatedButton, 'Delete'));
    await tester.pump(); // dialog closes, delete starts and the list reloads
    await tester.pump(const Duration(milliseconds: 10));
    expect(find.text('UAT_Stays_Put'), findsOneWidget,
        reason: 'the list must stay on screen while the delete reloads');

    await tester.pumpAndSettle(); // the row's dismiss animation ends, then the delete starts
    await tester.pump(const Duration(milliseconds: 100)); // the 50 ms stub delete
    await tester.pumpAndSettle();
    expect(txs.deleted.single.id, 1);
    expect(find.text('UAT_Swipe_Test'), findsNothing);
    expect(find.text('Deleted "UAT_Swipe_Test"'), findsOneWidget);
    expect(find.text('Undo'), findsOneWidget);

    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(txs.restored.single.id, 1);
    expect(find.text('UAT_Swipe_Test'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('cancelling the confirmation keeps the entry', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 900);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    late TestTransactions txs;
    await tester.pumpWidget(ProviderScope(
      overrides: [
        accountsProvider.overrideWith((_) => TestAccounts([testBank()])),
        categoriesProvider
            .overrideWith((ref) => TestCategories(ref, [testFood])),
        authProvider.overrideWith((_) => TestAuth()),
        transactionsProvider.overrideWith((ref) =>
            txs = TestTransactions(ref, [testExpense(1, 'UAT_Swipe_Test')])),
      ],
      child: MaterialApp(
        theme: ThemeData.dark(),
        home: const Scaffold(body: TransactionsPage()),
      ),
    ));
    await tester.pumpAndSettle();

    await tester.drag(find.text('UAT_Swipe_Test'), const Offset(-600, 0));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(txs.deleted, isEmpty);
    expect(find.text('UAT_Swipe_Test'), findsOneWidget);
    expect(find.text('Undo'), findsNothing);
  });
}
