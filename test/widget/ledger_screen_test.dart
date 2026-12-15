import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/models/category.dart';
import 'package:money_manager/models/transaction.dart';
import 'package:money_manager/pages/transactions/transaction_list_item.dart';
import 'package:money_manager/pages/transactions/transactions_page.dart';
import 'package:money_manager/providers/accounts_provider.dart';
import 'package:money_manager/providers/auth_provider.dart';
import 'package:money_manager/providers/categories_provider.dart';
import 'package:money_manager/providers/transactions_provider.dart';

import 'ledger_widget_support.dart';

/// #5 upcoming recurring rows are separate from recorded ones, and
/// #101 the ledger shows a new or renamed category without reopening.
void main() {
  late TestCategories cats;

  Future<void> open(WidgetTester tester, List<Transaction> rows,
      {List<Transaction> upcoming = const []}) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 900);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        accountsProvider.overrideWith((_) => TestAccounts([testBank()])),
        categoriesProvider
            .overrideWith((ref) => cats = TestCategories(ref, [testFood])),
        authProvider.overrideWith((_) => TestAuth()),
        transactionsProvider.overrideWith(
            (ref) => TestTransactions(ref, rows, upcoming: upcoming)),
      ],
      child: MaterialApp(
        theme: ThemeData.dark(),
        home: const Scaffold(body: TransactionsPage()),
      ),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('#5 upcoming rows are listed apart and never counted or selected',
      (tester) async {
    final soon = DateTime.now().add(const Duration(days: 30));
    await open(
      tester,
      [testExpense(1, 'Recorded_Row', amount: 250)],
      upcoming: [testExpense(-1, 'Upcoming_Row', amount: 350, date: soon)],
    );

    expect(find.text('UPCOMING (not counted in totals)'), findsOneWidget);
    expect(find.text('Recorded_Row'), findsOneWidget);
    expect(find.text('Upcoming_Row'), findsOneWidget);

    // The count tile and the expense total cover the recorded row only.
    final countTile = find.ancestor(
        of: find.text('LOGGED'), matching: find.byType(Column)).first;
    expect(find.descendant(of: countTile, matching: find.text('1')),
        findsOneWidget);
    expect(find.textContaining('600'), findsNothing,
        reason: '250 recorded + 350 upcoming must not be added together');

    // Selection ignores upcoming rows.
    await tester.longPress(find.text('Upcoming_Row'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Selected'), findsNothing);

    await tester.longPress(find.text('Recorded_Row'));
    await tester.pumpAndSettle();
    expect(find.text('1 Selected'), findsOneWidget);
    expect(find.byType(Checkbox), findsOneWidget);

    await tester.tap(find.byTooltip('Select All'));
    await tester.pumpAndSettle();
    expect(find.text('1 Selected'), findsOneWidget,
        reason: 'Select All must not pick up the upcoming row');
  });

  testWidgets('#101 a new and a renamed category show in the ledger at once',
      (tester) async {
    await open(tester, [testExpense(1, 'Gym_Fee', categoryId: 2)]);

    TransactionListItem item() =>
        tester.widget<TransactionListItem>(find.byType(TransactionListItem));
    expect(item().categoryName, 'Other', reason: 'category 2 does not exist yet');

    // A category created elsewhere (Quick Add) appears without remounting.
    cats.setCategories([
      testFood,
      const Category(
          id: 2,
          name: 'Gym',
          icon: 'fitness_center',
          color: '#43A047',
          isDefault: false),
    ]);
    await tester.pumpAndSettle();
    expect(item().categoryName, 'Gym');
    expect(item().categoryColorHex, '#43A047');
    expect(item().categoryIconKey, 'fitness_center');

    // A rename and a colour change show too.
    cats.setCategories([
      testFood,
      const Category(
          id: 2,
          name: 'Fitness',
          icon: 'sports',
          color: '#1E88E5',
          isDefault: false),
    ]);
    await tester.pumpAndSettle();
    expect(item().categoryName, 'Fitness');
    expect(item().categoryColorHex, '#1E88E5');
    expect(item().categoryIconKey, 'sports');
  });
}
