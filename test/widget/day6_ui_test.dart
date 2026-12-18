import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/core/utils/motion.dart';
import 'package:money_manager/pages/settings/settings_page.dart';
import 'package:money_manager/pages/transactions/transactions_page.dart';
import 'package:money_manager/providers/accounts_provider.dart';
import 'package:money_manager/providers/auth_provider.dart';
import 'package:money_manager/providers/categories_provider.dart';
import 'package:money_manager/providers/transactions_provider.dart';
import 'package:money_manager/widgets/common/color_swatch_button.dart';

import 'ledger_widget_support.dart';

/// Day 6 (#84 #96 #119): confirmations, labels, touch targets, large text and reduced motion.
void main() {
  group('#84 currency change', () {
    Future<bool?> ask(WidgetTester tester, String tap) async {
      bool? result;
      await tester.pumpWidget(MaterialApp(
        home: Builder(builder: (context) => TextButton(
              onPressed: () async => result = await confirmCurrencyChange(context, 'INR', 'USD'),
              child: const Text('go'),
            )),
      ));
      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();
      expect(find.textContaining('not converted'), findsOneWidget);
      expect(find.textContaining('100 INR becomes 100 USD'), findsOneWidget);
      await tester.tap(find.text(tap));
      await tester.pumpAndSettle();
      return result;
    }

    testWidgets('cancelling keeps the current currency', (tester) async {
      expect(await ask(tester, 'Cancel'), isFalse);
    });

    testWidgets('accepting relabels', (tester) async {
      expect(await ask(tester, 'Change label'), isTrue);
    });
  });

  testWidgets('#96 a colour choice is 48 px, spoken and shows its selection with a check', (tester) async {
    var taps = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Row(children: [
          ColorSwatchButton(color: Colors.red, label: 'Colour 1 of 2', selected: true, ringColor: Colors.white, onTap: () => taps++),
          ColorSwatchButton(color: Colors.blue, label: 'Colour 2 of 2', selected: false, ringColor: Colors.white, onTap: () {}),
        ]),
      ),
    ));
    expect(tester.getSize(find.byType(ColorSwatchButton).first), const Size(48, 48));
    expect(find.byIcon(Icons.check), findsOneWidget);
    final semantics = tester.getSemantics(find.byType(ColorSwatchButton).first);
    expect(semantics.label, 'Colour 1 of 2');
    await tester.tap(find.byType(ColorSwatchButton).first);
    expect(taps, 1);
  });

  testWidgets('#96 the ledger lays out at 1.5 times text size', (tester) async {
    final reported = <String>[];
    final previous = FlutterError.onError;
    FlutterError.onError = (d) => reported.add(d.toDiagnosticsNode().toStringDeep().split('\n').where((l) => l.contains('creator') || l.contains('← ')).take(2).join(' ').replaceAll(RegExp(r'\s+'), ' '));
    addTearDown(() => FlutterError.onError = previous);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 900);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        accountsProvider.overrideWith((_) => TestAccounts([testBank()])),
        categoriesProvider.overrideWith((ref) => TestCategories(ref, [testFood])),
        authProvider.overrideWith((_) => TestAuth()),
        transactionsProvider.overrideWith((ref) => TestTransactions(ref, [testExpense(1, 'UAT_Row', amount: 1234567.89)])),
      ],
      child: MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.5)),
          child: child!,
        ),
        theme: ThemeData.dark(),
        home: const Scaffold(body: TransactionsPage()),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('UAT_Row'), findsOneWidget);
    expect(reported, isEmpty, reason: 'no overflow at large text');
  });

  testWidgets('#119 reduced motion removes the entrance animation', (tester) async {
    late Duration normal, reduced;
    await tester.pumpWidget(MaterialApp(
      home: Builder(builder: (context) {
        normal = entranceDuration(context);
        return MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: true),
          child: Builder(builder: (context) {
            reduced = entranceDuration(context);
            return const SizedBox();
          }),
        );
      }),
    ));
    expect(normal, const Duration(milliseconds: 300));
    expect(reduced, Duration.zero);
  });
}
