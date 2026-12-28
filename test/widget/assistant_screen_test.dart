import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:money_manager/core/agent/assistant_history.dart';
import 'package:money_manager/core/agent/ui_adapter.dart';
import 'package:money_manager/core/ai/ai_connection.dart';
import 'package:money_manager/core/ai/ai_connection_store.dart';
import 'package:money_manager/core/database/database.dart';
import 'package:money_manager/core/utils/app_logger.dart';
import 'package:money_manager/core/utils/currency_formatter.dart';
import 'package:money_manager/pages/more/chatbot_page.dart';
import 'package:money_manager/pages/more/widgets/chat_history_drawer.dart';
import 'package:money_manager/pages/more/widgets/chat_widgets.dart';
import 'package:money_manager/pages/transactions/quick_add_sheet.dart';
import 'package:money_manager/providers/accounts_provider.dart';
import 'package:money_manager/providers/analytics_provider.dart';
import 'package:money_manager/providers/auth_provider.dart';
import 'package:money_manager/providers/categories_provider.dart';
import 'package:money_manager/providers/debts_provider.dart';
import 'package:money_manager/providers/savings_goals_provider.dart';
import 'package:money_manager/providers/transactions_provider.dart';
import 'package:money_manager/theme/app_theme.dart';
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

/// A connected AI, without the phone's secure storage.
class _Connected extends AiConnectionNotifier {
  @override
  Future<void> load() async => state = const AiConnection(
      providerId: 'openai', apiKey: 'test-key-not-real', model: 'uat-model', baseUrl: 'https://uat.invalid/v1');
}

const _failureNote = "Sorry, I couldn't answer that just now. Please try asking me again.";
const _working = 'Looking through your records…';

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
    // As for a user who was asked for the assistant's name before, or that question would cover the chat.
    FlutterSecureStorage.setMockInitialValues({'assistant_name_v1': ''});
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

  // The empty chat shows its greeting once this month's figures are read.
  final welcome = find.textContaining("I'm your finance advisor.");
  final box = find.descendant(of: find.byType(ChatComposer), matching: find.byType(TextField));
  final answerCard = find.text('💰 Net worth');
  final messages = find.byType(CustomScrollView);

  Future<void> open(WidgetTester tester, Finder ready,
      {Size size = const Size(900, 1800), double textScale = 1, ThemeData? theme, http.Client? ai}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        accountsProvider.overrideWith((_) => TestAccounts([testBank()])),
        categoriesProvider.overrideWith((ref) => TestCategories(ref, [testFood])),
        authProvider.overrideWith((_) => TestAuth()),
        transactionsProvider.overrideWith((ref) => TestTransactions(ref, [testExpense(1, 'UAT_Row')])),
        analyticsProvider.overrideWith((ref) => analytics = _Analytics(ref)),
        if (ai != null) aiConnectionProvider.overrideWith((_) => _Connected()),
        if (ai != null) chatHttpClientProvider.overrideWithValue(ai),
      ],
      child: MaterialApp(theme: theme ?? ThemeData.dark(), home: const ChatbotPage()),
    ));
    await settle(tester, () => ready.evaluate().isNotEmpty);
    // Only an answer asks for the health score, so its stand-in is made here. The debts and goals it listens to
    // are then read too; the test waits for them, or they would block its own look into the database.
    final container = ProviderScope.containerOf(tester.element(find.byType(ChatbotPage)));
    container.read(analyticsProvider);
    await settle(tester,
        () => !container.read(debtsProvider).isLoading && !container.read(savingsGoalsProvider).isLoading);
  }

  Future<void> ask(WidgetTester tester, String question) async {
    await tester.enterText(box, question);
    await tester.tap(find.byTooltip('Send'));
    await tester.pump();
  }

  bool enabled(WidgetTester tester, String tooltip) =>
      tester
          .widget<IconButton>(find.ancestor(of: find.byTooltip(tooltip), matching: find.byType(IconButton)))
          .onPressed !=
      null;

  bool sendEnabled(WidgetTester tester) => enabled(tester, 'Send');

  /// Asks and waits until the answer is finished.
  Future<void> askFor(WidgetTester tester, String question) async {
    await ask(tester, question);
    await settle(tester, () => sendEnabled(tester));
  }

  final drawer = find.byType(ChatHistoryDrawer);
  Finder inDrawer(String text) => find.descendant(of: drawer, matching: find.text(text));

  /// Taps and lets the menu, dialog or drawer finish moving.
  Future<void> tapAnd(WidgetTester tester, Finder what) async {
    await tester.tap(what);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  Future<void> openHistory(WidgetTester tester, String chat) async {
    await tapAnd(tester, find.byTooltip('Chat history'));
    await settle(tester, () => inDrawer(chat).evaluate().isNotEmpty);
  }

  Future<void> newChat(WidgetTester tester) async {
    await tapAnd(tester, find.byTooltip('New chat'));
    await settle(tester, () => welcome.evaluate().isNotEmpty);
  }

  Future<List<Map<String, Object?>>> savedRows(WidgetTester tester) async =>
      (await tester.runAsync(() async =>
          (await AppDatabase.instance.database).query('chatbot_message', orderBy: 'id')))!;

  testWidgets('66 a failed answer shows a message, frees Send, and the next question is answered', (tester) async {
    await open(tester, welcome);
    analytics.fail = true;

    await ask(tester, 'Account balances');
    expect(find.text(_working), findsOneWidget);
    await settle(tester, () => find.text(_failureNote).evaluate().isNotEmpty);

    expect(find.text(_working), findsNothing, reason: 'the wait indicator does not stay for good');
    expect(sendEnabled(tester), isTrue);
    expect(answerCard, findsNothing);
    expect(log.readAsStringSync(), contains('UAT answer failure'));

    analytics.fail = false;
    await ask(tester, 'Account balances');
    await settle(tester, () => answerCard.evaluate().isNotEmpty);
    expect(answerCard, findsOneWidget);
    expect(find.text(_failureNote), findsOneWidget);
    expect(find.text(_working), findsNothing);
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
    expect(find.text(_working), findsOneWidget);

    // The keyboard's own send key, the Send button and a suggestion chip.
    await tester.enterText(box, 'Recent transactions');
    await tester.testTextInput.receiveAction(TextInputAction.send);
    await tester.pump();
    await tester.tap(find.byTooltip('Send'));
    final chip = find.widgetWithText(ActionChip, 'Recent transactions');
    await tester.ensureVisible(chip); // the row of chips is wider than the screen
    await tester.pump();
    await tester.tap(chip);
    await tester.pump();
    expect(find.descendant(of: messages, matching: find.text('Recent transactions')), findsNothing,
        reason: 'the second question was not sent');

    gate.complete();
    await settle(tester, () => answerCard.evaluate().isNotEmpty);
    expect(analytics.calls, 1, reason: 'one question was worked out once');
    expect(answerCard, findsOneWidget);
    expect(find.text(_working), findsNothing);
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
    expect(rows.map((r) => r['text']), ['Account balances'], reason: 'only the question; no answer was saved');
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

  testWidgets('105 an empty chat shows the figures of this month and starter questions, and saves nothing',
      (tester) async {
    await open(tester, welcome);
    // Digits are grouped and cash flow is to the paisa; the **marks** of the shared text are not shown.
    expect(find.text('Net Worth'), findsOneWidget);
    expect(find.text('₹0.00'), findsOneWidget);
    expect(find.text('Income ₹0.00 / Expenses ₹0.00'), findsOneWidget);
    expect(find.textContaining(RegExp(r'^.+ so far$')), findsOneWidget);
    expect(find.textContaining('**'), findsNothing);
    expect(find.byType(OutlinedButton), findsNWidgets(4));

    await newChat(tester);
    expect(await savedRows(tester), isEmpty);
    final sessions =
        await tester.runAsync(() async => (await AppDatabase.instance.database).query('chat_session'));
    expect(sessions, isEmpty, reason: 'a chat is saved with its first question');
  });

  testWidgets('105 Clear all chats asks first: Cancel keeps everything, Clear deletes it', (tester) async {
    await open(tester, welcome);
    await askFor(tester, 'Account balances');
    expect((await savedRows(tester)).length, 2, reason: 'question, answer');

    await openHistory(tester, 'Account balances');
    await tapAnd(tester, find.text('Clear all chats'));
    expect(find.text('Clear conversation history?'), findsOneWidget);
    await tapAnd(tester, find.text('Cancel'));
    expect(find.text('Clear conversation history?'), findsNothing);
    expect(answerCard, findsOneWidget);
    expect((await savedRows(tester)).length, 2, reason: 'Cancel deletes nothing');

    await tapAnd(tester, find.text('Clear all chats'));
    await tapAnd(tester, find.text('Clear'));
    await settle(tester, () => inDrawer('Account balances').evaluate().isEmpty && welcome.evaluate().isNotEmpty);
    expect(answerCard, findsNothing);
    expect(await savedRows(tester), isEmpty);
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
    expect(find.textContaining('use the Quick add button on the Dashboard'), findsOneWidget);
    expect(analytics.calls, 0, reason: 'a record is not answered');
    expect((await savedRows(tester)).last['text'], startsWith('That looks like a record to add'));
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
      expect(rows.last, startsWith("Just so you know, I haven't recorded anything from this message."), reason: q);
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

  testWidgets('OFF-15 reopening goes on with the latest chat, and a new chat shows the month as it is now',
      (tester) async {
    await open(tester, welcome);
    await askFor(tester, 'Account balances');

    await tester.pumpWidget(const SizedBox());
    await open(tester, answerCard);
    expect(welcome, findsNothing);
    await newChat(tester);
    expect(find.textContaining(RegExp(r'^.+ so far$')), findsOneWidget);
    expect((await savedRows(tester)).length, 2, reason: 'question, answer: the figures are not saved');
  });

  testWidgets('chats stay separate, and an earlier one opens from the history with only its own messages',
      (tester) async {
    await open(tester, welcome);
    await askFor(tester, 'Account balances');
    await newChat(tester);
    expect(answerCard, findsNothing);
    await askFor(tester, 'Recent transactions');

    final rows = await savedRows(tester);
    expect(rows.length, 4);
    expect(rows[0]['session_id'], rows[1]['session_id']);
    expect(rows[2]['session_id'], rows[3]['session_id']);
    expect(rows[2]['session_id'], isNot(rows[0]['session_id']));

    await openHistory(tester, 'Account balances');
    expect(inDrawer('Today'), findsOneWidget);
    final current = tester.widget<ListTile>(
        find.descendant(of: drawer, matching: find.widgetWithText(ListTile, 'Recent transactions')));
    expect(current.selected, isTrue, reason: 'the open chat is highlighted');

    await tapAnd(tester, inDrawer('Account balances'));
    await settle(tester, () => answerCard.evaluate().isNotEmpty);
    expect(drawer, findsNothing);
    expect(find.descendant(of: messages, matching: find.text('Recent transactions')), findsNothing);

    // The next question goes on with the opened chat.
    await askFor(tester, 'How to save more?');
    expect((await savedRows(tester)).last['session_id'], rows[0]['session_id']);
  });

  testWidgets('a follow-up in a chat opened again goes on from what that chat was about', (tester) async {
    await open(tester, welcome);
    await askFor(tester, 'How much did I spend on food last month?');
    await newChat(tester);
    await askFor(tester, 'and this month?');
    expect((await savedRows(tester)).last['text'], isNot(contains('**Food**')), reason: 'a new chat is about nothing yet');

    await openHistory(tester, 'How much did I spend on food last month?');
    await tapAnd(tester, inDrawer('How much did I spend on food last month?'));
    await settle(tester, () => find.text('How much did I spend on food last month?').evaluate().isNotEmpty && sendEnabled(tester));
    await askFor(tester, 'and this month?');
    expect((await savedRows(tester)).last['text'], contains('**Food**'));
  });

  testWidgets('while an answer is worked out the chat cannot be left, so it lands where it was asked', (tester) async {
    await open(tester, welcome);
    await askFor(tester, 'Recent transactions');
    await newChat(tester);
    final gate = Completer<void>();
    analytics
      ..calls = 0
      ..hold = gate;
    await ask(tester, 'Account balances');
    await settle(tester, () => analytics.calls == 1);
    expect(enabled(tester, 'New chat'), isFalse);
    expect(enabled(tester, 'Chat history'), isFalse);
    await tester.dragFrom(const Offset(1, 600), const Offset(400, 0));
    await tester.pump(const Duration(milliseconds: 400));
    expect(drawer, findsNothing, reason: 'nor by a swipe from the edge');

    gate.complete();
    await settle(tester, () => sendEnabled(tester));
    final rows = await savedRows(tester);
    expect(rows.length, 4);
    expect(rows[3]['session_id'], rows[2]['session_id']);
    expect(rows[3]['session_id'], isNot(rows[0]['session_id']));
    expect(enabled(tester, 'New chat'), isTrue);
  });

  testWidgets('an AI answer shows as it is written, Stop keeps its words, and the AI gets only the open chat',
      (tester) async {
    final asked = <String>[];
    final replies = <StreamController<List<int>>>[];
    void write(String words, {bool last = false}) => replies.last.add(utf8.encode('data: ${jsonEncode({
          'choices': [
            {'delta': {'content': words}, if (last) 'finish_reason': 'stop'}
          ]
        })}\n\n'));

    final service = MockClient.streaming((request, body) async {
      asked.add(await body.bytesToString());
      replies.add(StreamController<List<int>>());
      return http.StreamedResponse(replies.last.stream, 200, headers: {'content-type': 'text/event-stream'});
    });

    await open(tester, welcome, ai: service);
    // The ₹500 the AI answers with: an amount that is not in the records is asked for again.
    await tester.runAsync(() async {
      final db = await AppDatabase.instance.database;
      final day = DateTime.now().toIso8601String().substring(0, 10);
      final bank = await db.insert('account', {
        'name': 'UAT_Bank', 'type': 'Bank', 'balance': 0, 'balance_minor': 0, 'initial_balance': 0,
        'initial_balance_minor': 0, 'icon': 'x', 'color': '#000000', 'is_shared': 0, 'created_at': day,
      });
      final kind = await db.insert('category', {'name': 'UAT_Kind', 'icon': 'x', 'color': '000000', 'type': 'expense'});
      await db.insert('transaction_log', {
        'account_id': bank, 'category_id': kind, 'title': 'House rent', 'amount': 500, 'amount_minor': 50000,
        'type': 'expense', 'date': day, 'created_at': day,
      });
    });
    await ask(tester, 'How much did I spend this month?');
    await settle(tester, () => asked.length == 1);
    write('You spent **₹500** this month.');
    await settle(tester, () => find.text('You spent ₹500 this month.').evaluate().isNotEmpty);
    expect(find.byTooltip('Send'), findsNothing);
    expect(find.byTooltip('Stop'), findsOneWidget);
    expect(enabled(tester, 'New chat'), isFalse);
    write('\nCONFIDENCE: 90', last: true);
    unawaited(replies.last.close());
    await settle(tester, () => find.byTooltip('Send').evaluate().isNotEmpty && sendEnabled(tester));
    expect(find.text('You spent ₹500 this month.'), findsOneWidget);
    final confidence = find.textContaining(RegExp(r'^Confidence: '));
    expect(confidence, findsNothing, reason: 'kept behind its button');
    await tapAnd(tester, find.text('Details'));
    expect(confidence, findsOneWidget);
    await tapAnd(tester, find.text('Details'));
    expect(confidence, findsNothing);

    await ask(tester, 'and last month?');
    await settle(tester, () => asked.length == 2);
    expect(asked[1], contains('How much did I spend this month?'), reason: 'a follow-up needs the question before it');
    await tester.tap(find.byTooltip('Stop'));
    await settle(tester, () => find.byTooltip('Send').evaluate().isNotEmpty && sendEnabled(tester));
    expect(find.textContaining('No problem, you stopped the AI.'), findsOneWidget);

    await newChat(tester);
    await ask(tester, 'What did I spend on food?');
    await settle(tester, () => asked.length == 3);
    expect(asked[2], isNot(contains('How much did I spend this month?')), reason: 'nothing of another chat is sent');
    write('You spent little on food');
    await settle(tester, () => find.text('You spent little on food').evaluate().isNotEmpty);
    await tester.tap(find.byTooltip('Stop'));
    await settle(tester, () => find.byTooltip('Send').evaluate().isNotEmpty && sendEnabled(tester));

    final rows = await savedRows(tester);
    expect(rows.last['text'], startsWith('You spent little on food …\n\n(You stopped this answer.)\n\nConfidence: '));
    expect(rows.last['session_id'], rows[rows.length - 2]['session_id']);
    expect(rows.last['session_id'], isNot(rows.first['session_id']));

    // The service ends the two stopped replies.
    for (final reply in replies) {
      unawaited(reply.close());
    }
    await tester.pump();
  });

  testWidgets('a new user names the assistant once, and calling it by name does not change the question', (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    final asked = <String>[];
    bool idle() => find.byTooltip('Send').evaluate().isNotEmpty && sendEnabled(tester);
    final service = MockClient.streaming((request, body) async {
      asked.add(await body.bytesToString());
      final words = jsonEncode({
        'choices': [
          {'delta': {'content': 'UAT answer.\nCONFIDENCE: 90'}, 'finish_reason': 'stop'}
        ]
      });
      return http.StreamedResponse(Stream.value(utf8.encode('data: $words\n\n')), 200,
          headers: {'content-type': 'text/event-stream'});
    });
    await open(tester, find.text('What would you like to call me?'), ai: service);
    await tester.enterText(find.widgetWithText(TextField, 'Name'), 'Maya');
    await tester.tap(find.text('Save'));
    await settle(tester, () => find.textContaining("I'm Maya, your finance advisor.").evaluate().isNotEmpty);
    await tester.pumpAndSettle();
    expect(find.text('Maya'), findsOneWidget, reason: 'the title of the chat');

    await ask(tester, 'Hey Maya, how much did I spend this month?');
    await settle(tester, () => asked.length == 1 && find.text('UAT answer.').evaluate().isNotEmpty && idle());
    expect(asked.single, contains('Question: how much did I spend this month?'));
    expect(find.text('Hey Maya, how much did I spend this month?'), findsOneWidget, reason: 'shown as it was typed');

    await ask(tester, "what's your name?");
    await settle(tester, () => find.textContaining('To change my name').evaluate().isNotEmpty && idle());
    expect(asked.length, 1, reason: 'the phone answers this one');

    await tester.pumpWidget(const SizedBox());
    await open(tester, find.text('UAT answer.'), ai: service);
    await tester.pumpAndSettle();
    expect(find.text('What would you like to call me?'), findsNothing, reason: 'asked only once');
  });

  testWidgets('the name question closed with Back is not asked again', (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    final question = find.text('What would you like to call me?');
    await open(tester, question);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(question, findsNothing);

    await tester.pumpWidget(const SizedBox());
    await open(tester, welcome);
    await tester.pumpAndSettle();
    expect(question, findsNothing);
  });

  testWidgets('a chat closed while the AI answers waits for that answer when it is opened again', (tester) async {
    final asked = <String>[];
    final reply = StreamController<List<int>>();
    final service = MockClient.streaming((request, body) async {
      asked.add(await body.bytesToString());
      return http.StreamedResponse(reply.stream, 200, headers: {'content-type': 'text/event-stream'});
    });
    await open(tester, welcome, ai: service);
    await ask(tester, 'How much did I spend this month?');
    await settle(tester, () => asked.length == 1);

    await tester.pumpWidget(const SizedBox());
    await open(tester, find.text(_working), ai: service);
    expect(find.text('How much did I spend this month?'), findsOneWidget);
    expect(sendEnabled(tester), isFalse);
    expect(enabled(tester, 'New chat'), isFalse);
    await ask(tester, 'What did I spend on food?');
    expect(asked.length, 1, reason: 'one question at a time, also from the screen opened again');

    reply.add(utf8.encode('data: ${jsonEncode({
          'choices': [
            {'delta': {'content': 'UAT month answer.\nCONFIDENCE: 90'}, 'finish_reason': 'stop'}
          ]
        })}\n\n'));
    unawaited(reply.close());
    await settle(tester, () => sendEnabled(tester));
    expect(find.text('UAT month answer.'), findsOneWidget);
    expect(find.text(_working), findsNothing);
    expect(find.byTooltip('Ask again'), findsOneWidget);
    final rows = await savedRows(tester);
    expect([for (final r in rows) (r['text'] as String).split('\n').first],
        ['How much did I spend this month?', 'UAT month answer.']);
  });

  testWidgets('a follow-up is about the question before it, also when the phone answered that one', (tester) async {
    final asked = <String>[];
    final replies = <StreamController<List<int>>>[];
    final service = MockClient.streaming((request, body) async {
      asked.add(await body.bytesToString());
      replies.add(StreamController<List<int>>());
      return http.StreamedResponse(replies.last.stream, 200, headers: {'content-type': 'text/event-stream'});
    });
    await open(tester, welcome, ai: service);
    await tester.runAsync(() async {
      final db = await AppDatabase.instance.database;
      final now = DateTime.now();
      final day = DateTime(now.year, now.month - 1, 10).toIso8601String().substring(0, 10);
      final bank = await db.insert('account', {
        'name': 'UAT_Bank', 'type': 'Bank', 'balance': 0, 'balance_minor': 0, 'initial_balance': 0,
        'initial_balance_minor': 0, 'icon': 'x', 'color': '#000000', 'is_shared': 0, 'created_at': day,
      });
      final kind = await db.insert('category', {'name': 'UAT_Kind', 'icon': 'x', 'color': '000000', 'type': 'expense'});
      for (final title in ['House rent', 'Uber ride']) {
        await db.insert('transaction_log', {
          'account_id': bank, 'category_id': kind, 'title': title, 'amount': 100, 'amount_minor': 10000,
          'type': 'expense', 'date': day, 'created_at': day,
        });
      }
    });
    Future<void> stop() async {
      await tester.tap(find.byTooltip('Stop'));
      await settle(tester, () => find.byTooltip('Send').evaluate().isNotEmpty && sendEnabled(tester));
    }

    await ask(tester, 'how much is my rent?');
    await settle(tester, () => asked.length == 1);
    replies.last.add(utf8.encode('data: ${jsonEncode({
          'choices': [
            {'delta': {'content': 'UAT rent answer.\nCONFIDENCE: 90'}, 'finish_reason': 'stop'}
          ]
        })}\n\n'));
    unawaited(replies.last.close());
    await settle(tester, () => find.byTooltip('Send').evaluate().isNotEmpty && sendEnabled(tester));
    await ask(tester, 'how much on uber?');
    await settle(tester, () => asked.length == 2);
    await stop(); // the phone answers instead
    await ask(tester, 'and last month?');
    await settle(tester, () => asked.length == 3);
    final sent = ((jsonDecode(asked[2]) as Map)['messages'] as List).last['content'] as String;
    final facts = jsonDecode(RegExp(r'^My records \(JSON\): (.*)$', multiLine: true).firstMatch(sent)![1]!) as Map;
    expect([for (final g in (facts['matching_records'] as Map)['groups'] as List) (g as Map)['title']], ['Uber ride']);
    await stop();
    for (final reply in replies) {
      unawaited(reply.close());
    }
    await tester.pump();
  });

  testWidgets('Show earlier messages keeps the reader at the message they were at', (tester) async {
    await open(tester, welcome);
    await tester.runAsync(() async {
      final db = await AppDatabase.instance.database;
      final at = DateTime.now().toIso8601String();
      for (var i = 1; i <= 65; i++) {
        await db.insert('chatbot_message', {'text': 'UAT_q$i', 'is_me': 1, 'timestamp': at});
        await db.insert('chatbot_message',
            {'text': List.filled(1 + i % 7, 'UAT_a$i some words of an answer').join('\n\n'), 'is_me': 0, 'timestamp': at});
      }
    });
    await tester.pumpWidget(const SizedBox());
    const phone = Size(360, 740);
    await open(tester, find.text('UAT_q65'), size: phone);
    final list = tester.widget<CustomScrollView>(messages).controller!;
    final earlier = find.text('Show earlier messages');
    Future<void> toTop() async {
      for (var i = 0; i < 3; i++) {
        list.jumpTo(list.position.minScrollExtent);
        await tester.pump();
      }
    }

    await tester.pump(const Duration(seconds: 1)); // it has gone to the newest message
    await toTop();
    final before = tester.getTopLeft(find.text('UAT_q36'));
    await tester.tap(earlier);
    await settle(tester, () => find.textContaining('UAT_a35').evaluate().isNotEmpty);
    expect(tester.getTopLeft(find.text('UAT_q36')), before, reason: 'the older ones are added above it');
    await toTop();
    await tester.tap(earlier);
    await settle(tester, () => earlier.evaluate().isEmpty);
    await toTop();
    expect(find.text('UAT_q1'), findsOneWidget);
    expect(tester.getTopLeft(find.text('UAT_q1')).dy, lessThan(tester.getTopLeft(find.textContaining('UAT_a1 ').first).dy));
  });

  testWidgets('while searching the chats, the last one can be scrolled out from behind the keyboard', (tester) async {
    await open(tester, welcome, size: const Size(360, 640));
    await tester.runAsync(() async {
      final db = await AppDatabase.instance.database;
      for (var i = 1; i <= 12; i++) {
        final at = DateTime(2026, 1, 30 - i).toIso8601String();
        await db.insert('chat_session', {'title': 'UAT_chat $i', 'created_at': at, 'updated_at': at});
      }
    });
    await openHistory(tester, 'UAT_chat 1');
    await tester.showKeyboard(find.descendant(of: drawer, matching: find.byType(TextField)));
    tester.view.viewInsets = const FakeViewPadding(bottom: 280);
    await tester.pump();
    expect(tester.takeException(), isNull);
    final list = find.descendant(of: drawer, matching: find.byType(ListView));
    final position = tester.state<ScrollableState>(find.descendant(of: list, matching: find.byType(Scrollable))).position;
    for (var i = 0; i < 3; i++) {
      position.jumpTo(position.maxScrollExtent);
      await tester.pump();
    }
    expect(tester.getRect(find.widgetWithText(ListTile, 'UAT_chat 12')).bottom, lessThanOrEqualTo(640 - 280));
  });

  testWidgets('messages saved before chats had sessions are kept, and open from the history', (tester) async {
    await open(tester, welcome);
    await tester.runAsync(() async {
      final db = await AppDatabase.instance.database;
      const at = '2026-01-05T10:00:00.000';
      await db.insert('chatbot_message', {'text': 'UAT_old question', 'is_me': 1, 'timestamp': at});
      await db.insert('chatbot_message', {
        'text': 'UAT_old answer\n- **Food**: 500\n1. First step\n\nConfidence: High (92%) · based on 6 full months',
        'is_me': 0,
        'timestamp': at,
      });
    });
    await tester.pumpWidget(const SizedBox());
    await open(tester, welcome); // last used long ago: a new chat, not this one

    await openHistory(tester, 'Earlier chat');
    expect(inDrawer('Older'), findsOneWidget);
    await tapAnd(tester, inDrawer('Earlier chat'));
    await settle(tester, () => find.text('UAT_old answer').evaluate().isNotEmpty);
    expect(find.text('UAT_old question'), findsOneWidget);
    // List lines and the confidence line are laid out apart from the words.
    expect(find.text('•'), findsOneWidget);
    expect(find.text('Food: 500', findRichText: true), findsOneWidget);
    expect(find.text('1.'), findsOneWidget);
    await tapAnd(tester, find.text('Details'));
    expect(find.text('Confidence: High (92%) · based on 6 full months'), findsOneWidget);
  });

  testWidgets('a chat can be renamed, and is found by its name or by a question in it', (tester) async {
    await open(tester, welcome);
    await askFor(tester, 'Account balances');
    await openHistory(tester, 'Account balances');
    await tapAnd(tester, find.byTooltip('Chat options'));
    await tapAnd(tester, find.text('Rename'));
    final name = find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField));
    expect(tester.widget<TextField>(name).controller!.text, 'Account balances');
    await tester.enterText(name, 'UAT trip plan');
    await tapAnd(tester, find.text('Save'));
    await settle(tester, () => inDrawer('UAT trip plan').evaluate().isNotEmpty);

    final search = find.descendant(of: drawer, matching: find.byType(TextField));
    await tester.enterText(search, 'no such chat');
    await settle(tester, () => inDrawer('No chat matches that.').evaluate().isNotEmpty);
    expect(inDrawer('UAT trip plan'), findsNothing);
    await tester.enterText(search, 'balances');
    await settle(tester, () => inDrawer('UAT trip plan').evaluate().isNotEmpty);
  });

  testWidgets('deleting a chat asks first, and deleting the open one leaves a new chat', (tester) async {
    await open(tester, welcome);
    await askFor(tester, 'Recent transactions');
    await newChat(tester);
    await askFor(tester, 'Account balances');
    await openHistory(tester, 'Account balances');

    Future<void> tapDelete() async {
      await tapAnd(tester, find.byTooltip('Chat options').first); // the newest chat
      await tapAnd(tester, find.text('Delete'));
      expect(find.text('Delete this chat?'), findsOneWidget);
    }

    await tapDelete();
    await tapAnd(tester, find.text('Cancel'));
    expect((await savedRows(tester)).length, 4, reason: 'Cancel deletes nothing');
    expect(answerCard, findsOneWidget);

    await tapDelete();
    await tapAnd(tester, find.widgetWithText(TextButton, 'Delete'));
    await settle(tester, () => inDrawer('Account balances').evaluate().isEmpty && welcome.evaluate().isNotEmpty);
    expect(inDrawer('Recent transactions'), findsOneWidget, reason: 'the other chat stays');
    expect((await savedRows(tester)).first['text'], 'Recent transactions');
    expect((await savedRows(tester)).length, 2);
  });

  testWidgets('an answer can be copied, and Ask again asks the newest question once more', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String;
      return null;
    });
    addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await open(tester, welcome);
    await askFor(tester, 'How to save more?');

    await tester.tap(find.byTooltip('Copy answer'));
    await tester.pump();
    expect(copied, isNotEmpty);
    expect(copied, isNot(contains('**')));
    expect(find.byIcon(Icons.check_rounded), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing, reason: 'it would cover the question box');
    await tester.pump(const Duration(seconds: 2));
    expect(find.byIcon(Icons.check_rounded), findsNothing);

    await tester.tap(find.byTooltip('Ask again'));
    await tester.pump();
    expect(find.byTooltip('Ask again'), findsNothing, reason: 'not while the answer is worked out');
    await settle(tester, () => sendEnabled(tester));
    final asked = [for (final r in await savedRows(tester)) if (r['is_me'] == 1) r['text']];
    expect(asked, ['How to save more?', 'How to save more?']);
    expect(find.byTooltip('Ask again'), findsOneWidget, reason: 'only under the newest answer');
  });

  for (final (name, theme) in [('light', AppTheme.light), ('dark', AppTheme.dark)]) {
    testWidgets('nothing overflows on a 320 px phone with 200% text, $name', (tester) async {
      const phone = Size(320, 640);
      const long = 'UAT_Household groceries and supplies';
      await open(tester, welcome, size: phone, textScale: 2, theme: theme);
      expect(tester.takeException(), isNull, reason: 'the empty chat');
      await tester.enterText(box, 'UAT a long question that wraps over many lines ' * 3);
      await tester.pump();
      expect(tester.takeException(), isNull, reason: 'the box with four lines');

      // One saved answer with every card.
      final cards = {
        UiComponentType.scopeCard: {
          'transactions': 1234, 'accounts': 12, 'dateRange': 'December 2026',
          'confidenceLine': 'Confidence: High (92%) · based on 6 full months of records',
        },
        UiComponentType.evidenceCard: {'checklist': [long]},
        UiComponentType.accountBalanceCard: {
          'totalBalance': 12345678.9,
          'accounts': [{'name': long, 'balance': 12345678.9}],
        },
        UiComponentType.recentTransactionsCard: {
          'transactions': [
            {'title': long, 'amount': 12345678.9, 'date': '2026-12-01', 'category': long, 'type': 'expense'},
          ],
        },
        UiComponentType.budgetBlueprintCard: {
          'income': 12345678.9, 'expense': 2345678.9, 'savings': 9999999.0,
          'budgets': [{'name': long, 'limit': 1000.0, 'spent': 12345678.9, 'percent': 1.2}],
        },
        UiComponentType.budgetProgressCard: {
          'budgets': [{'name': long, 'limit': 1000.0, 'spent': 12345678.9, 'percent': 1.2}],
        },
        UiComponentType.goalProgressCard: {
          'goals': [{'name': long, 'target': 12345678.9, 'current': 1000.0, 'percent': 0.1}],
        },
        UiComponentType.aiInsightCard: {'title': long, 'detail': long},
        UiComponentType.largestTransactionCard: {
          'title': long, 'amount': 12345678.9, 'date': '2026-12-01', 'category': long, 'pctOfMonthly': 40.0,
        },
        UiComponentType.comparisonTableCard: {
          'absoluteIncrease': 12345678.9, 'percentageIncrease': 12.5, 'causes': [long],
        },
        UiComponentType.decisionCard: {
          'isAffordable': false, 'price': 12345678.9, 'decisionText': long, 'recommendationText': long,
        },
        UiComponentType.healthScore: {'overallScore': 72.0, 'source': financialHealthSource},
        UiComponentType.summary: {'text': 'UAT_every card\n- **Food**: $long\n1. $long'},
        UiComponentType.insights: {'list': [long]},
        UiComponentType.motivationalMessage: {'text': long},
        UiComponentType.followUps: {'list': [long, long]},
      };
      await tester.runAsync(() async {
        final db = await AppDatabase.instance.database;
        final at = DateTime.now().toIso8601String();
        await db.insert('chatbot_message', {'text': long, 'is_me': 1, 'timestamp': at});
        await db.insert('chatbot_message', {
          'text': jsonEncode({
            'isStructured': true,
            'answerVersion': assistantAnswerVersion,
            'scoreSource': financialHealthSource,
            'widgets': [for (final e in cards.entries) savedComponent(UiComponent(type: e.key, data: e.value))],
          }),
          'is_me': 0,
          'timestamp': at,
        });
      });
      await tester.pumpWidget(const SizedBox());
      await open(tester, find.text('UAT_every card'), size: phone, textScale: 2, theme: theme);
      expect(tester.takeException(), isNull, reason: 'an answer with every card');

      await tapAnd(tester, find.byTooltip('Chat history'));
      await settle(tester, () => inDrawer('Earlier chat').evaluate().isNotEmpty);
      expect(tester.takeException(), isNull, reason: 'the chat history');
      await tapAnd(tester, find.byTooltip('Chat options'));
      await tapAnd(tester, find.text('Delete'));
      expect(find.text('Delete this chat?'), findsOneWidget);
      expect(tester.takeException(), isNull, reason: 'the question before deleting');
    });
  }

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
    expect(find.textContaining('UAT_AI answer'), findsOneWidget, reason: 'the AI text stays plain text');
  });

  testWidgets('F14 a long question wraps in the box, the send key sends, and a chip keeps the draft', (tester) async {
    await open(tester, welcome);
    TextField field() => tester.widget<TextField>(box);
    expect(field().maxLines, 4);
    expect(field().textInputAction, TextInputAction.send);

    await tester.enterText(box, 'UAT_draft question');
    await tester.tap(find.widgetWithText(OutlinedButton, 'Account balances'));
    await tester.pump();
    await settle(tester, () => answerCard.evaluate().isNotEmpty && sendEnabled(tester));
    expect(field().controller!.text, 'UAT_draft question');

    await tester.showKeyboard(box);
    await tester.testTextInput.receiveAction(TextInputAction.send);
    await tester.pump();
    await settle(tester, () => sendEnabled(tester));
    final asked = [for (final r in await savedRows(tester)) if (r['is_me'] == 1) r['text']];
    expect(asked, ['Account balances', 'UAT_draft question'], reason: 'the send key sent the draft');
    expect(field().controller!.text, isEmpty);
  });

  testWidgets('the screen is an advisor on this phone with no cloud switch or consent prompt', (tester) async {
    await open(tester, welcome);
    expect(find.text('Finance Advisor'), findsOneWidget);
    expect(find.text('On this phone'), findsOneWidget);
    expect(find.byTooltip('Back'), findsOneWidget);
    expect(find.byType(Switch), findsNothing);
    for (final gone in ['Gemini', 'cloud assistant', 'Enable cloud mode']) {
      expect(find.textContaining(gone), findsNothing, reason: gone);
    }
  });
}
