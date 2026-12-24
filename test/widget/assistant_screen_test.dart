import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/core/database/database.dart';
import 'package:money_manager/core/utils/app_logger.dart';
import 'package:money_manager/core/utils/currency_formatter.dart';
import 'package:money_manager/pages/more/chatbot_page.dart';
import 'package:money_manager/pages/transactions/quick_add_sheet.dart';
import 'package:money_manager/providers/accounts_provider.dart';
import 'package:money_manager/providers/analytics_provider.dart';
import 'package:money_manager/providers/auth_provider.dart';
import 'package:money_manager/providers/categories_provider.dart';
import 'package:money_manager/providers/transactions_provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'ledger_widget_support.dart';

/// Audit v2 rows 66 and 105 (Assistant screen) on a real, empty, disposable database.
///
/// The health score is the one step of an answer a test can hold back or fail
/// without changing the screen: [_Analytics] stands in for it.
class _Analytics extends AnalyticsNotifier {
  _Analytics(super.ref) {
    state = AnalyticsState(monthlyData: const [], categoryData: const [], netWorthData: const []);
  }

  /// While set, an answer waits here at the health score step.
  Completer<void>? hold;
  bool fail = false;
  int calls = 0;

  @override
  void refreshAnalytics() {}

  @override
  Future<double?> loadHealthScore() async {
    calls++;
    await hold?.future;
    if (fail) throw StateError('UAT answer failure');
    return 72.0;
  }
}

const _failureNote = "I couldn't answer that just now. Please try again.";

void main() {
  late Directory dir;
  late _Analytics analytics;
  late File log;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('assistant_screen_');
    log = File('${dir.path}/app.log');
    AppLogger.useFile(log);
    CurrencyFormatter.displayCurrency = 'INR';
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => dir.path,
    );
  });

  tearDown(() async {
    AppLogger.useFile(null);
    await AppDatabase.instance.close();
    await dir.delete(recursive: true);
  });

  /// Real database work only advances inside runAsync, so wait for [done] in
  /// short real-time steps instead of a fixed delay.
  Future<void> settle(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 300 && !done(); i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(done(), isTrue, reason: 'timed out waiting for the screen');
  }

  final welcome = find.textContaining('Hi! I am your');
  final answerCard = find.text('💰 Net worth');

  Future<void> open(WidgetTester tester, Finder ready) async {
    tester.view.physicalSize = const Size(900, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        accountsProvider.overrideWith((_) => TestAccounts([testBank()])),
        categoriesProvider.overrideWith((ref) => TestCategories(ref, [testFood])),
        authProvider.overrideWith((_) => TestAuth()),
        transactionsProvider.overrideWith((ref) => TestTransactions(ref, [testExpense(1, 'UAT_Row')])),
        analyticsProvider.overrideWith((ref) => analytics = _Analytics(ref)),
      ],
      child: MaterialApp(theme: ThemeData.dark(), home: const ChatbotPage()),
    ));
    await settle(tester, () => ready.evaluate().isNotEmpty);
  }

  Future<void> ask(WidgetTester tester, String question) async {
    await tester.enterText(find.byType(TextField), question);
    await tester.tap(find.byTooltip('Send'));
    await tester.pump();
  }

  bool sendEnabled(WidgetTester tester) =>
      tester.widget<IconButton>(find.widgetWithIcon(IconButton, Icons.send)).onPressed != null;

  Future<List<Map<String, Object?>>> savedRows(WidgetTester tester) async =>
      (await tester.runAsync(() async =>
          (await AppDatabase.instance.database).query('chatbot_message', orderBy: 'id')))!;

  testWidgets('66 a failed answer shows a message, frees Send, and the next question is answered', (tester) async {
    await open(tester, welcome);
    analytics.fail = true;

    await ask(tester, 'Account balances');
    expect(find.text('Investigating...'), findsOneWidget);
    await settle(tester, () => find.text(_failureNote).evaluate().isNotEmpty);

    expect(find.text('Investigating...'), findsNothing, reason: 'the wait indicator does not stay for good');
    expect(sendEnabled(tester), isTrue);
    expect(answerCard, findsNothing);
    expect(log.readAsStringSync(), contains('UAT answer failure'));

    analytics.fail = false;
    await ask(tester, 'Account balances');
    await settle(tester, () => answerCard.evaluate().isNotEmpty);
    expect(answerCard, findsOneWidget);
    expect(find.text(_failureNote), findsOneWidget);
    expect(find.text('Investigating...'), findsNothing);
  });

  testWidgets('66 while an answer is worked out Send is off and a second send is ignored', (tester) async {
    await open(tester, welcome);
    final gate = Completer<void>();
    analytics
      ..calls = 0
      ..hold = gate;

    await ask(tester, 'Account balances');
    await settle(tester, () => analytics.calls == 1);
    expect(sendEnabled(tester), isFalse);
    expect(find.text('Investigating...'), findsOneWidget);

    // The keyboard's own send key, the Send button and a suggestion chip.
    await tester.enterText(find.byType(TextField), 'Recent transactions');
    await tester.testTextInput.receiveAction(TextInputAction.send);
    await tester.pump();
    await tester.tap(find.byTooltip('Send'));
    await tester.tap(find.widgetWithText(ActionChip, 'Recent transactions'));
    await tester.pump();
    expect(find.descendant(of: find.byType(ListView), matching: find.text('Recent transactions')), findsNothing,
        reason: 'the second question was not sent');

    gate.complete();
    await settle(tester, () => answerCard.evaluate().isNotEmpty);
    expect(analytics.calls, 1, reason: 'one question was worked out once');
    expect(answerCard, findsOneWidget);
    expect(find.text('Investigating...'), findsNothing);
    expect(sendEnabled(tester), isTrue);
  });

  testWidgets('66 closing the screen while an answer is worked out does not touch the closed screen', (tester) async {
    await open(tester, welcome);
    final gate = Completer<void>();
    analytics
      ..calls = 0
      ..hold = gate;
    await ask(tester, 'Account balances');
    await settle(tester, () => analytics.calls == 1);

    await tester.pumpWidget(const SizedBox());
    gate.complete();
    // The rest of the answer needs no database, so pumping runs it to its end.
    await tester.pump();
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(log.existsSync() ? log.readAsStringSync() : '', isNot(contains('Assistant could not answer')));
    final rows = await savedRows(tester);
    expect(rows.where((r) => r['is_me'] == 0).length, 1, reason: 'only the welcome message; no answer was saved');
  });

  testWidgets('105 an answer is saved with its cards by name and shows again when the screen is reopened', (tester) async {
    await open(tester, welcome);
    await ask(tester, 'Account balances');
    await settle(tester, () => answerCard.evaluate().isNotEmpty);

    final saved = jsonDecode((await savedRows(tester)).last['text'] as String) as Map<String, dynamic>;
    final types = [for (final w in saved['widgets'] as List) (w as Map)['type']];
    expect(types, everyElement(isA<String>()));
    expect(types, contains('accountBalanceCard'));

    await tester.pumpWidget(const SizedBox());
    await open(tester, answerCard);
    expect(answerCard, findsOneWidget);
  });

  testWidgets('105 the welcome message groups digits and shows cash flow to the paisa', (tester) async {
    await open(tester, welcome);
    // The **marks** in the saved text show as bold, not as stars.
    expect(find.textContaining('- Net Worth: ₹0.00'), findsOneWidget);
    expect(find.textContaining('- Cash Flow: Income ₹0.00 / Expenses ₹0.00'), findsOneWidget);
    expect(find.textContaining('**'), findsNothing);
  });

  testWidgets('105 Clear History asks first: Cancel keeps everything, Clear deletes it', (tester) async {
    await open(tester, welcome);
    await ask(tester, 'Account balances');
    await settle(tester, () => answerCard.evaluate().isNotEmpty);
    expect((await savedRows(tester)).length, 3, reason: 'welcome, question, answer');

    Future<void> tapClear() async {
      await tester.tap(find.byTooltip('Clear Conversation History'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    await tapClear();
    expect(find.text('Clear conversation history?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Clear conversation history?'), findsNothing);
    expect(answerCard, findsOneWidget);
    expect((await savedRows(tester)).length, 3, reason: 'Cancel deletes nothing');

    await tapClear();
    await tester.tap(find.text('Clear'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await settle(tester, () => answerCard.evaluate().isEmpty && welcome.evaluate().isNotEmpty);

    final rows = await savedRows(tester);
    expect(rows.length, 1, reason: 'only the new welcome message');
    expect(rows.single['text'] as String, startsWith('Hi! I am your'));
  });

  testWidgets('OFF-06 an answer to a question the reader placed is not called unmatched', (tester) async {
    await open(tester, welcome);
    Future<String> confidenceOf(String question) async {
      await ask(tester, question);
      await settle(tester, () => sendEnabled(tester));
      final saved = jsonDecode((await savedRows(tester)).last['text'] as String) as Map<String, dynamic>;
      final scope = (saved['widgets'] as List).cast<Map<String, dynamic>>().firstWhere((w) => w['type'] == 'scopeCard');
      return (scope['data'] as Map)['confidenceLine'] as String;
    }

    const unmatched = 'I could not match this question exactly';
    for (final q in ['How to save more?', 'How much did I spend this month?', 'UPI payments above 500']) {
      expect(await confidenceOf(q), isNot(contains(unmatched)), reason: q);
    }
    expect(await confidenceOf('Tell me something'), contains(unmatched), reason: 'the planner could not place it');
  });

  testWidgets('QA-13 a bare record opens Quick add with its words in the box, and gets no answer', (tester) async {
    await open(tester, welcome);
    analytics.calls = 0;
    const record = 'spent 100 on pani puri';
    await ask(tester, record);
    final sheet = find.byType(QuickAddSheet);
    await settle(tester, () => sheet.evaluate().isNotEmpty);

    // The box itself: the record is also one of the sheet's example chips.
    expect(tester.widget<TextField>(find.descendant(of: sheet, matching: find.byType(TextField))).controller!.text,
        record, reason: 'the words are in the box; nothing is saved until send is tapped there');
    expect(find.textContaining('To add a record, use the Quick add button on the Dashboard.'), findsOneWidget);
    expect(find.textContaining('the small one above +'), findsNothing);
    expect(analytics.calls, 0, reason: 'a record is not answered');
    expect((await savedRows(tester)).last['text'], startsWith('To add a record'));
  });

  testWidgets('F1 MISS-02 a question that mentions a spend is answered first, then told nothing was recorded',
      (tester) async {
    await open(tester, welcome);
    Future<List<String>> answer(String question) async {
      await ask(tester, question);
      await settle(tester, () => sendEnabled(tester));
      return [for (final r in await savedRows(tester)) r['text'] as String];
    }

    for (final q in ['my salary is 50000 how much can i save', 'I spent 5000 on food this month, help me cut down']) {
      final rows = await answer(q);
      expect(rows.last, startsWith('Nothing from this message was recorded.'), reason: q);
      expect(rows[rows.length - 2], contains('"isStructured":true'), reason: 'the answer comes first: $q');
    }
    final rows = await answer('spent above 500 last month');
    expect(rows.last, contains('"isStructured":true'), reason: 'an amount bound asks about records: no hint');
    expect(find.byType(QuickAddSheet), findsNothing);
  });

  testWidgets('OFF-09 the comparison card names the span asked about and the span it is set against', (tester) async {
    await open(tester, welcome);
    await ask(tester, 'Why did expenses increase?');
    await settle(tester, () => sendEnabled(tester));
    // A running month is named by its days so far ("1–25 December 2026"), so only the shape is pinned.
    expect(find.textContaining(RegExp(r'^Spending in .+ was the same as in .+\.$')), findsOneWidget);
  });

  testWidgets('OFF-15 reopening shows the month as it is now after the history, without saving it', (tester) async {
    await open(tester, welcome);
    await ask(tester, 'Account balances');
    await settle(tester, () => answerCard.evaluate().isNotEmpty);

    await tester.pumpWidget(const SizedBox());
    await open(tester, answerCard);
    // The saved welcome opens with the greeting; the fresh figures come after the answer.
    final fresh = find.textContaining(RegExp(r'^Here is .+ so far:'));
    await settle(tester, () => fresh.evaluate().isNotEmpty);
    expect(fresh, findsOneWidget);
    expect((await savedRows(tester)).length, 3, reason: 'welcome, question, answer: the fresh figures are not saved');
  });

  testWidgets('M2 an answer the AI wrote shows the phone\'s chart under it again when the chat reopens',
      (tester) async {
    await open(tester, welcome);
    // As the AI path saves it: the question, then the AI's plain text with the phone's chart type.
    await tester.runAsync(() async {
      final db = await AppDatabase.instance.database;
      final at = DateTime.now().toIso8601String();
      await db.insert('chatbot_message',
          {'text': 'Compare November vs October', 'is_me': 1, 'timestamp': at, 'chart_type': null});
      await db.insert('chatbot_message',
          {'text': 'UAT_AI answer about both months', 'is_me': 0, 'timestamp': at, 'chart_type': 'bar'});
    });

    await tester.pumpWidget(const SizedBox());
    await open(tester, find.textContaining('UAT_AI answer'));
    await settle(tester, () => find.byType(ChatBarChart).evaluate().isNotEmpty);
    expect(find.byType(ChatBarChart), findsOneWidget);
    expect(find.textContaining('UAT_AI answer'), findsOneWidget, reason: 'the AI text stays a plain bubble');
  });

  testWidgets('F14 a long question wraps in the box, the send key sends, and a chip keeps the draft', (tester) async {
    await open(tester, welcome);
    final box = tester.widget<TextField>(find.byType(TextField));
    expect(box.maxLines, 4);
    expect(box.textInputAction, TextInputAction.send);

    await tester.enterText(find.byType(TextField), 'UAT_draft question');
    await tester.tap(find.widgetWithText(ActionChip, 'Account balances'));
    await tester.pump();
    await settle(tester, () => answerCard.evaluate().isNotEmpty && sendEnabled(tester));
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, 'UAT_draft question');

    await tester.showKeyboard(find.byType(TextField));
    await tester.testTextInput.receiveAction(TextInputAction.send);
    await tester.pump();
    await settle(tester, () => sendEnabled(tester));
    final asked = [for (final r in await savedRows(tester)) if (r['is_me'] == 1) r['text']];
    expect(asked, ['Account balances', 'UAT_draft question'], reason: 'the send key sent the draft');
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, isEmpty);
  });

  testWidgets('the screen is an offline assistant with no cloud switch or consent prompt', (tester) async {
    await open(tester, welcome);
    expect(find.text('Offline assistant'), findsOneWidget);
    expect(find.byType(Switch), findsNothing);
    for (final gone in ['Gemini', 'cloud assistant', 'Enable cloud mode']) {
      expect(find.textContaining(gone), findsNothing, reason: gone);
    }
  });
}
