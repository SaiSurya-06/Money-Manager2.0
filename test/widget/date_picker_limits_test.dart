import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:money_manager/pages/transactions/bulk_transaction_screen.dart';
import 'package:money_manager/pages/transactions/transaction_form.dart';
import 'package:money_manager/providers/accounts_provider.dart';
import 'package:money_manager/providers/auth_provider.dart';
import 'package:money_manager/providers/categories_provider.dart';
import 'package:money_manager/providers/transactions_provider.dart';

import 'ledger_widget_support.dart';

/// #48: every saved date opens in its picker and future dates stay selectable.
/// Expected behaviour (tracker): "Every saved date can be opened and edited,
/// and future dates stay selectable over time."
void main() {
  final now = DateTime.now();
  // Inside the usual 20-year window, before 2018, and older than the window.
  final dates = [DateTime(2010, 5, 5), DateTime(now.year - 30, 3, 15)];

  List<Override> overrides(List<dynamic> rows) => [
        accountsProvider.overrideWith((_) => TestAccounts([testBank()])),
        categoriesProvider
            .overrideWith((ref) => TestCategories(ref, [testFood])),
        authProvider.overrideWith((_) => TestAuth()),
        transactionsProvider.overrideWith(
            (ref) => TestTransactions(ref, List.from(rows))),
      ];

  void bigView(WidgetTester tester) {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 2400);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
  }

  DatePickerDialog picker(WidgetTester tester) =>
      tester.widget<DatePickerDialog>(find.byType(DatePickerDialog));

  for (final saved in dates) {
    testWidgets('bulk edit opens a saved date of ${saved.year}', (tester) async {
      bigView(tester);
      await tester.pumpWidget(ProviderScope(
        overrides: overrides([]),
        child: MaterialApp(
          theme: ThemeData.dark(),
          home: BulkTransactionScreen(
            mode: BulkMode.edit,
            initialTransactions: [testExpense(1, 'Old entry', date: saved)],
          ),
        ),
      ));
      await tester.pumpAndSettle();

      final label = DateFormat('EEE, MMM d, yyyy').format(saved);
      await tester.ensureVisible(find.text(label));
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();

      expect(find.byType(DatePickerDialog), findsOneWidget);
      expect(tester.takeException(), isNull);
      expect(picker(tester).firstDate.isAfter(saved), isFalse,
          reason: 'the saved date must be inside the picker range');
      expect(picker(tester).lastDate.year, greaterThanOrEqualTo(now.year + 20),
          reason: 'the future limit moves with the calendar');
    });
  }

  testWidgets('bulk add keeps future dates selectable', (tester) async {
    bigView(tester);
    await tester.pumpWidget(ProviderScope(
      overrides: overrides([]),
      child: MaterialApp(
        theme: ThemeData.dark(),
        home: const BulkTransactionScreen(mode: BulkMode.add),
      ),
    ));
    await tester.pumpAndSettle();

    final label = DateFormat('EEE, MMM d, yyyy').format(now);
    final rowsOnToday = find.text(label).evaluate().length;
    await tester.tap(find.text(label).first);
    await tester.pumpAndSettle();

    expect(picker(tester).lastDate.isAfter(DateTime(now.year + 19, 12, 31)),
        isTrue);
    expect(picker(tester).firstDate.isAfter(now), isFalse);

    // Select a future date through the picker itself: year list, day, OK.
    final target = now.year + 15;
    await tester.tap(find.text(DateFormat.yMMMM().format(now))); // month-year header opens the year list
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('$target'), 200,
        scrollable: find.descendant(
            of: find.byType(YearPicker), matching: find.byType(Scrollable)));
    await tester.tap(find.text('$target'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('15'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();

    final picked = DateTime(target, now.month, 15);
    expect(find.text(DateFormat('EEE, MMM d, yyyy').format(picked)),
        findsOneWidget,
        reason: 'the row shows the future date that was picked');
    expect(find.text(label).evaluate().length, rowsOnToday - 1,
        reason: 'only the edited row moved off today');
  });

  testWidgets('a past recurrence end date and an old start date open',
      (tester) async {
    bigView(tester);
    final start = DateTime(now.year - 30, 1, 15);
    final end = DateTime(now.year - 29, 6, 30);
    await tester.pumpWidget(ProviderScope(
      overrides: overrides([]),
      child: MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          body: TransactionForm(
            transaction: testExpense(7, 'Old rent',
                date: start, recurrence: 'monthly', recurrenceEndDate: end),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();

    final fmt = DateFormat('MMMM dd, yyyy');
    for (final saved in [end, start]) {
      final finder = find.text(fmt.format(saved));
      await tester.ensureVisible(finder);
      await tester.tap(finder);
      await tester.pumpAndSettle();
      expect(find.byType(DatePickerDialog), findsOneWidget);
      expect(tester.takeException(), isNull);
      expect(picker(tester).firstDate.isAfter(saved), isFalse);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
    }
  });
}
