import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/core/agent/assistant_history.dart';
import 'package:money_manager/core/agent/coaching_engine.dart';
import 'package:money_manager/core/agent/decision_engine.dart';
import 'package:money_manager/core/agent/evaluation_engine.dart';
import 'package:money_manager/core/agent/execution_plan.dart';
import 'package:money_manager/core/agent/financial_brain.dart';
import 'package:money_manager/core/agent/insight_engine.dart';
import 'package:money_manager/core/agent/investigation_engine.dart';
import 'package:money_manager/core/agent/metrics_engine.dart';
import 'package:money_manager/core/agent/planner.dart';
import 'package:money_manager/core/agent/prediction_engine.dart';
import 'package:money_manager/core/agent/retriever.dart';
import 'package:money_manager/core/agent/scenario_engine.dart';
import 'package:money_manager/core/agent/score_engine.dart';
import 'package:money_manager/core/agent/ui_adapter.dart';
import 'package:money_manager/core/database/database.dart';
import 'package:money_manager/core/utils/currency_formatter.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Audit v2 rows 56, 57, 59, 61 and 105 (Assistant), on disposable INR rows.
///
/// "Today" is 17 December 2026 for every question. Every expected figure was
/// added up by hand in rupees.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  DateTime today() => DateTime(2026, 12, 17);
  RulePlanner planner() => RulePlanner(now: today);
  Future<ExecutionPlan> plan(String q) => planner().plan(q, ConversationMemory());

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });
  setUp(() => CurrencyFormatter.displayCurrency = 'INR');

  group('answers from the database', () {
    late Directory dir;
    late Database db;
    late int bank;
    late int other;

    Future<int> account(String name, String type, int minor, {bool archived = false}) => db.insert('account', {
          'name': name, 'type': type,
          'balance': minor / 100, 'balance_minor': minor,
          'initial_balance': minor / 100, 'initial_balance_minor': minor,
          'icon': 'x', 'color': '#000000', 'is_shared': 0, 'created_at': '2026-01-01',
          'is_archived': archived ? 1 : 0,
        });

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('assistant_rows_');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (_) async => dir.path,
      );
      db = await AppDatabase.instance.database;
      for (final table in ['transaction_log', 'account', 'savings_goal', 'budget']) {
        await db.delete(table);
      }
      bank = await account('UAT_Bank', 'Bank', 5000000);
      other = (await db.query('category', where: 'name = ?', whereArgs: ['Other'])).first['id'] as int;
    });

    tearDown(() async {
      await AppDatabase.instance.close();
      await dir.delete(recursive: true);
    });

    Future<int> add(String title, int minor, String type, String date) => db.insert('transaction_log', {
          'account_id': bank, 'category_id': other, 'title': title,
          'amount': minor / 100, 'amount_minor': minor, 'type': type, 'date': date,
          'recurrence': 'none', 'is_private': 0, 'created_at': '2026-01-01',
        });

    Future<void> goal(String name, int currentMinor) => db.insert('savings_goal', {
          'name': name, 'target_amount': 100000.0,
          'current_amount': currentMinor / 100, 'current_amount_minor': currentMinor,
          'color': '000000', 'icon': 'x', 'created_at': '2026-01-01',
        });

    /// The same engines the chat screen runs.
    Future<FinancialContext> run(String question, ExecutionPlan p) async {
      final data = await DatabaseRetriever.retrieve(p);
      return AgentOrchestrator(engines: [
        MetricsEngine(), InsightEngine(), ScoreEngine(), InvestigationEngine(),
        PredictionEngine(), DecisionEngine(), ScenarioEngine(), EvaluationEngine(),
        CoachingEngine(),
      ]).orchestrate(FinancialContext.initial(question, p, data));
    }

    Future<FinancialContext> ask(String question) async => run(question, await plan(question));

    List<Object?> titles(FinancialContext c) => [for (final r in c.rawData.transactions) r['title']];

    group('56 merchant matching', () {
      setUp(() async {
        await add('Swiggy order', 25050, 'expense', '2026-11-05');
        await add('Shoes', 100000, 'expense', '2026-11-06');
        await add('Sushi', 30000, 'expense', '2026-11-07');
        await add('Oil change', 80000, 'expense', '2026-11-08');
        await add('Ola ride', 12000, 'expense', '2026-11-09');
        await add('Chocolate', 4525, 'expense', '2026-11-10');
        await add('Tomato', 90000, 'expense', '2026-11-11');
      });

      test('Shoes and Sushi are not Swiggy', () async {
        final c = await ask('How much did I spend at Swiggy in November?');
        expect(titles(c), ['Swiggy order']);
        expect(c.coaching.summary,
            'You spent **₹250.50** at **swiggy** in November 2026, across **1** transaction.');
      });

      test('Oil change and Chocolate are not Ola', () async {
        final c = await ask('How much did I spend on Ola in November?');
        expect(titles(c), ['Ola ride']);
        expect(c.coaching.summary,
            'You spent **₹120.00** at **ola** in November 2026, across **1** transaction.');
      });

      test('a typo must keep the first letter: Tomato is not Zomato', () async {
        await add('Zomato order', 20000, 'expense', '2026-11-12');
        final c = await ask('How much did I spend at Zomato in November?');
        expect(titles(c), ['Zomato order']);
      });

      test('a one letter typo in the stored title still finds the merchant', () async {
        await add('Swiggi order', 10000, 'expense', '2026-11-11');
        final c = await ask('How much did I spend at Swiggy in November?');
        expect(titles(c), unorderedEquals(['Swiggy order', 'Swiggi order']));
      });
    });

    test('57 an archived account is in neither the balance list nor net worth', () async {
      await account('UAT_Cash', 'Cash', 200050);
      await account('UAT_Old', 'Bank', 999900, archived: true);
      final c = await ask('Account balances');

      expect([for (final b in c.rawData.balances) b['name']], ['UAT_Bank', 'UAT_Cash']);
      // 50,000.00 + 2,000.50, with no goals or loans: the list adds up to net worth.
      expect(c.rawData.netWorth, 52000.50);
      expect(c.coaching.summary, contains('**₹52,000.50**'));
      expect(c.coaching.summary, isNot(contains('UAT_Old')));
      final card = UIAdapter.adapt(c).singleWhere((u) => u.type == UiComponentType.accountBalanceCard);
      expect([for (final a in card.data['accounts'] as List) a['name']], ['UAT_Bank', 'UAT_Cash']);
      expect(card.data['totalBalance'], 52000.50);
    });

    test('OFF-08 a loan question lists each open debt first, and a paid-off one is not owed', () async {
      Future<void> debt(String name, int balanceMinor, int paymentMinor) => db.insert('debt_loan', {
            'name': name, 'type': 'loan', 'balance': balanceMinor / 100, 'balance_minor': balanceMinor,
            'original_amount': 300000.0, 'original_amount_minor': 30000000, 'interest_rate': 9.5,
            'monthly_payment': paymentMinor / 100, 'monthly_payment_minor': paymentMinor,
            'start_date': '2026-01-10', 'created_at': '2026-01-10',
          });
      await debt('UAT_Car loan', 24000000, 500000);
      await debt('UAT_Old loan', 0, 300000);

      final c = await ask('How much do I owe on my loans?');
      expect(c.plan.responseType, 'account_balance');
      // 50,000.00 in the bank less the 2,40,000.00 loan, which no account holds.
      expect(c.coaching.summary, startsWith(
          'Your open debts and loans:\n• UAT_Car loan: ₹2,40,000.00 owed, paying ₹5,000.00 a month\n\n'
          'Your net worth is **-₹1,90,000.00**.'));
      expect(c.coaching.summary, isNot(contains('UAT_Old loan')));
      expect((await ask('What is my net worth?')).coaching.summary, startsWith('Your net worth is **-₹1,90,000.00**.'));
      expect((await ask('Account balances')).coaching.summary, isNot(contains('UAT_Car loan')));
    });

    test('OFF-04 a year question adds up the whole year and reads no monthly budgets', () async {
      await add('UAT_Rent', 1800000, 'expense', '2026-11-05');
      await add('UAT_Food', 250050, 'expense', '2026-12-03');
      await add('UAT_Old', 99900, 'expense', '2025-12-20');
      // Overspent in December, so a December budget read would add a warning.
      await db.insert('budget', {'category_id': other, 'month': '2026-12', 'limit_amount': 1000.0, 'limit_amount_minor': 100000});

      final c = await ask('How much did I spend this year?');
      expect((c.plan.targetMonth, c.plan.targetYear), (null, 2026));
      expect(c.rawData.budgets, isEmpty);
      // 18,000.00 + 2,500.50; the 2025 entry belongs to another year.
      expect(c.coaching.summary, 'For 2026, the matching transactions add up to **₹20,500.50** spent.');
      expect(c.coaching.warnings, isEmpty);
      expect((await ask('How much did I spend in 2025?')).coaching.summary,
          'For 2025, the matching transactions add up to **₹999.00** spent.');
      expect((await ask('How much did I spend this month?')).rawData.budgets, hasLength(1));
    });

    test('MISS-01 today, yesterday and this week are answered for those days, not the whole month', () async {
      // The retriever reads the days from the real clock, so the entries are dated back from today.
      final now = DateTime.now();
      DateTime back(int n) => DateTime(now.year, now.month, now.day - n);
      String date(int n) => back(n).toIso8601String().substring(0, 10);
      String name(int n) => '${back(n).day} ${RetrievedData.periodName(back(n).month, back(n).year)}';
      await add('UAT_Tea', 4200, 'expense', date(0));
      await add('UAT_Lunch', 15050, 'expense', date(1));
      await add('UAT_Shoes', 250000, 'expense', date(6));
      await add('UAT_Rent', 1800000, 'expense', date(7));

      final today = await ask('How much did I spend today?');
      expect((today.plan.timeFilter, today.plan.targetMonth, today.plan.targetYear), ('today', null, null));
      expect(today.coaching.summary, 'For today (${name(0)}), the matching transactions add up to **₹42.00** spent.');
      expect((await ask('What did I spend yesterday?')).coaching.summary,
          'For yesterday (${name(1)}), the matching transactions add up to **₹150.50** spent.');
      // 42.00 + 150.50 + 2,500.00; the rent 7 days back is before the week.
      final week = await ask('How much did I spend this week?');
      expect(week.rawData.period, startsWith('the last 7 days ('));
      expect(week.coaching.summary, endsWith('the matching transactions add up to **₹2,692.50** spent.'));
      expect((await ask('biggest expense this week')).coaching.summary,
          'Your largest expense ${week.rawData.inPeriod} was **UAT_Shoes** at **₹2,500.00**.');
      expect((await ask('Recent transactions today')).coaching.summary,
          'Your latest transactions today (${name(0)}):\n\n• ₹42.00 on Other (UAT_Tea) - ${date(0)}');
    });

    test('OFF-14 bills give the monthly total and the next day, and leave out a rule on an archived account', () async {
      final archived = await account('UAT_Old', 'Bank', 0, archived: true);
      Future<void> rule(String title, int minor, String date, String recurrence, {int? on}) => db.insert('transaction_log', {
            'account_id': on ?? bank, 'category_id': other, 'title': title,
            'amount': minor / 100, 'amount_minor': minor, 'type': 'expense', 'date': date,
            'recurrence': recurrence, 'is_private': 0, 'created_at': '2026-06-01',
          });
      await rule('UAT_House rent', 1800000, '2026-06-05', 'monthly');
      await rule('UAT_Insurance', 1200000, '2026-03-10', 'yearly');
      // The app does not record a rule whose account is archived.
      await rule('UAT_Gym', 150000, '2026-06-01', 'monthly', on: archived);

      final summary = (await ask('Show bills due')).coaching.summary;
      // 18,000.00 + 12,000.00 / 12.
      expect(summary, startsWith('These are the recurring payments you have recorded, **₹19,000.00** a month in all. '
          'Each is added to your records automatically on its day.\n\n'));
      expect(summary, contains('• UAT_House rent: ₹18,000.00 (monthly), next on '));
      expect(summary, contains('• UAT_Insurance: ₹12,000.00 (yearly), next on '));
      expect(summary, isNot(contains('UAT_Gym')));
      expect((await ask('Show my subscriptions')).coaching.summary, isNot(contains('UAT_Gym')));
    });

    test('OFF-13 "Recent transactions" with no month lists the latest entries of all dates', () async {
      expect((await ask('Recent transactions')).coaching.summary, 'No transactions are recorded yet.');

      // Nothing recorded yet this month: the latest are November's.
      await add('Swiggy order', 45000, 'expense', '2026-11-02');
      await add('UAT_Rent', 1800000, 'expense', '2026-11-05');
      await add('UAT_Tea', 2000, 'expense', '2026-11-20');
      await add('UAT_Bus', 3000, 'expense', '2026-11-21');
      final shop = await add('UAT_Shop', 90000, 'expense', '2026-11-22');
      await db.insert('transaction_log', {
        'account_id': bank, 'category_id': other, 'title': 'UAT_Shop part', 'parent_id': shop,
        'amount': 900.0, 'amount_minor': 90000, 'type': 'expense', 'date': '2026-11-22',
        'recurrence': 'none', 'is_private': 0, 'created_at': '2026-01-01',
      });
      await add('UAT_Book', 50000, 'expense', '2026-11-23');
      // An entry dated next year, such as a premium logged ahead, has not happened yet.
      await add('UAT_Insurance', 1200000, 'expense', '${DateTime.now().year + 1}-03-10');

      final c = await ask('Recent transactions');
      expect((c.plan.targetMonth, c.plan.targetYear), (null, null));
      // Only the five shown are read, and a split part is not one of them.
      expect(titles(c), ['UAT_Book', 'UAT_Shop', 'UAT_Bus', 'UAT_Tea', 'UAT_Rent']);
      expect(c.coaching.summary,
          'Your latest transactions:\n\n'
          '• ₹500.00 on Other (UAT_Book) - 2026-11-23\n'
          '• ₹900.00 on Other (UAT_Shop) - 2026-11-22\n'
          '• ₹30.00 on Other (UAT_Bus) - 2026-11-21\n'
          '• ₹20.00 on Other (UAT_Tea) - 2026-11-20\n'
          '• ₹18,000.00 on Other (UAT_Rent) - 2026-11-05');
      // A merchant is matched after the read, so it is found beyond the latest five.
      expect((await ask('recent swiggy transactions')).coaching.summary,
          'Your latest transactions:\n\n• ₹450.00 on Other (Swiggy order) - 2026-11-02');
      // A named month is still that month.
      expect((await ask('Recent transactions in December')).coaching.summary,
          'No transactions are recorded for December 2026.');

      // A follow-up of another kind takes its own month; one that filters the list keeps all dates.
      final memory = ConversationMemory();
      Future<ExecutionPlan> say(String q) async =>
          memory.mergeNewPlan(await planner().plan(q, memory), query: q);
      await say('Recent transactions');
      final food = await say('and food?');
      expect((food.responseType, food.targetMonth, food.targetYear), ('category_spending', 12, 2026));
      await say('Recent transactions');
      final above = await say('only above 500');
      expect((above.responseType, above.targetMonth, above.targetYear, above.minAmount),
          ('recent_transactions', null, null, 500.0));
    });

    test('OFF-09 a month still running is compared with the same days of the month before', () async {
      Future<FinancialContext> onDay(DateTime day, String q) async {
        final p = await RulePlanner(now: () => day).plan(q, ConversationMemory());
        return AgentOrchestrator(engines: [MetricsEngine(), InvestigationEngine(now: () => day), CoachingEngine()])
            .orchestrate(FinancialContext.initial(q, p, await DatabaseRetriever.retrieve(p)));
      }
      Map<String, dynamic> card(FinancialContext c) =>
          UIAdapter.adapt(c).singleWhere((u) => u.type == UiComponentType.comparisonTableCard).data;

      await add('UAT_Rent', 1800000, 'expense', '2026-12-05');
      await add('UAT_Rent', 1800000, 'expense', '2026-11-05');
      await add('UAT_Food', 2814900, 'expense', '2026-11-20');
      await add('UAT_Rent', 1800000, 'expense', '2026-10-05');

      // On 6 December: 1-6 November was the same 18,000.00, not the whole 46,149.00.
      final c = await onDay(DateTime(2026, 12, 6), 'Why did expenses increase?');
      expect(c.coaching.summary,
          'You spent **₹18,000.00** in 1–6 December 2026 and **₹18,000.00** in 1–6 November 2026. Spending was the same in both.');
      expect((card(c)['absoluteIncrease'], card(c)['period'], card(c)['comparisonPeriod']),
          (0.0, '1–6 December 2026', '1–6 November 2026'));

      // A finished month is still compared with the whole month before.
      final whole = await onDay(DateTime(2026, 12, 6), 'compare November vs October');
      expect(whole.coaching.summary,
          'You spent **₹46,149.00** in November 2026 and **₹18,000.00** in October 2026. Spending was up by **₹28,149.00**.');
      expect(card(whole)['comparisonPeriod'], 'October 2026');

      // An entry dated after today has not happened yet and a card bill is an internal move, so
      // neither the 3,000.00 on the 22nd nor the 4,000.00 bill on the 28th moves the days compared.
      final cardAccount = await account('UAT_Card', 'Credit Card', 0);
      await add('UAT_Food', 300000, 'expense', '2026-12-22');
      await db.insert('transaction_log', {
        'account_id': bank, 'category_id': other, 'title': 'UAT_Card bill', 'transfer_to_account_id': cardAccount,
        'amount': 4000.0, 'amount_minor': 400000, 'type': 'expense', 'date': '2026-12-28',
        'recurrence': 'none', 'is_private': 0, 'created_at': '2026-01-01',
      });
      final later = await onDay(DateTime(2026, 12, 6), 'Why did expenses increase?');
      expect(later.coaching.summary,
          'You spent **₹18,000.00** in 1–6 December 2026 and **₹18,000.00** in 1–6 November 2026. Spending was the same in both.');
      // The chart saved with the answer is drawn from the same totals.
      expect(later.metrics['totalExpense'], 18000.0);

      // With the running month second, the month before it is cut to the same days.
      final reverse = await onDay(DateTime(2026, 12, 6), 'compare November vs December');
      expect(reverse.coaching.summary,
          'You spent **₹18,000.00** in 1–6 November 2026 and **₹18,000.00** in 1–6 December 2026. Spending was the same in both.');
      expect((card(reverse)['absoluteIncrease'], card(reverse)['period'], card(reverse)['comparisonPeriod']),
          (0.0, '1–6 November 2026', '1–6 December 2026'));
      expect(reverse.metrics['totalExpense'], 18000.0);
    });

    test('C2 C4 a split counts once, through its parts, at a merchant, on a category and within an amount bound', () async {
      Future<int> category(String name) async {
        final found = await db.query('category', where: 'name = ?', whereArgs: [name]);
        return found.isEmpty
            ? db.insert('category', {'name': name, 'icon': 'x', 'color': '000000', 'type': 'expense'})
            : found.first['id'] as int;
      }

      final shopping = await category('Shopping'), food = await category('Food'), utilities = await category('Utilities');
      Future<int> row(String title, int minor, int cat, String date, {int? parent, String? note}) =>
          db.insert('transaction_log', {
            'account_id': bank, 'category_id': cat, 'title': title, 'amount': minor / 100, 'amount_minor': minor,
            'type': 'expense', 'date': date, 'note': note, 'parent_id': parent,
            'recurrence': 'none', 'is_private': 0, 'created_at': '2026-01-01',
          });
      // 7,000.00 filed under Shopping, split into Food 4,000.00 (its own note) and Utilities 3,000.00.
      final bazaar = await row('UAT_Big Bazaar', 700000, shopping, '2026-11-12');
      await row('UAT_Big Bazaar (Split)', 400000, food, '2026-11-12', parent: bazaar, note: 'Zomato party order');
      await row('UAT_Big Bazaar (Split)', 300000, utilities, '2026-11-12', parent: bazaar);
      await row('UAT_Amazon', 349900, shopping, '2026-11-14');
      // 6,000.00 found only by its own note, split into parts with the empty note the form saves.
      final weekly = await row('UAT_Weekly groceries', 600000, shopping, '2026-11-16', note: 'DMart Andheri');
      await row('UAT_Weekly groceries (Split)', 450000, food, '2026-11-16', parent: weekly, note: '');
      await row('UAT_Weekly groceries (Split)', 150000, other, '2026-11-16', parent: weekly, note: '');
      await add('UAT_Rent', 2200000, 'expense', '2026-11-03');

      // Shopping kept only the 3,499.00; the splits' money went to their parts' categories.
      expect((await ask('How much did I spend on shopping in November?')).coaching.summary,
          'You spent **₹3,499.00** at **shopping** in November 2026, across **1** transaction.');
      expect((await ask('How much did I spend at zomato in November?')).coaching.summary,
          'You spent **₹4,000.00** at **zomato** in November 2026, across **1** transaction.');
      expect((await ask('How much did I spend at bazaar in November?')).coaching.summary,
          'You spent **₹7,000.00** at **bazaar** in November 2026, across **1** transaction.');
      expect((await ask('How much did I spend at dmart in November?')).coaching.summary,
          'You spent **₹6,000.00** at **dmart** in November 2026, across **1** transaction.');

      // 22,000.00 + 7,000.00 + 6,000.00 above 5,000.00, with the pie made of the same money.
      final above = await ask('Show my expenses above 5000 in November with category breakdown');
      expect(above.coaching.summary, 'For November 2026, the matching transactions add up to **₹35,000.00** spent.');
      expect(above.metrics['categoryShares'], {'Other': 23500.0, 'Food': 8500.0, 'Utilities': 3000.0});
      final below = await ask('Show my expenses below 5000 in November with category breakdown');
      expect(below.coaching.summary, 'For November 2026, the matching transactions add up to **₹3,499.00** spent.');
      expect(below.metrics['categoryShares'], {'Shopping': 3499.0});
    });

    test('C7 the parts of an older split card bill are a card bill too, in the pie and the comparison', () async {
      final card = await account('UAT_Regalia', 'Credit Card', -500000);
      final food = (await db.query('category', where: 'name = ?', whereArgs: ['Food'])).first['id'] as int;
      Future<int> row(String title, int minor, int cat, String date, {int? parent, int? to}) =>
          db.insert('transaction_log', {
            'account_id': bank, 'category_id': cat, 'title': title, 'amount': minor / 100, 'amount_minor': minor,
            'type': 'expense', 'date': date, 'parent_id': parent, 'transfer_to_account_id': to,
            'recurrence': 'none', 'is_private': 0, 'created_at': '2026-01-01',
          });
      // Saved before the form refused to split a card payment: 6,000.00 to the card, in two parts.
      final bill = await row('UAT_Card bill', 600000, other, '2026-10-10', to: card);
      await row('UAT_Card bill (Split)', 200000, food, '2026-10-10', parent: bill);
      await row('UAT_Card bill (Split)', 400000, other, '2026-10-10', parent: bill);
      await row('UAT_Lunch', 100000, food, '2026-10-12');
      await row('UAT_Lunch', 300000, food, '2026-11-12');

      final october = await ask('How much did I spend in October with category breakdown?');
      expect(october.metrics['totalExpense'], 1000.0);
      expect(october.metrics['categoryShares'], {'Food': 1000.0});
      // 3,000.00 against 1,000.00 of Food.
      expect((await ask('Compare November vs October')).investigation.spendingCauses,
          ['Food spending increased by +₹2,000.00']);
    });

    test('M2 "by card" and "in cash" go by the account type, and "cashback" is not cash', () async {
      // Neither name says card or cash.
      final regalia = await account('UAT_Regalia', 'Credit Card', -770000);
      final wallet = await account('UAT_Wallet', 'Cash', 100000);
      Future<int> row(String title, int minor, String date, {int? from, int? to, String? note}) =>
          db.insert('transaction_log', {
            'account_id': from ?? bank, 'category_id': other, 'title': title, 'amount': minor / 100,
            'amount_minor': minor, 'type': 'expense', 'date': date, 'note': note, 'transfer_to_account_id': to,
            'recurrence': 'none', 'is_private': 0, 'created_at': '2026-01-01',
          });
      await row('UAT_Myntra', 320000, '2026-11-05', from: regalia);
      await row('UAT_Croma', 450000, '2026-11-06', from: regalia);
      await row('UAT_Chai', 5000, '2026-11-07', from: wallet);
      await row('UAT_Vegetables', 40000, '2026-11-08', from: wallet);
      await row('UAT_Groceries', 500000, '2026-11-09', note: 'cashback offer');
      // Paying the card is a move between the user's own accounts, never card spending.
      await row('UAT_Card bill', 900000, '2026-11-20', to: regalia);
      await row('UAT_Petrol', 250000, '2026-11-21', note: 'paid by card');

      // 3,200.00 + 4,500.00 on the card, and 2,500.00 noted as paid by card.
      expect((await ask('How much did I spend by card in November?')).coaching.summary,
          'For November 2026, the matching transactions add up to **₹10,200.00** spent.');
      // 50.00 + 400.00 from the wallet.
      expect((await ask('How much did I pay in cash in November?')).coaching.summary,
          'For November 2026, the matching transactions add up to **₹450.00** spent.');
    });

    group('59 can I afford it', () {
      test('goal money, card debt and investments are not spendable', () async {
        await goal('UAT_Trip', 3000000);
        await account('UAT_Card', 'Credit Card', -300000);
        await account('UAT_Fund', 'Investment', 4000000);
        // Only the bank counts: 60,000.00.
        await db.update('account', {'balance': 60000.0, 'balance_minor': 6000000},
            where: 'id = ?', whereArgs: [bank]);
        final c = await ask('Can I buy a ₹80,000 laptop?');

        expect(c.rawData.netWorth, greaterThan(80000), reason: 'net worth alone would have said yes');
        expect(c.decision.isComfortable, isFalse);
        expect(c.decision.decisionText,
            'No. A purchase of ₹80,000.00 is more than your spendable balance of ₹60,000.00.');
        expect(c.decision.recommendationText, 'You would need ₹20,000.00 more.');
      });

      Future<void> threeFullMonths() async {
        await add('UAT_Sep', 300000, 'expense', '2026-09-01');
        await add('UAT_Oct', 600000, 'expense', '2026-10-05');
        await add('UAT_Nov', 900000, 'expense', '2026-11-03');
        // The month in progress has hardly started and must not set the reserve.
        await add('UAT_Dec', 10000, 'expense', '2026-12-02');
      }

      test('the reserve is three times the average of the full months', () async {
        await threeFullMonths();
        await db.update('account', {'balance': 60000.0, 'balance_minor': 6000000},
            where: 'id = ?', whereArgs: [bank]);
        final c = await ask('Can I buy a ₹50,000 laptop?');

        expect(c.rawData.fullMonthSpendMinor, [300000, 600000, 900000]);
        // (3,000 + 6,000 + 9,000) / 3 = 6,000 a month; 18,000 reserve; 50,000 + 18,000 > 60,000.
        expect(c.decision.isComfortable, isFalse);
        expect(c.decision.decisionText,
            'You have enough for ₹50,000.00, but less than three times your average monthly spending (₹18,000.00) would be left.');
        expect(c.decision.recommendationText,
            'You would have ₹10,000.00 left. Saving another ₹8,000.00 first would keep that reserve.');
      });

      test('enough spendable money for the price and the reserve is comfortable', () async {
        await threeFullMonths();
        await db.update('account', {'balance': 100000.0, 'balance_minor': 10000000},
            where: 'id = ?', whereArgs: [bank]);
        final c = await ask('Can I buy a ₹50,000 laptop?');

        expect(c.decision.isComfortable, isTrue);
        expect(c.decision.decisionText,
            'Yes, you can comfortably afford this purchase of ₹50,000.00 from your spendable balance of ₹1,00,000.00.');
        expect(c.decision.recommendationText,
            'A reserve of three times your average monthly spending (₹6,000.00 over 3 full months, so ₹18,000.00) would remain, with ₹32,000.00 on top.');
      });

      test('months before the first full month of records do not lower the average', () async {
        await add('UAT_Nov', 900000, 'expense', '2026-11-01');
        await db.update('account', {'balance': 100000.0, 'balance_minor': 10000000},
            where: 'id = ?', whereArgs: [bank]);
        final c = await ask('Can I buy a ₹50,000 laptop?');

        expect(c.rawData.fullMonthSpendMinor, [900000]);
        expect(c.decision.recommendationText, contains('₹9,000.00 over 1 full month, so ₹27,000.00'));
      });

      test('a first month that is only partly recorded is not counted as a full month', () async {
        await add('UAT_Nov', 900000, 'expense', '2026-11-02');
        final c = await ask('Can I buy a ₹50,000 laptop?');

        expect(c.rawData.fullMonthSpendMinor, isEmpty);
        expect(c.decision.decisionText,
            'A purchase of ₹50,000.00 is within your spendable balance of ₹50,000.00.');
        expect(c.decision.recommendationText, contains('cannot tell whether an emergency reserve would remain'));
      });
    });

    group('61 intent rules', () {
      test('NEW-017 a savings rate question is answered with the rate, not the goals', () async {
        await add('UAT_Salary', 1000000, 'income', '2026-11-02');
        await add('UAT_Shop', 250000, 'expense', '2026-11-05');
        await goal('UAT_Trip', 800025);
        final c = await ask('What is my savings rate in November?');

        expect(c.plan.responseType, 'savings_rate');
        expect(c.coaching.summary,
            'You saved **75.0%** of your income in November 2026: **₹10,000.00** came in, **₹2,500.00** was spent, and **₹7,500.00** was left.');
        expect(UIAdapter.adapt(c).map((u) => u.type), isNot(contains(UiComponentType.goalProgressCard)));
        expect(c.coaching.summary, isNot(contains('UAT_Trip')));

        // A question about the goals is still answered with the goals.
        final goals = await ask('How are my savings goals in November?');
        expect(goals.plan.responseType, 'goal_progress');
        expect(goals.coaching.summary, contains('UAT_Trip'));
      });

      test('NEW-017 spending above income and no income are said plainly', () async {
        await add('UAT_Shop', 200000, 'expense', '2026-11-05');
        expect((await ask('What is my savings rate in November?')).coaching.summary,
            'No income is recorded for November 2026, so there is no savings rate to work out.');
        await add('UAT_Salary', 100000, 'income', '2026-11-02');
        expect((await ask('What is my savings rate in November?')).coaching.summary,
            'You spent more than you earned in November 2026, so nothing was saved: **₹1,000.00** came in and **₹2,000.00** went out.');
      });

      test('OFF-01 "How to save more?" shows where the money went and "how much did I save" the amount kept', () async {
        await add('UAT_Salary', 6500000, 'income', '2026-12-01');
        await add('UAT_Rent', 1800000, 'expense', '2026-12-05');
        await goal('UAT_Emergency', 6000000);

        final c = await ask('How to save more?');
        expect(c.coaching.summary,
            'Here is December 2026: **₹65,000.00** income and **₹18,000.00** spending. The health score is unavailable right now.');
        expect(c.coaching.chartType, 'PIE');
        expect(c.coaching.insights, contains('You saved 72.3% of your income.'));
        expect(UIAdapter.adapt(c).map((u) => u.type), isNot(contains(UiComponentType.goalProgressCard)));
        expect(c.coaching.summary, isNot(contains('UAT_Emergency')));

        expect((await ask('How much did I save this month?')).coaching.summary,
            'You saved **72.3%** of your income in December 2026: **₹65,000.00** came in, **₹18,000.00** was spent, and **₹47,000.00** was left.');
      });

      test('NEW-018 "compare with last month" keeps the merchant and the month just answered', () async {
        await add('Swiggy order', 60000, 'expense', '2026-11-05');
        await add('UAT_Rent', 500000, 'expense', '2026-11-03');
        await add('Swiggy dinner', 40000, 'expense', '2026-10-08');
        await add('UAT_Rent', 500000, 'expense', '2026-10-03');

        final memory = ConversationMemory();
        Future<ExecutionPlan> say(String q) async =>
            memory.mergeNewPlan(await planner().plan(q, memory), query: q);
        await say('Swiggy in November');
        final p = await say('Compare with last month');

        expect((p.merchant, p.intent, p.responseType), ('swiggy', 'compare', 'comparison'));
        expect((p.targetMonth, p.targetYear, p.comparisonMonth, p.comparisonYear), (11, 2026, 10, 2026));
        final c = await run('Compare with last month', p);
        expect(c.coaching.summary,
            'You spent **₹600.00** in November 2026 and **₹400.00** in October 2026. Spending was up by **₹200.00**.');
      });

      test('NEW-018 a first "compare with last month" still compares this month with the one before', () async {
        final p = await plan('Compare with last month');
        expect((p.targetMonth, p.targetYear, p.comparisonMonth, p.comparisonYear), (12, 2026, 11, 2026));
      });

      test('NEW-018 a comparison that names its months does not inherit the earlier merchant', () async {
        final memory = ConversationMemory();
        Future<ExecutionPlan> say(String q) async =>
            memory.mergeNewPlan(await planner().plan(q, memory), query: q);
        await say('Swiggy in November');
        final p = await say('Compare November vs October');
        expect(p.merchant, isNull);
        expect((p.targetMonth, p.comparisonMonth), (11, 10));
      });

      test('M1 a follow-up about income or the savings rate takes none of the earlier filters', () async {
        await add('UAT_Salary', 9000000, 'income', '2026-11-01');
        await add('Swiggy order', 80000, 'expense', '2026-11-05');
        await add('UAT_Rent', 4680000, 'expense', '2026-11-03');
        Future<FinancialContext> follow(String first, String q) async {
          final memory = ConversationMemory();
          memory.mergeNewPlan(await planner().plan(first, memory), query: first);
          return run(q, memory.mergeNewPlan(await planner().plan(q, memory), query: q));
        }

        // 90,000.00 in; 800.00 + 46,800.00 spent; 42,400.00 left, 47.1% of income.
        const income = 'You recorded **₹90,000.00** of income in November 2026. Spending in November 2026 was '
            '**₹47,600.00**, so income minus spending is **₹42,400.00**.';
        const rate = 'You saved **47.1%** of your income in November 2026: **₹90,000.00** came in, '
            '**₹47,600.00** was spent, and **₹42,400.00** was left.';
        final swiggy = await follow('How much did I spend at Swiggy in November?', 'what about my income?');
        expect((swiggy.plan.responseType, swiggy.plan.merchant, swiggy.plan.targetType, swiggy.plan.targetMonth),
            ('income_summary', null, null, 11));
        expect(swiggy.coaching.summary, income);
        expect((await follow('How much did I spend in November?', 'What about my income?')).coaching.summary, income);
        expect((await follow('expenses below 5000 in november', 'what about my income?')).coaching.summary, income);
        expect((await follow('How much did I spend by card in November?', 'And my savings rate?')).coaching.summary, rate);
        // Another follow-up still keeps the merchant.
        final october = await follow('How much did I spend at Swiggy in November?', 'what about October?');
        expect((october.plan.merchant, october.plan.targetType, october.plan.targetMonth), ('swiggy', 'expense', 10));
      });

      test('C1 a savings rate, raise or budget question that names spending still reads the income', () async {
        await add('UAT_Salary', 1000000, 'income', '2026-11-02');
        await add('UAT_Shop', 250000, 'expense', '2026-11-05');
        const rate = 'You saved **75.0%** of your income in November 2026: **₹10,000.00** came in, '
            '**₹2,500.00** was spent, and **₹7,500.00** was left.';

        final after = await ask('What is my savings rate after expenses in November?');
        expect(after.plan.targetType, 'expense', reason: 'the planner still reads the spending word');
        expect(after.coaching.summary, rate);
        expect((await ask('What if my salary goes up by 10% and my expenses stay the same in November?')).scenario.scenarioSummary,
            contains('+₹1,000.00 on the income recorded for November 2026'));
        expect((await ask('How is my budget after what I spent in November?')).metrics['totalIncome'], 10000.0);
        final memory = ConversationMemory();
        for (final q in ['How much did I spend in November?', 'And my savings rate after expenses?']) {
          final p = memory.mergeNewPlan(await planner().plan(q, memory), query: q);
          if (q.startsWith('And')) expect((await run(q, p)).coaching.summary, rate);
        }
        // A spending question still reads the spending only.
        expect((await ask('How much did I spend in November?')).coaching.summary,
            'For November 2026, the matching transactions add up to **₹2,500.00** spent.');
      });

      test('M1 a follow-up about income keeps a day as its period, but not a weekend filter', () async {
        Future<ExecutionPlan> follow(String first, String q) async {
          final memory = ConversationMemory();
          memory.mergeNewPlan(await planner().plan(first, memory), query: first);
          return memory.mergeNewPlan(await planner().plan(q, memory), query: q);
        }

        final today = await follow('How much did I spend today?', 'what about my income?');
        expect((today.responseType, today.timeFilter, today.targetMonth, today.targetYear, today.targetType),
            ('income_summary', 'today', null, null, null));
        final weekend = await follow('spending on weekends in November', 'and my income?');
        expect((weekend.responseType, weekend.timeFilter, weekend.targetMonth), ('income_summary', null, 11));
      });
    });

    group('OFF-02 the income that covers the spending', () {
      // FinanceFactsLoader reads the real clock, so the full months are counted back from today.
      final now = DateTime.now();
      String day(int monthsBack, int d) {
        final at = DateTime(now.year, now.month - monthsBack, d);
        return '${at.year}-${at.month.toString().padLeft(2, '0')}-${at.day.toString().padLeft(2, '0')}';
      }

      Future<void> twoFullMonths() async {
        await add('UAT_Salary', 6500000, 'income', day(2, 1));
        await add('UAT_Rent', 3000000, 'expense', day(2, 5));
        await add('UAT_Salary', 6500000, 'income', day(1, 1));
        await add('UAT_Rent', 4000050, 'expense', day(1, 5));
      }

      test('average spending, plus payments to a linked loan account, plus goal saving when goals are asked', () async {
        await twoFullMonths();
        // Paid by transfer to its loan account, so the 5,000.00 a month is not in spending.
        final loan = await account('UAT_Car loan', 'Loan', -24000000);
        await db.insert('debt_loan', {
          'name': 'UAT_Car loan', 'type': 'loan', 'balance': 240000.0, 'balance_minor': 24000000,
          'original_amount': 300000.0, 'original_amount_minor': 30000000, 'interest_rate': 9.5,
          'monthly_payment': 5000.0, 'monthly_payment_minor': 500000, 'start_date': '2026-01-10',
          'created_at': '2026-01-10', 'linked_account_id': loan,
        });
        // 1,20,000.00 to save over 12 months: 10,000.00 a month.
        await db.insert('savings_goal', {
          'name': 'UAT_Emergency', 'target_amount': 120000.0, 'target_amount_minor': 12000000,
          'current_amount': 0.0, 'current_amount_minor': 0, 'color': '000000', 'icon': 'x',
          'created_at': '2026-01-01', 'target_date': DateTime(now.year, now.month + 12, 1).toIso8601String(),
        });

        final c = await ask('How much should I earn to meet my expenses and goals?');
        expect(c.plan.responseType, 'income_needed');
        // (30,000.00 + 40,000.50) / 2 = 35,000.25 a month.
        expect(c.coaching.summary,
            'Your average spending over 2 full months is **₹35,000.25** a month.\n\n'
            'To meet your expenses you need about **₹40,000.25** a month: '
            '₹35,000.25 spending + ₹5,000.00 loan payments to linked loan accounts = ₹40,000.25.\n\n'
            'To also save what your goals need by their dates: ₹40,000.25 + ₹10,000.00 for goals = **₹50,000.25** a month.\n\n'
            'Your average income is ₹65,000.00 a month, so ₹14,999.75 is left after that.');
        expect(UIAdapter.adapt(c).map((u) => u.type), isNot(contains(UiComponentType.healthScore)));
      });

      test('an average spending question leads with the average', () async {
        await twoFullMonths();
        expect((await ask('What is my average monthly spending?')).coaching.summary,
            'Your average spending over 2 full months is **₹35,000.25** a month.\n\n'
            'So to meet your expenses you need about **₹35,000.25** a month.\n\n'
            'Your average income is ₹65,000.00 a month, so ₹29,999.75 is left after that.');
      });

      test('with no full month yet the figure is this month so far, and with no records it says so', () async {
        expect((await ask('how much income do i need to cover my expenses')).coaching.summary,
            'No spending is recorded yet, so I cannot work out the income you need.');

        // Today is read here, not when the file loads, so a run that passes midnight still agrees with the app.
        final now = DateTime.now();
        final today = '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
        await add('UAT_Shop', 1200000, 'expense', today);
        final days = DateTime(now.year, now.month + 1, 0).day;
        final pace = CoachingEngine.money((1200000 * days ~/ now.day) / 100);
        // Before the 15th a pace from so few days is not an estimate (the facts send no figure).
        expect((await ask('how much income do i need to cover my expenses')).coaching.summary,
            now.day < 15
                ? 'It is too early in the month to estimate the income you need: '
                    '₹12,000.00 spent in ${now.day} of $days days so far.'
                : 'There is no full month of records to average yet, so this is based on this month so far: '
                    '₹12,000.00 spent in ${now.day} of $days days, on pace for **$pace**.\n\n'
                    'So to meet your expenses you need about **$pace** a month.');
      });
    });

    test('OFF-11 in the month still running a goal timeline uses the full-month average, and its date', () async {
      // The engines and FinanceFactsLoader read the real clock, so the months are counted back from today.
      final now = DateTime.now();
      String day(int monthsBack, int d) {
        final at = DateTime(now.year, now.month - monthsBack, d);
        return '${at.year}-${at.month.toString().padLeft(2, '0')}-${at.day.toString().padLeft(2, '0')}';
      }

      await add('UAT_Salary', 6500000, 'income', day(2, 1));
      await add('UAT_Rent', 3000000, 'expense', day(2, 5));
      await add('UAT_Salary', 6500000, 'income', day(1, 1));
      await add('UAT_Rent', 4000000, 'expense', day(1, 5));
      // Just after payday this month so far keeps all 65,000.00, which would say 2 months.
      await add('UAT_Salary', 6500000, 'income', day(0, 1));
      final due = DateTime(now.year, now.month + 12, 1);
      await db.insert('savings_goal', {
        'name': 'UAT_Emergency', 'target_amount': 120000.0, 'target_amount_minor': 12000000,
        'current_amount': 0.0, 'current_amount_minor': 0, 'color': '000000', 'icon': 'x',
        'created_at': '2026-01-01', 'target_date': due.toIso8601String(),
      });

      const q = 'How are my savings goals?';
      final c = await run(q, await RulePlanner().plan(q, ConversationMemory()));
      // 65,000.00 - (30,000.00 + 40,000.00) / 2 = 30,000.00 a month; 1,20,000.00 over 12 months is 10,000.00.
      expect(c.forecast.goalAccelerationTips, [
        "🎯 At the ₹30,000.00 you kept a month on average over the last 2 full months of records, "
            "your **'UAT_Emergency'** goal needs about **4 months** more.",
        "🎯 To reach **'UAT_Emergency'** by ${RetrievedData.periodName(due.month, due.year)}, save **₹10,000.00** a month.",
      ]);
      expect(c.coaching.summary, contains('needs about **4 months** more'));
    });

    test('FR-3 two open goals share the monthly savings, as the goal cards do', () async {
      final now = DateTime.now();
      String day(int monthsBack, int d) {
        final at = DateTime(now.year, now.month - monthsBack, d);
        return '${at.year}-${at.month.toString().padLeft(2, '0')}-${at.day.toString().padLeft(2, '0')}';
      }

      await add('UAT_Salary', 6500000, 'income', day(2, 1));
      await add('UAT_Rent', 3000000, 'expense', day(2, 5));
      await add('UAT_Salary', 6500000, 'income', day(1, 1));
      await add('UAT_Rent', 4000000, 'expense', day(1, 5));
      await add('UAT_Salary', 6500000, 'income', day(0, 1));
      for (final name in ['UAT_Emergency', 'UAT_Bike']) {
        await db.insert('savings_goal', {
          'name': name, 'target_amount': 120000.0, 'target_amount_minor': 12000000,
          'current_amount': 0.0, 'current_amount_minor': 0, 'color': '000000', 'icon': 'x',
          'created_at': '2026-01-01',
        });
      }

      const q = 'How are my savings goals?';
      final c = await run(q, await RulePlanner().plan(q, ConversationMemory()));
      // 30,000.00 a month shared by two goals is 15,000.00 each: 1,20,000.00 takes 8 months.
      expect(c.forecast.goalAccelerationTips, [
        for (final name in ['UAT_Emergency', 'UAT_Bike'])
          "🎯 At the ₹30,000.00 you kept a month on average over the last 2 full months of records "
              "shared between your 2 open goals, your **'$name'** goal needs about **8 months** more.",
      ]);
    });

    group('105 small inaccuracies', () {
      test('the merchant answer counts spending entries, not a refund', () async {
        await add('Swiggy order', 60000, 'expense', '2026-11-05');
        await add('Swiggy order', 15050, 'expense', '2026-11-09');
        await add('Swiggy refund', 5000, 'income', '2026-11-12');
        final c = await ask('Swiggy in November');

        expect(c.coaching.summary,
            'You spent **₹750.50** at **swiggy** in November 2026, across **2** transactions.');
      });

      test('OFF-12 money received from a name is said as received, not "You spent ₹0.00"', () async {
        await add('From Rahul', 500000, 'income', '2026-12-12');
        await add('UAT_Freelancing client', 1250050, 'income', '2026-11-20');
        expect((await ask('How much did I receive from Rahul?')).coaching.summary,
            'You received **₹5,000.00** from **rahul** in December 2026, across **1** transaction.');
        // "got" no longer gives the whole month's income.
        final got = await ask('How much have I got from freelancing in November?');
        expect(got.plan.responseType, 'merchant_search');
        expect(got.coaching.summary,
            'You received **₹12,500.50** from **freelancing** in November 2026, across **1** transaction.');
        expect((await plan('income from salary')).responseType, 'income_summary');
        expect((await plan('salary received from UAT_Employer')).responseType, 'income_summary');
      });

      test('MISS-02 MISS-04 MISS-05 spending on a bill, on Netflix and "what did I buy" is that spending', () async {
        final utilities = (await db.query('category', where: 'name = ?', whereArgs: ['Utilities'])).first['id'] as int;
        await db.insert('transaction_log', {
          'account_id': bank, 'category_id': utilities, 'title': 'UAT_Electricity', 'amount': 1850.0, 'amount_minor': 185000,
          'type': 'expense', 'date': '2026-11-08', 'recurrence': 'none', 'is_private': 0, 'created_at': '2026-01-01',
        });
        await add('UAT_Netflix', 64900, 'expense', '2026-11-15');
        await add('UAT_Amazon order', 129950, 'expense', '2026-11-20');
        expect((await ask('How much did I spend on electricity bill last month?')).coaching.summary,
            'You spent **₹1,850.00** on **Utilities** in November 2026.');
        expect((await ask('How much did I pay for the internet bill in November?')).coaching.summary,
            'You spent **₹1,850.00** on **Utilities** in November 2026.');
        expect((await ask('How much did I spend on Netflix in November?')).coaching.summary,
            'You spent **₹649.00** at **netflix** in November 2026, across **1** transaction.');
        final bought = await ask('What did I buy at Amazon in November?');
        expect(bought.plan.responseType, 'recent_transactions');
        expect(bought.coaching.summary, startsWith('Your latest transactions in November 2026:'));
        expect(titles(bought), ['UAT_Amazon order']);
        // A card bill is a move to the card, not something bought.
        final card = await account('UAT_Card', 'Credit Card', 0);
        await db.insert('transaction_log', {
          'account_id': bank, 'category_id': other, 'title': 'UAT_Card bill', 'transfer_to_account_id': card,
          'amount': 12000.0, 'amount_minor': 1200000, 'type': 'expense', 'date': '2026-11-25',
          'recurrence': 'none', 'is_private': 0, 'created_at': '2026-01-01',
        });
        expect(titles(await ask('What did I buy last month?')), ['UAT_Amazon order', 'UAT_Netflix', 'UAT_Electricity']);
      });

      test('a raise is labelled with the period it was worked out from, not "/month"', () async {
        await add('UAT_Salary', 1000000, 'income', '2026-11-02');
        final c = await ask('What if my income increases by 10% in November?');

        expect(c.scenario.scenarioSummary, contains('+₹1,000.00 on the income recorded for November 2026'));
        expect(c.scenario.projections.first,
            '📈 Cumulative Savings in **3 months** if every month matched November 2026: +₹3,000.00');
        expect(c.scenario.scenarioSummary, isNot(contains('/month')));
      });

      test('an amount the user typed as monthly is still a monthly amount', () async {
        final c = await ask('What if I save 5000 each month?');
        expect(c.scenario.scenarioSummary, contains('**₹5,000.00/month**'));
        expect(c.scenario.projections.first, '📈 Cumulative Savings in **3 months**: +₹15,000.00');
      });
    });
  });

  group('59 and 61 on the planner alone', () {
    Future<DecisionResult> decide(String question) async {
      final p = await plan(question);
      final data = RetrievedData(
        transactions: [],
        budgets: [],
        goals: [],
        balances: [
          {'name': 'UAT_Bank', 'type': 'Bank', 'balance': 100000.0},
        ],
        netWorth: 100000.0,
      );
      return (await DecisionEngine().execute(FinancialContext.initial(question, p, data))).decision;
    }

    test('NEW-019 a year is not read as the price', () async {
      expect((await decide('Can I afford a 1500 phone in 2026?')).purchaseAmount, 1500.0);
      expect((await decide('Can I afford a 900 case in December 2026?')).purchaseAmount, 900.0);
      expect((await decide('Can I buy a 1,200 bag by 2027?')).purchaseAmount, 1200.0);
    });

    test('NEW-019 a year alone gives no price and the Assistant asks for one', () async {
      final d = await decide('Can I afford a phone in 2026?');
      expect(d.purchaseAmount, 0.0);
      expect(d.decisionText, contains("couldn't identify the price"));
    });

    test('NEW-019 a four digit price that is not after a year word is still a price', () async {
      expect((await decide('Can I buy a 2000 watch?')).purchaseAmount, 2000.0);
      expect((await decide('Can I buy a ₹2,026 watch in 2026?')).purchaseAmount, 2026.0);
    });

    test('NEW-017 "savings rate" is its own question and goal questions are answered with the goals', () async {
      for (final q in [
        'What is my savings rate', 'my saving rate this month', 'what is the rate of saving',
        'How much did I save?', 'how much have I saved this month', 'how much did i save last month',
      ]) {
        expect((await plan(q)).responseType, 'savings_rate', reason: q);
      }
      for (final q in ['How are my savings goals', 'show my goals', 'how much did I save for my goal']) {
        expect((await plan(q)).responseType, 'goal_progress', reason: q);
      }
      expect((await plan('Account balances in my savings account')).responseType, 'account_balance');
    });

    test('OFF-01 how to save is answered with where the money goes, not the goal list', () async {
      for (final q in ['How to save more?', 'how can i save money', 'how can I spend less', 'help me cut back']) {
        final p = await plan(q);
        expect((p.responseType, p.targetType), ('financial_review', null), reason: q);
      }
      expect((await plan('how to save more for my goals')).responseType, 'goal_progress');
      // With a category or merchant named, its spending is the answer.
      for (final (q, type) in [
        ('How can I spend less on food?', 'category_spending'),
        ('How can I save more on food?', 'category_spending'),
        ('how to cut down on swiggy', 'merchant_search'),
        ('save money on netflix', 'merchant_search'),
      ]) {
        expect((await plan(q)).responseType, type, reason: q);
      }
    });

    test('OFF-02 what income covers the spending, and average spending, have their own answer', () async {
      for (final q in [
        'how much should I earn to meet my expenses', 'how much income do i need to cover my expenses',
        'how much money do I need to earn', 'is my salary enough for my goals', 'What is my average monthly spending?',
      ]) {
        final p = await plan(q);
        expect((p.responseType, p.targetType, p.category, p.merchant), ('income_needed', null, null, null), reason: q);
      }
      expect((await plan('what is my average monthly income')).responseType, 'income_summary');
      expect((await plan('average food spending')).responseType, 'category_spending');
      // An average of some payments, or of other days or another period, is not the full-month average.
      for (final q in [
        'average spending on upi', 'What is my average weekend spending?', 'average cash spending',
        'average spending above 500', 'What was my average monthly spending in 2025?', 'average spending last year',
        'average spending last month', 'What is my average daily spending?', 'average spending per day',
        'What is my average weekly spending?',
      ]) {
        expect((await plan(q)).responseType, isNot('income_needed'), reason: q);
      }
      expect((await plan('average spending on upi')).paymentMethod, 'upi');
      expect((await plan('What is my average weekend spending?')).timeFilter, 'weekend');
    });

    test('OFF-08 net worth, loan and "earn" wording reach their answers', () async {
      for (final q in [
        'What is my net worth?', 'How much do I owe on my loans?', 'my emi', 'how much is my home loan emi',
        'how much do i owe on my credit card',
      ]) {
        expect((await plan(q)).responseType, 'account_balance', reason: q);
      }
      // Spending on a loan, its due day and the latest loan payments keep their own answers.
      for (final (q, type) in [
        ('How much did I spend on EMI last month?', 'merchant_search'),
        ('How much did I spend on EMI in November?', 'merchant_search'),
        ('How much did I spend on loan repayments last month?', 'merchant_search'),
        ('What did I spend on loans in 2025?', 'merchant_search'),
        ('When is my next EMI due?', 'bills_due'),
        ('upcoming EMI payments', 'bills_due'),
        ('show my recent loan payments', 'recent_transactions'),
      ]) {
        expect((await plan(q)).responseType, type, reason: q);
      }
      final earned = await plan('How much did I earn in November?');
      expect((earned.responseType, earned.targetMonth, earned.targetYear), ('income_summary', 11, 2026));
    });

    test('OFF-04 a year named on its own is the period, and answers about one month keep their month', () async {
      for (final (q, year) in [
        ('How much did I spend in 2025?', 2025),
        ('What did I spend last year?', 2025),
        ('Total spending this year', 2026),
      ]) {
        final p = await plan(q);
        expect((p.targetMonth, p.targetYear), (null, year), reason: q);
      }
      // A model number or an amount is not a year.
      for (final q in [
        'Budget status this year', 'How are my savings goals this year?', 'Can I afford a phone in 2026?', 'payments of 2000',
        'show expenses for 2000 rupees', 'payments in 2000 rs', 'spent for 2000/-',
      ]) {
        final p = await plan(q);
        expect((p.targetMonth, p.targetYear), (12, 2026), reason: q);
      }

      final memory = ConversationMemory();
      Future<ExecutionPlan> say(String q) async =>
          memory.mergeNewPlan(await planner().plan(q, memory), query: q);
      await say('Food spending in November');
      final food = await say('and in 2025?');
      expect((food.category, food.targetMonth, food.targetYear), ('Food', null, 2025));
      await say('Budget status for November');
      final budget = await say('and in 2025?');
      expect((budget.responseType, budget.targetMonth, budget.targetYear), ('budget_status', 11, 2026));
      // After a year answer, an answer about one month takes this month, and a comparison the month before.
      for (final next in ['and budget status?', 'what about my budgets?']) {
        await say('Total spending this year');
        final budgets = await say(next);
        expect((budgets.responseType, budgets.targetMonth, budgets.targetYear), ('budget_status', 12, 2026), reason: next);
      }
      for (final first in ['Total spending this year', 'How much did I spend in 2025?']) {
        await say(first);
        final why = await say('and why did it increase?');
        expect((why.responseType, (why.targetMonth, why.targetYear, why.comparisonMonth, why.comparisonYear)),
            ('comparison', (12, 2026, 11, 2026)), reason: first);
      }
    });

    test('MISS-01 a day or week named on its own is the period, and a follow-up naming another period leaves it', () async {
      for (final (q, filter) in [
        ('How much did I spend today?', 'today'),
        ('What did I spend yesterday?', 'yesterday'),
        ('How much did I spend this week?', 'week'),
        ('spending in the last 7 days', 'week'),
      ]) {
        final p = await plan(q);
        expect((p.timeFilter, p.targetMonth, p.targetYear), (filter, null, null), reason: q);
        expect(RulePlanner.unmatched(q, p), isFalse, reason: q);
      }
      // One end of a range, a day with a month, a calendar week, a month answer and the weekend filter are not.
      for (final q in [
        'How much did I spend since yesterday?', 'How much did I spend this month till today?', 'How much did I spend last week?',
        'Budget status today', 'How much did I spend this weekend?',
      ]) {
        expect(RulePlanner.readsDays((await plan(q)).timeFilter), isFalse, reason: q);
      }
      // Only one of the days asked is answered.
      const three = 'How much did I spend today / this week / yesterday?';
      expect(RulePlanner.unmatched(three, await plan(three)), isTrue);
      // "today" in an overview question means now: the month overview, as before (the day is not read).
      for (final q in ['How am I doing today?', 'Give me a summary today']) {
        final p = await plan(q);
        expect((p.responseType, p.targetMonth, p.targetYear, p.timeFilter), ('financial_review', 12, 2026, null), reason: q);
        expect(RulePlanner.unmatched(q, p), isTrue, reason: q);
      }
      for (final q in ['Where did my money go today?', 'Spending summary today', 'Expense summary today']) {
        expect((await plan(q)).timeFilter, 'today', reason: q);
      }

      // The first day and the day after the last, across a month and a year end.
      final week = RulePlanner.days('week', DateTime(2026, 12, 3))!;
      expect((week.from, week.until), (DateTime(2026, 11, 27), DateTime(2026, 12, 4)));
      expect(RulePlanner.days('yesterday', DateTime(2027, 1, 1))!.from, DateTime(2026, 12, 31));
      RetrievedData read(String filter, DateTime from, DateTime until) => RetrievedData(
          transactions: [], budgets: [], goals: [], balances: [], netWorth: 0,
          span: (filter: filter, from: from, until: until));
      expect(read('week', DateTime(2026, 11, 27), DateTime(2026, 12, 4)).period,
          'the last 7 days (27 November – 3 December 2026)');
      expect(read('week', DateTime(2026, 12, 29), DateTime(2027, 1, 5)).inPeriod,
          'in the last 7 days (29 December 2026 – 4 January 2027)');
      expect(read('yesterday', DateTime(2026, 12, 23), DateTime(2026, 12, 24)).inPeriod, 'yesterday (23 December 2026)');

      final memory = ConversationMemory();
      Future<ExecutionPlan> say(String q) async =>
          memory.mergeNewPlan(await planner().plan(q, memory), query: q);
      await say('How much did I spend today?');
      final food = await say('and food?');
      expect((food.category, food.timeFilter, food.targetMonth, food.targetYear), ('Food', 'today', null, null));
      final before = await say('What about last month?');
      expect((before.timeFilter, before.targetMonth, before.targetYear), (null, 11, 2026));
      final day = await say('and yesterday?');
      expect((day.timeFilter, day.targetMonth, day.targetYear), ('yesterday', null, null));
    });

    test('OFF-14 the next day a recurring payment is recorded follows the posting rules', () {
      Map<String, Object?> rule(String date, String recurrence, {String? end, String? resume, String? accountResume}) => {
            'account_id': 1, 'category_id': 1, 'title': 'UAT_Rule', 'amount': 100.0, 'amount_minor': 10000,
            'type': 'expense', 'date': date, 'recurrence': recurrence, 'recurrence_end_date': end,
            'is_private': 0, 'created_at': '2026-01-01', 'recurrence_resume_after': resume,
            'account_resume_after': accountResume,
          };
      // Thursday 24 December 2026.
      DateTime? next(Map<String, Object?> r) => DatabaseRetriever.nextDue(r, DateTime(2026, 12, 24));
      expect(next(rule('2026-06-05', 'monthly')), DateTime(2027, 1, 5));
      expect(next(rule('2026-03-10', 'yearly')), DateTime(2027, 3, 10));
      expect(next(rule('2026-12-03', 'weekly')), DateTime(2026, 12, 31));
      // A rule that starts later is its own first payment.
      expect(next(rule('2027-01-20', 'monthly')), DateTime(2027, 1, 20));
      // Saturday 26 December moves back past Christmas to today, so the next is 26 January.
      expect(next(rule('2026-06-26', 'monthly')), DateTime(2027, 1, 26));
      // Days on or before the rule's or its account's resume day are not recorded.
      expect(next(rule('2026-06-05', 'monthly', resume: '2027-01-05')), DateTime(2027, 2, 5));
      expect(next(rule('2026-06-05', 'monthly', accountResume: '2027-01-05')), DateTime(2027, 2, 5));
      expect(next(rule('2026-06-05', 'monthly', end: '2026-12-31')), isNull);
    });

    test('MISS-02 MISS-04 MISS-05 a named bill, Netflix or "what did I buy" keeps its spending answer', () async {
      for (final (q, type) in [
        ('How much did I spend on electricity bill last month?', 'category_spending'),
        ('How much did I pay for the internet bill in November?', 'category_spending'),
        ('What did I buy at Amazon in November?', 'recent_transactions'),
        ('What did I buy last month?', 'recent_transactions'),
        ('How much did I spend on Netflix in November?', 'merchant_search'),
        ('Netflix spending last month', 'merchant_search'),
        ('How much did I pay for Spotify last month?', 'merchant_search'),
        // Bills, purchases and subscriptions asked as such are unchanged.
        ('Show bills due', 'bills_due'), ('Upcoming bills', 'bills_due'), ('How much are my bills?', 'bills_due'),
        ('my electricity bill', 'bills_due'), ('When do I pay my electricity bill?', 'bills_due'),
        ('How much is due on my electricity bill?', 'bills_due'), ('Can I buy a ₹50,000 laptop?', 'affordability'),
        ('Should I buy a bike?', 'affordability'), ('Netflix', 'subscription_summary'),
        ('Show my subscriptions', 'subscription_summary'), ('How much is my Netflix subscription?', 'subscription_summary'),
      ]) {
        expect((await plan(q)).responseType, type, reason: q);
      }
      final amazon = await plan('What did I buy at Amazon in November?');
      expect((amazon.merchant, amazon.targetType, amazon.targetMonth, amazon.targetYear), ('amazon', 'expense', 11, 2026));
      expect((await plan('How much did I spend on electricity bill last month?')).category, 'Utilities');
    });

    test('M3 earning against spending is the income answer, and two months are still compared', () async {
      for (final (q, month) in [
        ('How much did I earn and spend in November?', 11),
        ('What did I earn vs spend in November?', 11),
        ('income vs expenses this month', 12),
        ('spending versus income last month', 11),
        ('income vs expenses last month', 11),
        ('Compare my income and expenses for November', 11),
        ('compare income and spending this month', 12),
      ]) {
        final p = await plan(q);
        expect((p.intent, p.responseType, p.targetType, p.targetMonth, p.comparisonMonth),
            ('search', 'income_summary', null, month, null), reason: q);
      }
      for (final (q, month, before) in [
        ('Compare income and expenses this month vs last month', 12, 11),
        ('spending vs income in November vs October', 11, 10),
        ('income vs expenses this month vs last month', 12, 11),
        ('Compare income vs expenses with last month', 12, 11),
        ('compare November vs October', 11, 10),
        ('Why did my expenses increase when my income did not?', 12, 11),
      ]) {
        final p = await plan(q);
        expect((p.responseType, p.targetMonth, p.comparisonMonth), ('comparison', month, before), reason: q);
      }
    });

    test('a weekday is that day of this week, or the last one, never a merchant', () async {
      // Thursday 17 December 2026.
      for (final (q, filter, merchant) in [
        ('What did I spend on Monday?', 'monday', null),
        ('How much did I spend on Friday?', 'friday', null),
        ('Swiggy on Sunday', 'sunday', 'swiggy'),
        ('What did I spend on Thursday?', 'thursday', null),
        ('What did I spend last Thursday?', 'last thursday', null),
      ]) {
        final p = await plan(q);
        expect((p.timeFilter, p.merchant, p.targetMonth, p.targetYear), (filter, merchant, null, null), reason: q);
        expect(RulePlanner.unmatched(q, p), isFalse, reason: q);
      }
      // Every Monday, or Mondays, is not one day: it stays unmatched, and is not a merchant either.
      // A day ahead, or one end of a range, is not one either.
      for (final q in [
        'How much did I spend on Sundays?', 'How much do I spend every Monday?', 'How much did I spend since Monday?',
        'How much will I spend next Monday?', 'How much did I spend since last Monday?',
      ]) {
        final p = await plan(q);
        expect((p.timeFilter, p.merchant), (null, null), reason: q);
        expect(RulePlanner.unmatched(q, p), isTrue, reason: q);
      }
      final thursday = DateTime(2026, 12, 17);
      expect(RulePlanner.days('monday', thursday), (from: DateTime(2026, 12, 14), until: DateTime(2026, 12, 15)));
      expect(RulePlanner.days('thursday', thursday)!.from, thursday);
      // "last Thursday" on a Thursday is a week ago, as Quick add dates "spent 200 last thursday".
      expect(RulePlanner.days('last thursday', thursday)!.from, DateTime(2026, 12, 10));
      expect(RulePlanner.days('last monday', thursday), RulePlanner.days('monday', thursday));
      expect(RulePlanner.days('friday', thursday)!.from, DateTime(2026, 12, 11));
      expect(RulePlanner.days('monday', DateTime(2027, 1, 1))!.from, DateTime(2026, 12, 28));
      final monday = RetrievedData(
          transactions: [], budgets: [], goals: [], balances: [], netWorth: 0,
          span: (filter: 'monday', from: DateTime(2026, 12, 14), until: DateTime(2026, 12, 15)));
      expect(monday.inPeriod, 'on Monday (14 December 2026)');
      final lastThursday = RetrievedData(
          transactions: [], budgets: [], goals: [], balances: [], netWorth: 0,
          span: (filter: 'last thursday', from: DateTime(2026, 12, 10), until: DateTime(2026, 12, 11)));
      expect(lastThursday.period, 'Thursday (10 December 2026)');

      final memory = ConversationMemory();
      Future<ExecutionPlan> say(String q) async =>
          memory.mergeNewPlan(await planner().plan(q, memory), query: q);
      await say('What did I spend on Monday?');
      final food = await say('and food?');
      expect((food.category, food.timeFilter), ('Food', 'monday'));
      final before = await say('What about last month?');
      expect((before.timeFilter, before.targetMonth), (null, 11));
    });

    test('OFF-10 "Why did my expenses increase last month?" compares last month with the one before', () async {
      final why = await plan('Why did my expenses increase last month?');
      expect((why.responseType, (why.targetMonth, why.targetYear, why.comparisonMonth, why.comparisonYear)),
          ('comparison', (11, 2026, 10, 2026)));
      // As one side of a pair, last month is still set against this month.
      for (final q in [
        'Compare with last month', 'compare this month vs last month', 'compare last month with this month',
        'last month vs this month', 'did my spending go up compared to last month',
      ]) {
        final p = await plan(q);
        expect((p.targetMonth, p.targetYear, p.comparisonMonth, p.comparisonYear), (12, 2026, 11, 2026), reason: q);
      }
      expect((await plan('food last month')).targetMonth, 11);
    });

    test('MISS-03 a follow-up to a comparison compares too, never with "all recorded dates"', () async {
      for (final (first, next, months) in [
        ('Why did expenses increase?', 'and last month?', (11, 2026, 10, 2026)),
        ('Why did expenses increase?', 'what about November?', (11, 2026, 10, 2026)),
        ('compare November vs October', 'and in October?', (10, 2026, 9, 2026)),
        // With the period kept, the pair asked about is kept.
        ('compare November vs June', 'only above 500', (11, 2026, 6, 2026)),
      ]) {
        final memory = ConversationMemory();
        Future<ExecutionPlan> say(String q) async =>
            memory.mergeNewPlan(await planner().plan(q, memory), query: q);
        await say(first);
        final p = await say(next);
        expect((p.responseType, (p.targetMonth, p.targetYear, p.comparisonMonth, p.comparisonYear)), ('comparison', months),
            reason: '$first >> $next');
      }
    });

    test('OFF-06 a question counts as unmatched only when the planner could not place it', () async {
      for (final q in [
        'How much did I spend this month?', 'UPI payments above 500', 'How to save more?', 'How much did I spend in 2025?',
        'What did I spend last year?', 'Where did my money go?', 'What if I cut food spending by 20%?',
      ]) {
        expect(RulePlanner.unmatched(q, await plan(q)), isFalse, reason: q);
      }
      // Nothing but the period was read, or the plan holds another year, day or date than the question names.
      for (final q in [
        'tell me something', 'grocery spending this month', 'how much tax did I pay this year',
        'How much have I spent since 2025?', 'How much did I spend on 5 December?', 'How much will I spend next month?',
        // The total of the matching rows is not their average.
        'average spending on upi', 'average cash spending', 'average spending above 500', 'What is my average weekend spending?',
      ]) {
        expect(RulePlanner.unmatched(q, await plan(q)), isTrue, reason: q);
      }
      // The year beside a month is read with it.
      for (final (q, month) in [
        ('How much did I spend in November in 2025?', 11), ('How much did I spend in March last year?', 3),
        ('How much in May I spent last year?', null), ('How much in may i spent?', 5),
      ]) {
        final p = await plan(q);
        if (month != null) expect((p.targetMonth, p.targetYear), (month, month == 5 ? 2026 : 2025), reason: q);
        if (month != 5 && month != null) expect(RulePlanner.unmatched(q, p), isFalse, reason: q);
      }
      expect(RulePlanner.unmatched('What is my average monthly spending?', await plan('What is my average monthly spending?')),
          isFalse);
      // A day or week question counts as matched once its plan holds the day.
      ExecutionPlan spent(String? timeFilter) => ExecutionPlan.fromJson({
            'intent': 'search', 'responseType': 'financial_review', 'targetType': 'expense',
            'targetMonth': 12, 'targetYear': 2026, 'timeFilter': timeFilter,
          });
      for (final (q, missed) in [('Which month was my most expensive?', true), ('What was my largest expense last month?', false)]) {
        expect(RulePlanner.unmatched(q, await RulePlanner().plan(q, ConversationMemory())), missed, reason: q);
      }
      expect(RulePlanner.unmatched('How much did I spend today?', spent(null)), isTrue);
      expect(RulePlanner.unmatched('How much did I spend today?', spent('today')), isFalse);
      expect(RulePlanner.unmatched('How much did I spend this week?', spent('weekend')), isTrue);
    });

    test('OFF-05 an amount bound marks a question about records, not a record to add', () async {
      for (final q in ['spent above 500 last month', 'Swiggy spend over 300 in November', 'paid more than 2000 this month',
          'money spent on food more than 1000', 'UPI payments under Rs. 400']) {
        expect(RulePlanner.hasAmountBound(q), isTrue, reason: q);
      }
      for (final r in ['spent 100 on pani puri', 'paid 500 over UPI', 'got salary 50000', 'moved 2000 from HDFC to cash']) {
        expect(RulePlanner.hasAmountBound(r), isFalse, reason: r);
      }
      expect((await plan('UPI payments under Rs. 400')).maxAmount, 400.0);
    });
  });

  group('105 digit grouping and saved cards', () {
    test('NEW-022 rupees use lakh and crore grouping and keep the paise', () {
      expect(CoachingEngine.money(131750), '₹1,31,750.00');
      expect(CoachingEngine.money(12345678.9), '₹1,23,45,678.90');
      expect(CoachingEngine.money(-1234.5), '-₹1,234.50');
      expect(CoachingEngine.money(0), '₹0.00');
    });

    test('NEW-022 other currencies group by thousands', () {
      CurrencyFormatter.displayCurrency = 'USD';
      expect(CoachingEngine.money(1234567.5), r'$1,234,567.50');
    });

    test('NEW-022 the welcome summary groups digits and does not round cash flow', () {
      final text = welcomeFigures(131750.0, {
        'totalIncome': 8765.44,
        'totalExpense': 1234.56,
        'savingsRate': 85.9,
      });
      expect(text, contains('- **Net Worth**: **₹1,31,750.00**'));
      expect(text, contains('- **Cash Flow**: Income ₹8,765.44 / Expenses ₹1,234.56'));
    });

    test('every card type is saved by name and read back, through JSON as the database stores it', () {
      for (final type in UiComponentType.values) {
        final saved = jsonDecode(jsonEncode(savedComponent(UiComponent(type: type, data: {'k': 1}))));
        expect(saved['type'], type.name);
        final read = componentFromSaved(saved)!;
        expect(read.type, type);
        expect(read.data, {'k': 1});
      }
    });

    test('an answer saved with position numbers is still read', () {
      final read = componentFromSaved({'type': UiComponentType.decisionCard.index, 'data': {'price': 5.0}})!;
      expect(read.type, UiComponentType.decisionCard);
    });

    test('a card of an unknown type or a damaged card is skipped, not fatal', () {
      expect(componentFromSaved({'type': 'noSuchCard', 'data': <String, Object?>{}}), isNull);
      expect(componentFromSaved({'type': 9999, 'data': <String, Object?>{}}), isNull);
      expect(componentFromSaved({'type': -1, 'data': <String, Object?>{}}), isNull);
      expect(componentFromSaved({'type': 'summary'}), isNull);
      expect(componentFromSaved('summary'), isNull);
    });
  });
}
