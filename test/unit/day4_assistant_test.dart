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
import 'package:money_manager/core/analytics/analyzers/cash_flow_predictor.dart';
import 'package:money_manager/core/analytics/analyzers/expense_analyzer.dart';
import 'package:money_manager/core/analytics/analyzers/goal_planner.dart';
import 'package:money_manager/core/analytics/analyzers/goal_predictor.dart';
import 'package:money_manager/core/analytics/analyzers/income_analyzer.dart';
import 'package:money_manager/core/analytics/analyzers/purchase_advisor.dart';
import 'package:money_manager/core/analytics/analyzers/risk_analyzer.dart';
import 'package:money_manager/core/analytics/analyzers/spending_predictor.dart';
import 'package:money_manager/core/analytics/capability.dart';
import 'package:money_manager/core/analytics/explainable_value.dart';
import 'package:money_manager/core/analytics/financial_snapshot.dart';
import 'package:money_manager/core/analytics/models/monthly_forecast.dart';
import 'package:money_manager/core/database/daos/transaction_dao.dart';
import 'package:money_manager/core/database/database.dart';
import 'package:money_manager/core/utils/currency_formatter.dart';
import 'package:money_manager/models/account.dart';
import 'package:money_manager/models/category.dart';
import 'package:money_manager/models/savings_goal.dart';
import 'package:money_manager/models/transaction.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' hide Transaction;

/// Day 4 Assistant (#9 #32 #33 #34 #35 #36 #71 #72 #107, NEW-013, NEW-014).
///
/// Disposable INR data. Every expected figure was added up by hand in paise:
/// November 2026: income 80,000.55; spending 5,150.95 (Food 1,750.80, Other 3,400.15);
/// a 2,000.40 card payment and a 300.30 transfer are not spending.
/// October 2026: spending 100.10.
/// Balances: bank 1,25,448.90, card -3,999.95, cash 2,300.80. Net worth is bank
/// plus cash, 1,27,749.70; the card and the 8,000.25 saved in the goal are not in it.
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

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('day4_assistant_');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (_) async => dir.path,
      );
      db = await AppDatabase.instance.database;
      for (final table in ['transaction_log', 'account', 'savings_goal', 'budget']) {
        await db.delete(table);
      }
    });

    tearDown(() async {
      await AppDatabase.instance.close();
      await dir.delete(recursive: true);
    });

    Future<int> account(String name, String type, int openingMinor) => db.insert('account', {
          'name': name, 'type': type,
          'balance': openingMinor / 100, 'balance_minor': openingMinor,
          'initial_balance': openingMinor / 100, 'initial_balance_minor': openingMinor,
          'icon': 'x', 'color': '#000000', 'is_shared': 0, 'created_at': '2026-01-01',
        });
    Future<int> category(String name) async =>
        (await db.query('category', where: 'name = ?', whereArgs: [name])).first['id'] as int;

    Future<void> seed() async {
      final bank = await account('UAT_Bank', 'Bank', 5000000);
      final card = await account('UAT_Card', 'Credit Card', -300025);
      final cash = await account('UAT_Cash', 'Cash', 200050);
      final food = await category('Food');
      final other = await category('Other');
      final payment = await category('Credit Card Payment');
      final dao = TransactionDao();
      Transaction entry(String title, double amount, String type, int month, int day,
              {int? from, int? to, int? cat}) =>
          Transaction(
            accountId: from ?? bank, categoryId: cat ?? food, title: title, amount: amount,
            type: type, date: DateTime(2026, month, day), transferToAccountId: to,
            recurrence: 'none', isPrivate: false, createdAt: today(),
          );
      await dao.insertTransaction(entry('Salary', 80000.55, 'income', 11, 2, cat: other));
      await dao.insertTransaction(entry('Swiggy order', 1250.75, 'expense', 11, 5));
      await dao.insertTransaction(entry('Weekly shop', 900.10, 'expense', 11, 12), splits: [
        {'categoryId': food, 'amount': 500.05},
        {'categoryId': other, 'amount': 400.05},
      ]);
      await dao.insertTransaction(entry('Phone', 3000.10, 'expense', 11, 15, from: card, cat: other));
      await dao.insertTransaction(entry('Card bill', 2000.40, 'expense', 11, 20, to: card, cat: payment));
      await dao.insertTransaction(entry('To cash', 300.30, 'transfer', 11, 22, to: cash));
      await dao.insertTransaction(entry('Chocolate', 100.10, 'expense', 10, 10));
      // A stored repeating rule, dated outside both months.
      await db.insert('transaction_log', {
        'account_id': bank, 'category_id': other, 'title': 'UAT_Flat rent',
        'amount': 18250.25, 'amount_minor': 1825025, 'type': 'expense', 'date': '2026-08-01',
        'recurrence': 'monthly', 'is_private': 0, 'created_at': '2026-08-01',
      });
      await db.insert('savings_goal', {
        'name': 'UAT_Goa', 'target_amount': 100000.0,
        'current_amount': 8000.25, 'current_amount_minor': 800025,
        'color': '000000', 'icon': 'x', 'created_at': '2026-01-01',
      });
    }

    /// Runs a question through the same engines the chat screen uses.
    Future<FinancialContext> ask(String question) async {
      final p = await plan(question);
      final data = await DatabaseRetriever.retrieve(p);
      return AgentOrchestrator(engines: [
        MetricsEngine(), InsightEngine(), ScoreEngine(), InvestigationEngine(),
        PredictionEngine(), DecisionEngine(), ScenarioEngine(), EvaluationEngine(),
        CoachingEngine(),
      ]).orchestrate(FinancialContext.initial(question, p, data));
    }

    String textOf(FinancialContext context) =>
        [for (final c in UIAdapter.adapt(context)) '${c.data}', '${context.coaching.toJson()}'].join('\n');

    /// Every rupee amount a reader can see in the answer, in paise.
    Set<int> paiseIn(String text) => {
          for (final m in RegExp(r'(-?)₹\s*(\d[\d,]*(?:\.\d+)?)').allMatches(text))
            (double.parse(m.group(2)!.replaceAll(',', '')) * 100).round() *
                (m.group(1) == '-' ? -1 : 1)
        };

    /// The money values that cards draw from numbers rather than from text.
    Set<int> cardPaise(FinancialContext context) {
      const keys = {
        'amount', 'balance', 'totalBalance', 'price', 'income', 'expense', 'savings',
        'spent', 'limit', 'target', 'current', 'absoluteIncrease',
      };
      final found = <int>{};
      void walk(Object? node) {
        if (node is Map) {
          node.forEach((k, v) {
            if (keys.contains(k) && v is num) {
              found.add((v * 100).round());
            } else {
              walk(v);
            }
          });
        } else if (node is List) {
          node.forEach(walk);
        }
      }

      for (final c in UIAdapter.adapt(context)) {
        walk(c.data);
      }
      return found;
    }

    final expected = <String, Set<int>>{
      'Account balances': {12774970, 12544890, -399995, 230080},
      'Show bills due': {1825025},
      'Show my subscriptions': {1825025},
      'How much did I spend at Swiggy in November?': {125075},
      'Food spending in November': {175080},
      'What was my income in November?': {8000055, 515095, 7484960},
      'Biggest expense in November': {300010},
      'Compare November vs October': {515095, 10010, 505085, 165070, 340015},
      'Recent transactions in November': {30030, 200040, 300010, 90010, 125075},
      'Budget status for November': <int>{},
      'How are my savings goals in November?': {800025, 10000000, 7484960},
      // Price, spendable balance (bank + cash: 1,25,448.90 + 2,300.80), average of the
      // three full months before December (0 + 100.10 + 5,150.95) / 3, three times that,
      // and what is left on top.
      'Can I buy a ₹50,000 laptop?': {5000000, 12774970, 175035, 525105, 7249865},
      'What if I stop ordering food in November?': {175080, 525240, 1050480, 2100960},
      'How did November go?': {8000055, 515095},
      'Where did my money go in November?': {8000055, 515095},
    };

    // Figures a card draws as numbers in addition to the ones in the text:
    // the budget card heads its list with income, spending and the difference.
    const onCardOnly = <String, Set<int>>{
      'Budget status for November': {8000055, 515095, 7484960},
    };

    for (final entry in expected.entries) {
      test('#9 "${entry.key}" shows only figures from the stored records', () async {
        await seed();
        final context = await ask(entry.key);
        final shown = paiseIn(textOf(context));
        expect(shown.difference(entry.value), isEmpty, reason: 'unexplained figures');
        expect(cardPaise(context).difference({0, ...entry.value, ...?onCardOnly[entry.key]}), isEmpty,
            reason: 'unexplained figures on a card');
        expect(shown, containsAll(entry.value));
      });

      test('#9 "${entry.key}" invents nothing on an empty database', () async {
        final context = await ask(entry.key);
        // The only figure allowed is a price the user typed; zero is a true total.
        final allowed = {0, if (entry.key.contains('50,000')) 5000000};
        expect(paiseIn(textOf(context)).difference(allowed), isEmpty);
        expect(cardPaise(context).difference(allowed), isEmpty);
      });
    }

    test('#9 the account card carries the stored balances and nothing about bills', () async {
      await seed();
      final card = UIAdapter.adapt(await ask('Account balances'))
          .singleWhere((c) => c.type == UiComponentType.accountBalanceCard);
      expect(card.data.keys, unorderedEquals(['totalBalance', 'accounts']));
      expect(((card.data['totalBalance'] as num) * 100).round(), 12774970);
    });

    test('#32 the Assistant states how long a goal needs at the recorded rate', () async {
      await seed();
      // 91,999.75 still needed, 74,849.60 left over in November: two months.
      expect((await ask('How are my savings goals in November?')).coaching.summary,
          contains('needs about **2 months** more'));
    });

    test('NEW-013 with nothing recurring, bills and subscriptions say so', () async {
      expect((await ask('Show bills due')).coaching.summary, contains('no recurring payments'));
      expect((await ask('Show my subscriptions')).coaching.summary, contains('no recurring payments'));
    });

    for (final question in [
      'How much did I spend at Swiggy in March 2026?',
      'Food spending in March 2026',
      'Recent transactions in March 2026',
      'Biggest expense in March 2026',
      'What was my income in March 2026?',
      'How did March 2026 go?',
    ]) {
      test('#35 "$question" is not answered with another month', () async {
        await seed();
        final context = await ask(question);
        expect(context.rawData.period, 'March 2026');
        expect(context.rawData.transactions, isEmpty);
        expect(context.coaching.summary, contains('March 2026'));
        expect(context.coaching.summary, isNot(contains('November')));
        expect(context.coaching.summary, isNot(contains('this month')));
      });
    }

    test('#35 an answer with records names its month', () async {
      await seed();
      for (final q in ['Food spending in November', 'Biggest expense in November', 'How did November go?']) {
        expect((await ask(q)).coaching.summary, contains('November 2026'), reason: q);
      }
    });

    test('#34 the saved percentage is income minus spending over income', () async {
      await seed();
      final context = await ask('How did November go?');
      expect(savedLine(context.metrics), '- **Saved this month**: 93.6% of income');
    });
  });

  group('#34 savings rate', () {
    test('a 10% rate is shown as 10%, not as the internal score', () {
      expect(savedLine({'totalIncome': 10000.0, 'savingsRate': 10.0}), contains('10.0%'));
    });
    test('no income means no percentage', () {
      expect(savedLine({'totalIncome': 0.0, 'savingsRate': 0.0}), isNot(contains('%')));
    });
  });

  group('#33 amounts', () {
    const cases = {
      '50,000': 50000.0,
      '1,50,000': 150000.0,
      '150,000.75': 150000.75,
      '₹50,000': 50000.0,
      'Rs. 2,499.50': 2499.50,
      'INR 999': 999.0,
      '50k': 50000.0,
      '2.5 lakh': 250000.0,
      '500': 500.0,
    };
    cases.forEach((typed, value) {
      test('"$typed"', () => expect(AssistantAmounts.price('Can I buy a $typed laptop?'), value));
    });

    test('a model number is not the price', () {
      expect(AssistantAmounts.price('can I afford an iPhone 15 for 80,000'), 80000.0);
    });

    const words = {
      '5 thousand': 5000.0,
      '5 thousands': 5000.0,
      '2 hazar': 2000.0,
      '1 crore': 10000000.0,
      'Rs. 500/-': 500.0,
      '100rs': 100.0,
    };
    words.forEach((typed, value) {
      test('QA-01 "$typed"', () => expect(AssistantAmounts.price('Can I buy a $typed laptop?'), value));
    });

    test('QA-01 "cr", "L" and an amount past the 12 whole digits give no price', () {
      for (final typed in ['1.2 cr', '2.5L', '5000 Cr', '100000 crore', '10000000000 crore']) {
        expect(AssistantAmounts.price('Can I buy a $typed laptop?'), isNull, reason: typed);
      }
      // The other amount in the question is still read.
      expect(AssistantAmounts.price('Can I buy a 2.5L car or a 90,000 bike?'), 90000.0);
      expect(AssistantAmounts.first('What if I save 5 thousand more each month?'), 5000.0);
    });

    test('QA-01 a number word sets the bound', () async {
      expect((await plan('spent above 5 thousand last month')).minAmount, 5000.0);
      expect((await plan('spent above 1.2 cr last month')).minAmount, isNull);
    });

    test('filters use the typed amount', () async {
      expect((await plan('spending above 1,50,000.50')).minAmount, 150000.50);
      expect((await plan('payments under ₹2,500')).maxAmount, 2500.0);
    });

    test('a purchase question is not filtered by the item', () async {
      final p = await plan('Can I buy a ₹50,000 laptop?');
      expect(p.responseType, 'affordability');
      expect([p.merchant, p.category, p.minAmount, p.maxAmount], everyElement(isNull));
    });
  });

  group('#72 words and follow-ups', () {
    test('"chocolate" is not Ola', () async {
      final p = await plan('how much went on chocolate');
      expect(p.merchant, 'chocolate');
      expect(p.category, isNull);
    });

    for (final q in ['spending at the market', 'give me a summary', 'did spending decrease', 'maybe show food', 'junk food', 'may I see my expenses']) {
      test('"$q" names no month', () async {
        final p = await plan(q);
        expect((p.targetMonth, p.targetYear), (12, 2026));
        expect(RulePlanner.namesPeriod(q), isFalse);
      });
    }

    test('months compare in the order they are typed', () async {
      final a = await plan('compare June vs May');
      expect((a.targetMonth, a.comparisonMonth), (6, 5));
      final b = await plan('compare May vs June');
      expect((b.targetMonth, b.comparisonMonth), (5, 6));
    });

    test('a month that has not happened yet this year is last year', () async {
      final march = RulePlanner(now: () => DateTime(2026, 3, 10));
      final p = await march.plan('food in November', ConversationMemory());
      expect((p.targetMonth, p.targetYear), (11, 2025));
    });

    test('last month crosses the year', () async {
      final jan = RulePlanner(now: () => DateTime(2027, 1, 5));
      final p = await jan.plan('food last month', ConversationMemory());
      expect((p.targetMonth, p.targetYear), (12, 2026));
    });

    test('there is no time-of-day filter', () async {
      expect((await plan('food at night')).timeFilter, isNull);
      expect((await plan('evening coffee')).timeFilter, isNull);
    });

    test('a new question does not inherit the earlier merchant or amount', () async {
      final memory = ConversationMemory();
      Future<ExecutionPlan> say(String q) async =>
          memory.mergeNewPlan(await planner().plan(q, memory), query: q);
      expect((await say('swiggy above 500 in november')).merchant, 'swiggy');
      final next = await say('how did November go?');
      expect([next.merchant, next.minAmount], everyElement(isNull));
    });

    test('a worded follow-up keeps the merchant and changes the month', () async {
      final memory = ConversationMemory();
      Future<ExecutionPlan> say(String q) async =>
          memory.mergeNewPlan(await planner().plan(q, memory), query: q);
      await say('swiggy in november');
      final next = await say('what about October?');
      expect((next.merchant, next.targetMonth, next.responseType), ('swiggy', 10, 'merchant_search'));
      final same = await say('only above 500');
      expect((same.merchant, same.targetMonth, same.minAmount), ('swiggy', 10, 500.0));
    });
  });

  group('#107 and #36 what the screen says', () {
    test('Food is described as the category', () {
      final text = welcomeHighlights({'categoryShares': {'Food': 1750.80}});
      expect(text, contains('**Food**: ₹1,750.80'));
      expect(text.toLowerCase(), isNot(contains('delivery')));
      expect(text, isNot(contains('30%')));
    });

    // The screen itself (no cloud switch or consent dialog) is checked by the widget test
    // test/widget/assistant_screen_test.dart; these two are build configuration.
    test('no agent dependency remains in the build', () {
      expect(File('android/app/build.gradle').readAsStringSync(), isNot(contains('google-adk')));
      expect(File('lib/core/agent/agent_service.dart').existsSync(), isFalse);
    });
  });

  group('NEW-013 saved answers', () {
    test('an answer saved by an older build is hidden', () {
      expect(isOutdatedAssistantAnswer('{"isStructured":true,"widgets":[]}'), isTrue);
      expect(isOutdatedAssistantAnswer('- **Food Delivery**: x Proactive Insights Dashboard'), isTrue);
    });
    test('current answers and user text are not', () {
      expect(isOutdatedAssistantAnswer('{"isStructured":true,"answerVersion":2,"widgets":[]}'), isFalse);
      expect(isOutdatedAssistantAnswer('Food Delivery budget?'), isFalse);
    });
  });

  group('#32 #71 analyzers', () {
    final now = DateTime(2026, 12, 17);
    OrchestratorContext context({
      List<Transaction> transactions = const [],
      List<SavingsGoal> goals = const [],
      List<Account> accounts = const [],
    }) =>
        OrchestratorContext(FinancialSnapshot(
          transactions: transactions,
          categories: const [Category(id: 1, name: 'Other', icon: '', color: '', isDefault: true)],
          budgets: const [],
          goals: goals,
          debts: const [],
          accounts: accounts,
          selectedMonth: '2026-12',
          selectedDate: now,
        ));

    Transaction tx(double amount, String type, {int? to}) => Transaction(
          accountId: 1, categoryId: 1, title: 'UAT', amount: amount, type: type,
          date: DateTime(2026, 12, 5), transferToAccountId: to, recurrence: 'none',
          isPrivate: false, createdAt: now,
        );

    SavingsGoal goal(DateTime targetDate) => SavingsGoal(
          id: 1, name: 'Emergency Fund', targetAmount: 120000, currentAmount: 0,
          targetDate: targetDate, color: '000000', icon: 'x', createdAt: now,
        );

    Future<OrchestratorContext> plannedFor(List<Transaction> txs, DateTime targetDate) async {
      final c = context(transactions: txs, goals: [goal(targetDate)]);
      c.incomeAnalysis = await IncomeAnalyzer().execute(c);
      c.expenseAnalysis = await ExpenseAnalyzer().execute(c);
      c.forecast = MonthlyForecast(
        predictedMonthEndSpend: const ExplainableValue(value: 0.0),
        predictedMonthEndBalance: const ExplainableValue(value: 0.0),
        predictedIncomeTotal: const ExplainableValue(value: 0.0),
        cashFlowTrend: const {},
        goalForecasts: await GoalPredictor().execute(c),
      );
      await GoalPlanner().execute(c);
      return c;
    }

    test('#32 the delay follows the saving rate: 12 months of saving against a 6 month date', () async {
      final c = await plannedFor([tx(10000, 'income')], DateTime(2027, 6, 17));
      // Saving 10,000 a month toward 120,000 ends on 17 Dec 2027: 183 days after 17 Jun 2027.
      expect(c.goals!.allocations.single.delayDays, 183);
    });

    test('#32 saving twice as fast puts the same goal ahead of the same date', () async {
      final c = await plannedFor([tx(30000, 'income')], DateTime(2027, 6, 17));
      expect(c.goals!.allocations.single.delayDays, lessThan(0));
    });

    test('#32 with no savings there is no status and no date', () async {
      final c = await plannedFor(const [], DateTime(2027, 1, 17));
      expect(c.forecast!.goalForecasts[1]!.value, 'Not enough data');
      expect(c.goals!.allocations.single.delayDays, 0);
      expect(c.goals!.recommendations, contains('cannot be estimated'));
      expect(c.goals!.recommendations, isNot(contains('on track')));
    });

    test('#32 a card payment is not spending in the saving rate', () async {
      final c = context(transactions: [tx(1000, 'expense'), tx(2000.40, 'expense', to: 2), tx(300, 'transfer', to: 3)]);
      expect((await ExpenseAnalyzer().execute(c)).totalExpense, 1000);
    });

    test('#71 no spending means no runway figure', () async {
      final risk = await RiskAnalyzer().execute(context());
      expect(risk.cashRunwayMonths, isNull);
      expect(risk.reason, contains('runway is unknown'));
    });

    test('#71 no budget means no expected daily pace', () async {
      final velocity = await SpendingPredictor().execute(context());
      expect(velocity.expectedDailyPace, 0);
      expect(velocity.isAheadOfPace, isFalse);
      expect(velocity.statusDescription, 'No budget set');
    });

    test('#71 no measured pace means no projected balances', () async {
      expect(await CashFlowPredictor().execute(context()), hasLength(1));
    });

    test('#9 a purchase check invents no emergency fund and no savings', () async {
      final c = context(accounts: [
        Account(id: 1, name: 'UAT_Bank', type: 'Bank', balance: 40000, icon: 'x', color: '000000', isShared: false, createdAt: now),
      ])
        ..simulatedPurchaseAmount = 30000;
      final decision = await PurchaseAdvisor().execute(c);
      expect(decision.isApproved, isTrue);
      expect(decision.explanation, contains('no emergency fund goal recorded'));
      expect(decision.explanation, contains('cannot be estimated'));
      expect(decision.explanation, isNot(contains('15000')));
      expect(decision.budgetRecoveryDays, 0);
    });
  });
}
