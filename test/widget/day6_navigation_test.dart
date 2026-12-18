import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:money_manager/core/utils/app_logger.dart';
import 'package:money_manager/models/transaction.dart';
import 'package:money_manager/pages/more/user_guide_page.dart';
import 'package:money_manager/pages/transactions/transactions_page.dart';
import 'package:money_manager/providers/accounts_provider.dart';
import 'package:money_manager/providers/auth_provider.dart';
import 'package:money_manager/providers/categories_provider.dart';
import 'package:money_manager/providers/transactions_provider.dart';
import 'package:money_manager/widgets/common/route_not_found_page.dart';

import 'ledger_widget_support.dart';

/// Day 6 navigation, state and errors (#89 #90 #94 #115).
class _Searching extends TestTransactions {
  _Searching(super.ref, super.rows) {
    state = state.copyWith(searchQuery: 'UAT_Row');
  }
}

void main() {
  group('#90 guide buttons', () {
    GoRouter build() => GoRouter(
          initialLocation: '/user-guide',
          routes: [
            GoRoute(path: '/user-guide', builder: (c, s) => Scaffold(body: Builder(builder: (context) {
                  return Column(children: [
                    const Text('GUIDE'),
                    TextButton(onPressed: () => openGuideRoute(context, '/analytics-advanced'), child: const Text('open feature')),
                    TextButton(onPressed: () => openGuideRoute(context, '/dashboard'), child: const Text('open tab')),
                  ]);
                }))),
            GoRoute(path: '/analytics-advanced', builder: (c, s) => const Scaffold(body: Text('FEATURE'))),
            GoRoute(path: '/dashboard', builder: (c, s) => const Scaffold(body: Text('TAB'))),
          ],
        );

    testWidgets('a feature screen is pushed, so Back returns to the guide', (tester) async {
      final router = build();
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.tap(find.text('open feature'));
      await tester.pumpAndSettle();
      expect(find.text('FEATURE'), findsOneWidget);
      expect(router.canPop(), isTrue);
      router.pop();
      await tester.pumpAndSettle();
      expect(find.text('GUIDE'), findsOneWidget);
    });

    testWidgets('a bottom tab replaces the stack', (tester) async {
      final router = build();
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.tap(find.text('open tab'));
      await tester.pumpAndSettle();
      expect(find.text('TAB'), findsOneWidget);
      expect(router.canPop(), isFalse);
    });
  });

  testWidgets('#115 an unknown route lands on a page with a way home', (tester) async {
    final router = GoRouter(
      initialLocation: '/nowhere',
      errorBuilder: (context, state) => const RouteNotFoundPage(),
      routes: [GoRoute(path: '/dashboard', builder: (c, s) => const Scaffold(body: Text('HOME')))],
    );
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();
    expect(find.text('This page could not be found.'), findsOneWidget);
    await tester.tap(find.text('Go to Dashboard'));
    await tester.pumpAndSettle();
    expect(find.text('HOME'), findsOneWidget);
  });

  testWidgets('#94 an active search is shown in the box with its clear button', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 900);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        accountsProvider.overrideWith((_) => TestAccounts([testBank()])),
        categoriesProvider.overrideWith((ref) => TestCategories(ref, [testFood])),
        authProvider.overrideWith((_) => TestAuth()),
        transactionsProvider.overrideWith((ref) => _Searching(ref, <Transaction>[testExpense(1, 'UAT_Row')])),
      ],
      child: MaterialApp(theme: ThemeData.dark(), home: const Scaffold(body: TransactionsPage())),
    ));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextField, 'UAT_Row'), findsOneWidget);
    expect(find.byIcon(Icons.clear), findsOneWidget);
  });

  group('#89 error log', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('log'));
    tearDown(() {
      AppLogger.useFile(null);
      dir.deleteSync(recursive: true);
    });

    test('errors and warnings are written to the local file, info is not', () {
      final file = File('${dir.path}/error_log.txt');
      AppLogger.useFile(file);
      AppLogger.i('just so you know');
      AppLogger.e('Money Map calculation failed', error: StateError('boom'), tag: 'Test');
      final text = file.readAsStringSync();
      expect(text, contains('Money Map calculation failed'));
      expect(text, contains('boom'));
      expect(text, isNot(contains('just so you know')));
    });

    test('the file rolls over instead of growing without bound', () {
      final file = File('${dir.path}/error_log.txt')..writeAsStringSync('x' * (300 * 1024));
      AppLogger.useFile(file);
      AppLogger.w('after the roll');
      expect(File('${file.path}.1').existsSync(), isTrue);
      expect(file.lengthSync(), lessThan(1024));
    });

    test('a user never sees exception text from the Money Map', () {
      final source = File('lib/providers/money_intelligence_provider.dart').readAsStringSync();
      expect(source, isNot(contains('Intelligence calculation error')));
    });
  });
}
