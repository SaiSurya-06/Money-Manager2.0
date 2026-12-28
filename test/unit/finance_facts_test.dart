import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:money_manager/core/agent/execution_plan.dart';
import 'package:money_manager/core/agent/planner.dart';
import 'package:money_manager/core/ai/ai_assistant.dart';
import 'package:money_manager/core/ai/ai_client.dart';
import 'package:money_manager/core/ai/ai_connection.dart';
import 'package:money_manager/core/ai/finance_facts.dart';
import 'package:money_manager/core/ai/finance_facts_loader.dart';
import 'package:money_manager/core/database/database.dart';
import 'package:money_manager/pages/more/chatbot_page.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// The figures the user's own AI receives, and how far its answers are
/// trusted. Disposable INR rows; "today" is 24 December 2026; every expected
/// figure was added up by hand in rupees.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final today = DateTime(2026, 12, 24);

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('figures worked out on the phone', () {
    test('averages use full months only; income needed adds goal saving', () {
      // Records start 10 Sep, so Sep is partial and Dec is not finished: Oct and Nov count.
      final s = FinanceFacts.summary(
        today: today,
        firstRecord: DateTime(2026, 9, 10),
        months: const [
          MonthTotals('2026-09', 5000000, 3000000),
          MonthTotals('2026-10', 8000000, 6000000),
          MonthTotals('2026-11', 8200000, 7000000),
          MonthTotals('2026-12', 4000000, 4000000),
        ],
        billsPerMonthMinor: 1500000,
        goalsPerMonthMinor: 500000,
        debtPaymentsPerMonthMinor: 0,
      );
      expect((s['full_months_of_records'], s['average_monthly_income'], s['average_monthly_spending']), (2, 81000.0, 65000.0));
      expect((s['income_needed_to_cover_spending'], s['income_needed_to_cover_spending_and_goals']), (65000.0, 70000.0));
      expect((s['this_month'] as Map)['spending_projected_for_month'], 51666.66, reason: '40,000 × 31 / 24');
    });

    test('the projection never falls below what the month already holds, later-dated records included', () {
      // 2,000 by the 24th and 10,000 booked for the 28th: 2,000 × 31 / 24 would be 2,583.33.
      final m = FinanceFacts.summary(
        today: today,
        firstRecord: DateTime(2026, 12, 10),
        months: const [MonthTotals('2026-12', 0, 1200000)],
        thisMonthToDate: const MonthTotals('2026-12', 0, 200000),
        billsPerMonthMinor: 0,
        goalsPerMonthMinor: 0,
        debtPaymentsPerMonthMinor: 0,
      )['this_month'] as Map;
      expect((m['spending_so_far'], m['spending_in_month'], m['spending_projected_for_month']), (2000.0, 12000.0, 12000.0));
    });

    test('with no month to average, the income needed is not estimated before the 15th', () {
      Map<String, Object?> on(int day) => FinanceFacts.summary(
            today: DateTime(2026, 12, day),
            firstRecord: DateTime(2026, 12, 1),
            months: const [MonthTotals('2026-12', 0, 2500000)],
            billsPerMonthMinor: 0,
            goalsPerMonthMinor: 0,
            debtPaymentsPerMonthMinor: 0,
          );
      // Rent of 25,000 on the 1st would read as 25,000 × 31 / 5 = 1,55,000 a month.
      expect((on(5)['income_needed_to_cover_spending'], on(5)['income_needed_to_cover_spending_and_goals']), (null, null));
      expect(on(15)['income_needed_to_cover_spending'], 51666.66, reason: '25,000 × 31 / 15');
    });

    group('from the database', () {
      late Directory dir;
      late Database db;

      setUp(() async {
        dir = await Directory.systemTemp.createTemp('finance_facts_');
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => dir.path,
        );
        db = await AppDatabase.instance.database;
        for (final table in ['transaction_log', 'account', 'savings_goal', 'budget', 'debt_loan']) {
          await db.delete(table);
        }
      });

      tearDown(() async {
        await AppDatabase.instance.close();
        await dir.delete(recursive: true);
      });

      Future<int> addCategory(String name, String type) =>
          db.insert('category', {'name': name, 'icon': 'x', 'color': '000000', 'type': type});
      Future<int> addAccount(String name, int minor, {String type = 'Bank', int archived = 0, String? resume}) =>
          db.insert('account', {
            'name': name, 'type': type, 'balance': minor / 100, 'balance_minor': minor,
            'initial_balance': minor / 100, 'initial_balance_minor': minor, 'icon': 'x', 'color': '#000000',
            'is_shared': 0, 'created_at': '2026-01-01', 'is_archived': archived, 'recurrence_resume_after': resume,
          });
      Future<int> add(int account, String title, int category, int minor, String type, String date,
              {int private = 0, int? parent, String recurrence = 'none', String? kind, int? owner}) =>
          db.insert('transaction_log', {
            'account_id': account, 'category_id': category, 'title': title, 'amount': minor / 100,
            'amount_minor': minor, 'type': type, 'date': date, 'is_private': private, 'parent_id': parent,
            'recurrence': recurrence, 'entry_kind': kind, 'entry_owner_id': owner, 'created_at': date,
          });

      test('this month is set against the same days of last month; one dated later counts in the month, not so far',
          () async {
        final rent = await addCategory('UAT_Rent', 'expense');
        final food = await addCategory('UAT_Food', 'expense');
        final salary = await addCategory('UAT_Salary', 'income');
        final bank = await addAccount('UAT_Bank', 10000000);
        for (final (title, category, minor, type, date) in [
          ('UAT_Salary', salary, 8000000, 'income', '2026-10-01'),
          ('UAT_House rent', rent, 2000000, 'expense', '2026-10-03'),
          ('UAT_Lunch', food, 300000, 'expense', '2026-10-20'),
          ('UAT_Salary', salary, 8000000, 'income', '2026-11-01'),
          ('UAT_House rent', rent, 2000000, 'expense', '2026-11-03'),
          ('UAT_Lunch', food, 1000000, 'expense', '2026-11-20'),
          ('UAT_Salary', salary, 8000000, 'income', '2026-12-01'),
          ('UAT_House rent', rent, 2000000, 'expense', '2026-12-03'),
          // Booked ahead of "today", 5 December: in December, as the Dashboard counts it, but not spent yet.
          ('UAT_Concert', food, 250000, 'expense', '2026-12-12'),
          ('UAT_Insurance', food, 200000, 'expense', '2027-01-05'),
        ]) {
          await add(bank, title, category, minor, type, date);
        }

        final facts = await FinanceFactsLoader.load(db, today: DateTime(2026, 12, 5));
        final month = (facts['summary'] as Map)['this_month'] as Map;
        expect((facts['months'] as List).map((m) => (m as Map)['month']).toList(), ['2026-10', '2026-11', '2026-12']);
        expect((month['income_so_far'], month['spending_so_far'], month['spending_in_month']), (80000.0, 20000.0, 22500.0));
        final dec = (facts['months'] as List).cast<Map>().last;
        expect(dec['spending'], 22500.0);
        expect(dec['spending_by_category'], {'UAT_Rent': 20000.0, 'UAT_Food': 2500.0});
        expect((facts['summary'] as Map)['full_months_spending_was_above_income'], 'never');
        // 20,000 so far + (30,000 in all of November − 20,000 by 5 November), not 20,000 × 31 / 5.
        expect(month['spending_projected_for_month'], 30000.0);
        expect(month['same_days_last_month'], {
          'days': '2026-11-01 to 2026-11-05',
          'income': 80000.0,
          'spending': 20000.0,
          'spending_by_category': {
            'UAT_Rent': '₹20,000.00 this month so far, the same as in the same days of last month',
          },
        });
        expect(((facts['recent_records'] as List).first as Map)['title'], 'UAT_House rent');
        expect(jsonEncode(facts), allOf(isNot(contains('UAT_Concert')), isNot(contains('UAT_Insurance'))));
      });

      test('a merchant, category or older month the question names is totalled from every record', () async {
        final food = await addCategory('UAT_Food', 'expense');
        final shopping = await addCategory('UAT_Shopping', 'expense');
        final salary = await addCategory('UAT_Salary', 'income');
        final bank = await addAccount('UAT_Bank', 10000000);
        await add(bank, 'UAT_Salary', salary, 8000000, 'income', '2025-03-01');
        await add(bank, 'Swiggy order', food, 45050, 'expense', '2025-03-08');
        await add(bank, 'Swiggy order', food, 45050, 'expense', '2025-03-21');
        await add(bank, 'Swiggy dinner', food, 80000, 'expense', '2026-11-05');
        await add(bank, 'Swiggy surprise', food, 150000, 'expense', '2026-11-06', private: 1);
        final split = await add(bank, 'Big Bazaar', shopping, 700000, 'expense', '2026-11-12');
        await add(bank, 'Big Bazaar (Split)', food, 400000, 'expense', '2026-11-12', parent: split);
        await add(bank, 'Big Bazaar (Split)', shopping, 300000, 'expense', '2026-11-12', parent: split);
        Future<Object?> asked({String? merchant, String? category, int? month, int? year}) async =>
            (await FinanceFactsLoader.load(db,
                today: today, merchant: merchant, category: category, month: month, year: year))['asked_about'];

        // March 2025 is long before the months sent.
        expect(await asked(merchant: 'swiggy', month: 3, year: 2025),
            {'merchant': 'swiggy', 'period': '2025-03', 'spending': 901.0, 'records': 2});
        expect(await asked(month: 3, year: 2025),
            {'period': '2025-03', 'income': 80000.0, 'spending': 901.0, 'records': 3});
        expect(await asked(merchant: 'swiggy', month: 11, year: 2026),
            {'merchant': 'swiggy', 'period': '2026-11', 'spending': 800.0, 'records': 1},
            reason: 'a record marked Private is never matched by its title');
        expect(await asked(category: 'food', month: 11, year: 2026),
            {'category': 'food', 'period': '2026-11', 'spending': 6300.0, 'records': 3},
            reason: 'the split part counts, and the private record counts in its category as in the month figures');
        expect(await asked(merchant: 'shopping', month: 11, year: 2026),
            {'category': 'shopping', 'period': '2026-11', 'spending': 3000.0, 'records': 1});
        expect(await asked(merchant: 'nykaa', month: 11, year: 2026),
            {'merchant': 'nykaa', 'period': '2026-11', 'spending': 0.0, 'records': 0},
            reason: 'a shop nothing matched is sent as no match, so the AI does not guess');
        expect(await asked(category: 'travel', month: 11, year: 2026), isNull,
            reason: 'a category the planner named may not be the user\'s own name for it; the months hold its total');
        expect(await asked(month: 11, year: 2026), isNull, reason: 'the months sent already hold November');

        // The chat passes on what its plan of the question names.
        Future<Object?> askedIn(String question) async => (await chatFacts(
                db, await RulePlanner(now: () => today).plan(question, ConversationMemory()),
                today: today))['asked_about'];
        expect(await askedIn('How much did I spend at Swiggy in November?'),
            {'merchant': 'swiggy', 'period': '2026-11', 'spending': 800.0, 'records': 1});
        expect(await askedIn('What was my income in March 2025?'),
            {'period': '2025-03', 'income': 80000.0, 'spending': 901.0, 'records': 3});
        // The second month of a comparison goes with it.
        const compare = 'Compare my Swiggy spending in October and November';
        final both = await chatFacts(db, await RulePlanner(now: () => today).plan(compare, ConversationMemory()),
            today: today, question: compare);
        expect([for (final g in (both['matching_records'] as Map)['groups'] as List) (g as Map)['by_month']['2026-11']],
            contains(800.0));
        expect(await askedIn('How much did I spend at Swiggy today?'),
            {'merchant': 'swiggy', 'period': '2026-12-24 to 2026-12-24', 'spending': 0.0, 'records': 0},
            reason: 'that day only, never the all-dates Swiggy total');

        // A range is one exact total, and "more or less" is worked out here, not by the AI.
        await add(bank, 'Swiggy lunch', food, 30000, 'expense', '2026-12-02');
        await add(bank, 'Swiggy late', food, 90000, 'expense', '2026-11-29');
        Future<Map> factsOf(String question) async => chatFacts(
            db, await RulePlanner(now: () => today).plan(question, ConversationMemory()),
            today: today, question: question);
        final since = (await factsOf('How much did I spend on Swiggy since November?'))['matching_records'] as Map;
        expect((since['period'], since['spending_in_all']), ('2026-11-01 to 2026-12-31', 2000.0));
        expect(since['spending_in_all_by_month'], {'2026-11': 1700.0, '2026-12': 300.0});
        final less = await factsOf('Did I spend more on Swiggy this month than last month?');
        // Only the shown currency differs here.
        String plain(Object? s) => (s as String).replaceAll(RegExp(r'[₹$]'), '');
        expect(plain((less['matching_records'] as Map)['spending_in_all_compared']),
            '300.00 this month so far, 500.00 less than the 800.00 in the same days of last month');
        Map thisMonth(Map facts) => (facts['summary'] as Map)['this_month'] as Map;
        expect(plain(((thisMonth(less)['same_days_last_month'] as Map)['spending_by_category'] as Map)['UAT_Food']),
            startsWith('300.00 this month so far, 6,000.00 less than the 6,300.00'));
        expect(thisMonth(await factsOf('How much did I spend on food last month?'))['same_days_last_month'], isNull,
            reason: 'last month alone is no comparison with this one');
        // 24 December 2026 is a Thursday: last week is 14 to 20 December.
        await add(bank, 'Swiggy week', food, 12000, 'expense', '2026-12-20');
        expect((await factsOf('How much did I spend last week?'))['asked_about'],
            {'period': '2026-12-14 to 2026-12-20', 'income': 0.0, 'spending': 120.0, 'records': 1});
        // The user's own category counts everything filed in it, whatever the titles, and nothing else.
        final kirana = await addCategory('Groceries', 'expense');
        await add(bank, 'UAT_Monthly basket', kirana, 40000, 'expense', '2026-11-03');
        await add(bank, 'Zepto', food, 7000, 'expense', '2026-11-04');
        final own = await factsOf('How much did I spend on groceries since November?');
        expect((own['matching_records'] as Map)['groups'], hasLength(1));
        expect(own['asked_about'], isNull, reason: 'one question, one total');
        expect(plain((own['matching_records'] as Map)['finished_total']),
            '400.00 spent, 1 record, 2026-11-01 to 2026-12-31, on all of Groceries (UAT_Monthly basket)');
      });

      test('no total in words for several categories, what is left out, some records only, or days not read', () async {
        final bank = await addAccount('UAT_Bank', 10000000);
        final ids = <String, int>{
          for (final c in ['Food & Dining', 'Shopping', 'Rent', 'Health', 'Pets']) c: await addCategory(c, 'expense'),
        };
        for (final (month, share) in [('2026-10', 50), ('2026-11', 75), ('2026-12', 100)]) {
          await add(bank, 'Swiggy', ids['Food & Dining']!, 4000 * share, 'expense', '$month-05');
          await add(bank, 'Ratna stores', ids['Food & Dining']!, 1200 * share, 'expense', '$month-06');
          await add(bank, 'Myntra', ids['Shopping']!, 2000 * share, 'expense', '$month-07');
          await add(bank, 'Apollo', ids['Health']!, 400 * share, 'expense', '$month-04');
          await add(bank, 'Dog food', ids['Pets']!, 40 * share, 'expense', '$month-04');
          await add(bank, 'UAT_House', ids['Rent']!, 1500000, 'expense', '$month-02');
        }
        await add(bank, 'UAT_House', ids['Rent']!, 1500000, 'expense', '2026-09-02');
        Future<(String?, String?)> said(List<String> chat) async {
          final memory = ConversationMemory();
          late Map<String, Object?> facts;
          for (final (i, question) in chat.indexed) {
            final plan = memory.mergeNewPlan(await RulePlanner(now: () => today).plan(question, memory), query: question);
            facts = await chatFacts(db, plan, today: today, question: question, earlier: chat.sublist(0, i));
          }
          final found = facts['matching_records'] as Map?;
          String? plain(Object? s) => (s as String?)?.replaceAll(RegExp(r'[₹$]'), '');
          return (plain(found?['finished_total'])?.split(' spent').first, plain(found?['spending_in_all_compared']));
        }

        for (final question in [
          'how much did I spend without rent this month', 'how much is left after rent this month',
          'food by upi this month', 'food payments above 2000 this month', 'food today vs yesterday', 'food on 5/12',
        ]) {
          expect(await said([question]), (null, null), reason: question);
        }
        for (final (question, total) in [
          ('how much on food this month', '5,200.00'), ('how much on dog food this month', '40.00'),
          ('food since 1st december', '5,200.00'), ('food expense previous month', '3,900.00'),
          ('health expenses last month', '300.00'), ('food from 1 to 5 november', '3,000.00'),
          ('did I spend more than 2000 on food this month', '5,200.00'),
        ]) {
          expect(await said([question]), (total, null), reason: question);
        }
        // One category for two things: fuel is only the fuel in it.
        final road = await addCategory('Transport & Fuel', 'expense');
        await add(bank, 'Petrol', road, 120000, 'expense', '2026-12-08');
        await add(bank, 'FASTag', road, 50000, 'expense', '2026-12-09');
        await add(bank, 'Metro ticket', road, 6000, 'expense', '2026-12-09');
        expect(await said(['how much on fuel this month']), ('1,200.00', null));
        expect(await said(['transport & fuel this month']), ('1,760.00', null));
        for (final question in ['compare food this month with october', 'compare food with october']) {
          expect(await said([question]),
              (null, '5,200.00 this month so far, 2,600.00 more than the 2,600.00 in the same days of 2026-10'), reason: question);
        }
        for (final question in ['compare food in october with last month', 'did I spend more on food in november than october']) {
          expect(await said([question]), (null, '3,900.00 in 2026-11, 1,300.00 more than the 2,600.00 in 2026-10'), reason: question);
        }
        // Two shops are set against each other by their own totals, not added up or compared by month.
        await add(bank, 'Zomato', ids['Food & Dining']!, 90000, 'expense', '2026-12-05');
        for (final (question, total) in [
          // 4,000 + 1,200 + 900 on food, 2,000 at Myntra, 400 at Apollo.
          ('how much on food and shopping this month', '8,100.00'), ('food and apollo this month', '6,500.00'),
          // All of December up to today: 15,000 + 6,100 + 2,000 + 400 + 40, and 1,760 on the road.
          ('how much did i spend this month', '25,300.00'), ('total expenses this month', '25,300.00'),
          ('how much did i spend yesterday', 'nothing recorded for this, 2026-12-23 to 2026-12-23'),
        ]) {
          expect(await said([question]), (total, null), reason: question);
        }
        for (final (question, answer) in [
          ('did I spend more on swiggy than zomato last month',
              '3,000.00 on swiggy, 3,000.00 more than the 0.00 on zomato, 2026-11'),
          ('compare swiggy and zomato', '9,000.00 on swiggy, 8,100.00 more than the 900.00 on zomato, all dates'),
          ('swiggy or zomato this month', '4,000.00 on swiggy, 3,100.00 more than the 900.00 on zomato, 2026-12'),
          ('is my shopping more than food this month',
              '2,000.00 on shopping, 4,100.00 less than the 6,100.00 on food & dining, 2026-12'),
          ('swiggy or biryani this month', null),
        ]) {
          expect(await said([question]), (null, answer), reason: question);
        }
        for (final question in [
          'swiggy or food this month', 'swiggy or zomato on 5/12',
          'food but not zomato this month', 'swiggy in the first two weeks of november', 'swiggy same month last year',
          'swiggy from october to last month', 'swiggy last week tuesday',
        ]) {
          expect(await said([question]), (null, null), reason: question);
        }
        expect(await said(['zomato 19 days back']), ('900.00', null));
        expect(await said(['swiggy last month', 'compare with october']),
            (null, '3,000.00 in 2026-11, 1,000.00 more than the 2,000.00 in 2026-10'));
        // A follow-up that steps back, or asks for the whole, is not the same total again.
        for (final next in ['and the month before?', 'and before that?', 'and total?']) {
          expect(await said(['swiggy last month', next]), (null, null), reason: next);
        }
        expect(await said(['swiggy last month', 'and in october?']), ('2,000.00', null));
        expect(await said(['shopping in october', 'compare with this month']),
            (null, '2,000.00 this month so far, 1,000.00 more than the 1,000.00 in the same days of 2026-10'));
      });

      test('the total said in words is of what was asked, over the days asked, or is not given', () async {
        final bank = await addAccount('UAT_Bank', 10000000);
        final ids = <String, int>{
          for (final c in ['Food', 'Fuel', 'Groceries', 'Bills', 'Other']) c: await addCategory(c, 'expense'),
        };
        for (final (title, category, rupees, date) in [
          ('Starbucks', 'Food', 900, '2026-11-07'), ('Swiggy', 'Food', 4000, '2026-11-05'), ('Swiggy', 'Food', 2000, '2026-10-05'),
          ('Starbucks', 'Food', 300, '2026-12-07'), ('Swiggy', 'Food', 2500, '2026-12-05'), ('Swiggy', 'Food', 3000, '2026-11-28'),
          ('Tank full', 'Fuel', 1200, '2026-12-08'), ('Swiggy', 'Food', 700, '2025-10-05'), ('Umbrella', 'Other', 350, '2026-12-09'),
          ('Blinkit', 'Groceries', 2000, '2026-11-05'), ('Blinkit', 'Groceries', 500, '2026-12-05'),
          ('BESCOM', 'Bills', 900, '2026-12-04'), ('Airtel', 'Bills', 500, '2026-12-04'),
        ]) {
          await add(bank, title, ids[category]!, rupees * 100, 'expense', date);
        }
        await add(bank, 'UAT_Hidden', ids['Groceries']!, 600000, 'expense', '2026-12-06', private: 1);
        final memory = ConversationMemory();
        Future<(String?, String?)> said(String question, {List<String> after = const []}) async {
          final plan = await RulePlanner(now: () => today).plan(question, memory);
          final facts = await chatFacts(db, after.isEmpty ? plan : memory.mergeNewPlan(plan, query: question),
              today: today, question: question, earlier: after);
          if (after.isEmpty) memory.shortMemory.lastPlan = plan;
          expect(jsonEncode(facts), isNot(contains('UAT_Hidden')));
          final found = facts['matching_records'] as Map?;
          expect(found?['groups'] == null || (found!['groups'] as List).isEmpty || facts['asked_about'] == null, isTrue, reason: question);
          String? plain(Object? s) => (s as String?)?.replaceAll(RegExp(r'[₹$]'), '');
          return (plain(found?['finished_total']), plain(found?['spending_in_all_compared']));
        }

        for (final (question, total, compared) in [
          // Coffee is not all of Food, and Fuel is the user's own category, not the planner's Transport.
          ('how much on coffee this month', '300.00 spent, 1 record, 2026-12, on Starbucks', null),
          ('how much on fuel this month', '1,200.00 spent, 1 record, 2026-12, on all of Fuel (Tank full)', null),
          ('food this month', '2,800.00 spent, 2 records, 2026-12, on all of Food (Swiggy, Starbucks)', null),
          ('electricity bills this month', '900.00 spent, 1 record, 2026-12, on BESCOM', null),
          ('any other spending this month', null, null),
          ('how much did I save this month', null, null),
          // A Private record counts in its category's total, unnamed, as in the month figures.
          ('groceries this month vs last month', null,
            '6,500.00 this month so far, 4,500.00 more than the 2,000.00 in the same days of last month'),
          // Last month is set against the one before it, unless it is what this month is set against.
          ('why did my swiggy spending increase last month', null, '7,000.00 in 2026-11, 5,000.00 more than the 2,000.00 in 2026-10'),
          ('did I spend more on swiggy than last month', null,
            '2,500.00 this month so far, 1,500.00 less than the 4,000.00 in the same days of last month'),
          ('did I spend more than 2000 on swiggy last month', '7,000.00 spent, 2 records, 2026-11, on Swiggy', null),
          ('compare swiggy in november and december', null,
            '2,500.00 this month so far, 1,500.00 less than the 4,000.00 in the same days of last month'),
          ('is swiggy this month more than the last 2 months', '9,000.00 spent, 3 records, 2026-10-01 to 2026-11-30, on Swiggy',
            '2,500.00 this month so far, 2,000.00 less than the 4,500.00 a month on average over 2026-10-01 to 2026-11-30'),
          // The days asked, and no total at all for days that were not read.
          ('swiggy this month till now', '2,500.00 spent, 1 record, 2026-12-01 to 2026-12-31, on Swiggy', null),
          ('swiggy in october last year', '700.00 spent, 1 record, 2025-10, on Swiggy', null),
          ('swiggy before october', null, null),
          ('swiggy in october and december', null, null),
        ]) {
          expect(await said(question), (total, compared), reason: question);
        }
        // A follow-up takes the period it names, not the one before it.
        await said('swiggy this month');
        expect((await said('and last week?', after: ['swiggy this month'])).$1, 'nothing recorded for this, 2026-12-14 to 2026-12-20');
        expect((await said('and last 2 months?', after: ['swiggy this month', 'and last week?'])).$1,
            '9,000.00 spent, 3 records, 2026-10-01 to 2026-11-30, on Swiggy');
        // One old record is not six months of habits: twelve orders in one month are more than one a week.
        await db.delete('transaction_log');
        await add(bank, 'UAT_Rent', ids['Other']!, 1900000, 'expense', '2026-01-02');
        for (var d = 10; d < 22; d++) {
          await add(bank, 'Swiggy', ids['Food']!, 50000, 'expense', '2026-11-$d');
        }
        final cuts = (await FinanceFactsLoader.load(db, today: today))['could_spend_less_on'] as List;
        expect((cuts.single as String).replaceAll(RegExp(r'[₹$]'), ''),
            startsWith('You spend about 6,000.00 a month on eating out, around 500.00 each time; one less a week'));
      });

      test('an offline answer rests on the full months that hold income or spending, not on the oldest row',
          () async {
        final food = await addCategory('UAT_Food', 'expense');
        final salary = await addCategory('UAT_Salary', 'income');
        final bank = await addAccount('UAT_Bank', 10000000);
        final cash = await addAccount('UAT_Cash', 0);
        expect(await chatFullMonths(db, today), 0);
        // One old row would read as 32 full months by its date alone.
        await add(bank, 'UAT_Old tea', food, 10000, 'expense', '2024-03-10');
        expect(await chatFullMonths(db, today), 0);
        await add(bank, 'UAT_Salary', salary, 5000000, 'income', '2026-10-01');
        await add(bank, 'UAT_Lunch', food, 20000, 'expense', '2026-11-05');
        await add(bank, 'UAT_Lunch', food, 20000, 'expense', '2026-12-05'); // this month is not full
        await db.insert('transaction_log', {
          'account_id': bank, 'category_id': food, 'title': 'UAT_To cash', 'amount': 200, 'amount_minor': 20000,
          'type': 'transfer', 'date': '2026-09-05', 'transfer_to_account_id': cash, 'created_at': '2026-09-05',
        });
        expect(await chatFullMonths(db, today), 2, reason: 'October and November');
        for (final m in ['01', '02', '03', '04', '05', '06', '07', '08', '09']) {
          await add(bank, 'UAT_Lunch', food, 20000, 'expense', '2026-$m-05');
        }
        expect(await chatFullMonths(db, today), FinanceFactsLoader.monthsBack,
            reason: 'only the months the AI averages, so both answers name the same count');
      });

      test('the spendable balance leaves out cards and investments, as the offline assistant does', () async {
        await addAccount('UAT_Axis', 30000000);
        await addAccount('UAT_Kotak', 5000000);
        await addAccount('UAT_Regalia', -2000000, type: 'Credit Card');
        await addAccount('UAT_Groww', 25000000, type: 'Investment');
        await addAccount('UAT_Old wallet', 900000, archived: 1);
        final s = (await FinanceFactsLoader.load(db, today: today))['summary'] as Map;
        expect(s['spendable_balance'], 350000.0);
        // A purchase is paid from what is left once the card is paid too.
        expect((s['credit_cards_owed'], s['left_after_bills_and_cards']), (20000.0, 330000.0));
        expect(s.containsKey('can_afford'), isFalse, reason: 'no price was asked about');
        // The phone works out the yes or no, so the AI cannot flip it.
        Future<Map> bought(int minor) async =>
            (await FinanceFactsLoader.load(db, today: today, purchaseMinor: minor))['summary'] as Map;
        final small = await bought(300000);
        expect((small['purchase'], small['left_after_purchase'], small['can_afford']), (3000.0, 327000.0, true));
        expect(small['purchase_sum'], '₹3,30,000.00 - ₹3,000.00 = ₹3,27,000.00');
        expect((await bought(34000000))['purchase_sum'], '₹3,30,000.00 - ₹3,40,000.00 = -₹10,000.00');
        final all = await bought(33000000);
        expect((all['left_after_purchase'], all['can_afford']), (0.0, false), reason: 'nothing left is not affordable');
        final plan = await RulePlanner(now: () => today).plan('Can I afford 5000?', ConversationMemory());
        final asked = await chatFacts(db, plan, today: today, question: 'Can I afford 5000?');
        expect(((asked['summary'] as Map)['purchase'], (asked['summary'] as Map)['can_afford']), (5000.0, true),
            reason: plan.responseType);
      });

      test('a month holding only a move between own accounts changes no average', () async {
        final food = await addCategory('UAT_Food', 'expense');
        final salary = await addCategory('UAT_Salary', 'income');
        final bank = await addAccount('UAT_Bank', 10000000);
        final cash = await addAccount('UAT_Cash', 0);
        for (final m in ['09', '10', '11', '12']) {
          await add(bank, 'UAT_Salary', salary, 9000000, 'income', '2026-$m-01');
          await add(bank, 'UAT_Food', food, 3000000, 'expense', '2026-$m-10');
        }
        Future<Map> summary() async => (await FinanceFactsLoader.load(db, today: DateTime(2027, 2, 10)))['summary'] as Map;
        Object? figures(Map s) => (s['months_averaged'], s['average_monthly_income'], s['average_monthly_spending']);
        final empty = figures(await summary());
        await db.insert('transaction_log', {
          'account_id': bank, 'category_id': food, 'title': 'UAT_To cash', 'amount': 1000, 'amount_minor': 100000,
          'type': 'transfer', 'date': '2027-01-15', 'transfer_to_account_id': cash, 'created_at': '2027-01-15',
        });
        expect(empty, (4, 90000.0, 30000.0));
        expect(figures(await summary()), empty);
      });

      test('each recurring rule carries its next due day; a rule on an archived account is left out', () async {
        final bills = await addCategory('UAT_Bills', 'expense');
        final bank = await addAccount('UAT_Bank', 10000000);
        final old = await addAccount('UAT_Old wallet', 100000, archived: 1);
        final paused = await addAccount('UAT_Paused', 100000, resume: '2026-12-28');
        await add(bank, 'UAT_House rent', bills, 2000000, 'expense', '2025-01-03', recurrence: 'monthly');
        await add(bank, 'UAT_Gym', bills, 50000, 'expense', '2026-12-01', recurrence: 'weekly');
        await add(old, 'UAT_Yoga', bills, 200000, 'expense', '2026-01-02', recurrence: 'monthly');
        await add(paused, 'UAT_Milk', bills, 6000, 'expense', '2026-12-01', recurrence: 'daily');

        final facts = await FinanceFactsLoader.load(db, today: today);
        final rules = {for (final r in (facts['recurring'] as List).cast<Map>()) r['title']: r['next_due']};
        // 3 January 2027 is a Sunday; the gym repeats on Tuesdays; milk resumes after the 28th.
        expect(rules, {'UAT_Gym': '2026-12-29', 'UAT_House rent': '2027-01-04', 'UAT_Milk': '2026-12-29'});
        final s = facts['summary'] as Map;
        expect(s['recurring_bills_per_month'], 23991.66, reason: 'rent 20,000 + gym 2,166.66 + milk 1,825, not the archived yoga');
        expect(s['bills_still_due_this_month'], 500.0 + 3 * 60.0, reason: 'gym on the 29th, milk on the 29th to 31st');
      });

      test('debts carry months and interest left, a linked debt names its account, goals their pace', () async {
        final food = await addCategory('UAT_Food', 'expense');
        final salary = await addCategory('UAT_Salary', 'income');
        final bank = await addAccount('UAT_Bank', 50000000);
        final card = await addAccount('UAT_Card', -6000000, type: 'Credit Card');
        await add(bank, 'UAT_Salary', salary, 8500000, 'income', '2026-08-01');
        Future<void> debt(String name, int balanceMinor, int paymentMinor, double rate, {int? linked}) =>
            db.insert('debt_loan', {
              'name': name, 'type': 'loan', 'balance': balanceMinor / 100, 'balance_minor': balanceMinor,
              'original_amount': 90000, 'original_amount_minor': 9000000, 'interest_rate': rate,
              'monthly_payment': paymentMinor / 100, 'monthly_payment_minor': paymentMinor,
              'start_date': '2026-01-01', 'created_at': '2026-01-01', 'linked_account_id': linked,
            });
        await debt('UAT_Home loan', 180000000, 2500000, 8.5);
        // The tracker says 50,000, but the card it is linked to owes 60,000.
        await debt('UAT_Card debt', 5000000, 500000, 36, linked: card);
        await debt('UAT_Family loan', 2000000, 0, 0);
        final car = await db.insert('savings_goal', {
          'name': 'UAT_Car', 'target_amount': 800000, 'target_amount_minor': 80000000, 'current_amount': 160000,
          'current_amount_minor': 16000000, 'target_date': '2028-06-30', 'color': '0', 'icon': 'x', 'created_at': '2026-01-01',
        });
        for (final m in ['09', '10', '11', '12']) {
          await add(bank, 'Savings: UAT_Car', food, 600000, 'expense', '2026-$m-05', kind: 'goal_contribution', owner: car);
        }
        await add(bank, 'Withdrawal: UAT_Car', salary, 300000, 'income', '2026-10-20', kind: 'goal_withdrawal', owner: car);

        final facts = await FinanceFactsLoader.load(db, today: today);
        final debts = {for (final d in (facts['debts'] as List).cast<Map>()) d['name']: d};
        expect((debts['UAT_Home loan']!['months_to_pay_off'], debts['UAT_Home loan']!['interest_left']), (102, 726617.2));
        expect(debts['UAT_Card debt'], {
          'name': 'UAT_Card debt', 'type': 'loan', 'balance_is_account': 'UAT_Card',
          'interest_rate_percent_per_year': 36.0, 'monthly_payment': 5000.0,
          'months_to_pay_off': 16, 'interest_left': 15497.98,
        }, reason: "worked out on the card's 60,000, not the tracker's 50,000");
        expect(debts['UAT_Family loan']!.containsKey('months_to_pay_off'), isFalse, reason: 'no monthly payment');
        // Sep–Nov: 6,000 × 3 − 3,000 = 15,000, so 5,000 a month; 6,40,000 left takes 128 months.
        final goal = (facts['goals'] as List).single as Map;
        expect((goal['saved_per_month_recently'], goal['months_to_target_at_that_pace']), (5000.0, 128));
      });

      test('a linked loan whose account owes nothing is paid off, and the overall cap counts all budget spending', () async {
        final food = await addCategory('UAT_Food', 'expense');
        final rent = await addCategory('UAT_Rent', 'expense');
        final cap = await db.insert('category',
            {'name': 'Total Budget', 'icon': 'x', 'color': '000000', 'type': 'expense', 'is_system': 1});
        final bank = await addAccount('UAT_Bank', 50000000);
        final loanAccount = await addAccount('UAT_Car loan account', 0, type: 'Credit Card');
        await db.insert('debt_loan', {
          'name': 'UAT_Car loan', 'type': 'loan', 'balance': 50000, 'balance_minor': 5000000,
          'original_amount': 90000, 'original_amount_minor': 9000000, 'interest_rate': 9.5,
          'monthly_payment': 10000, 'monthly_payment_minor': 1000000,
          'start_date': '2026-01-01', 'created_at': '2026-01-01', 'linked_account_id': loanAccount,
        });
        await add(bank, 'UAT_Lunch', food, 3000000, 'expense', '2026-12-05');
        await add(bank, 'UAT_Flat', rent, 4000000, 'expense', '2026-12-06');
        for (final (category, limit) in [(cap, 5000000), (food, 2000000)]) {
          await db.insert('budget', {'category_id': category, 'month': '2026-12', 'limit_amount': limit / 100, 'limit_amount_minor': limit});
        }

        final facts = await FinanceFactsLoader.load(db, today: today);
        // The tracker still says 50,000, but the account it is paid into is cleared, as the Debts page shows.
        expect((facts['debts'] as List).single, {'name': 'UAT_Car loan', 'type': 'loan', 'status': 'paid off'});
        final s = facts['summary'] as Map;
        expect((s['debt_payments_per_month'], s['debt_payments_not_in_spending_per_month']), (0.0, 0.0));
        final budgets = {for (final b in (facts['budgets_this_month'] as List).cast<Map>()) b['category']: b['spent']};
        expect(budgets, {'Total Budget': 70000.0, 'UAT_Food': 30000.0},
            reason: 'the overall cap is set against all budget spending, as on the Budgets page');
      });

      test('splits count once, internal moves are left out, and private titles and notes never go', () async {
        Future<int> cat(String n, String t) =>
            db.insert('category', {'name': n, 'icon': 'x', 'color': '000000', 'type': t});
        final food = await cat('UAT_Food', 'expense');
        final salary = await cat('UAT_Salary', 'income');
        final rent = await cat('UAT_Rent', 'expense');
        Future<int> acct(String n, int minor, {String type = 'Bank'}) => db.insert('account', {
              'name': n, 'type': type, 'balance': minor / 100, 'balance_minor': minor,
              'initial_balance': minor / 100, 'initial_balance_minor': minor,
              'icon': 'x', 'color': '#000000', 'is_shared': 0, 'created_at': '2026-01-01',
            });
        final bank = await acct('UAT_Bank', 10000000);
        final cash = await acct('UAT_Cash', 500000);
        // The account the home loan is paid into: it still owes 10,000.
        final loanAccount = await acct('UAT_Home loan account', -1000000, type: 'Credit Card');
        Future<int> tx(String title, int category, int minor, String type, String date,
                {String? note, int private = 0, int? parent, int? to, String recurrence = 'none'}) =>
            db.insert('transaction_log', {
              'account_id': bank, 'category_id': category, 'title': title, 'amount': minor / 100,
              'amount_minor': minor, 'type': type, 'date': date, 'note': note, 'is_private': private,
              'parent_id': parent, 'transfer_to_account_id': to, 'recurrence': recurrence, 'created_at': date,
            });
        await tx('Salary', salary, 8000000, 'income', '2026-10-01T09:00:00');
        await tx('House rent', rent, 2000000, 'expense', '2026-10-05T09:00:00', recurrence: 'monthly');
        await tx('Lunch', food, 500000, 'expense', '2026-10-10T09:00:00');
        await tx('Salary', salary, 8000000, 'income', '2026-11-01T09:00:00');
        await tx('House rent', rent, 2000000, 'expense', '2026-11-05T09:00:00');
        final split = await tx('Big shop', food, 700000, 'expense', '2026-11-12T09:00:00');
        await tx('Big shop', food, 400000, 'expense', '2026-11-12T09:00:00', parent: split);
        await tx('Big shop', rent, 300000, 'expense', '2026-11-12T09:00:00', parent: split);
        await tx('To cash', food, 1000000, 'transfer', '2026-11-15T09:00:00', to: cash);
        await tx('Card bill', food, 900000, 'expense', '2026-11-20T09:00:00', to: cash);
        await tx('Salary', salary, 8000000, 'income', '2026-12-01T09:00:00');
        await tx('Secret gift', food, 150000, 'expense', '2026-12-20T09:00:00', note: 'for someone', private: 1);
        await tx('Dinner', food, 200000, 'expense', '2026-12-22T09:00:00', note: 'UAT_NOTE_TEXT');
        await db.insert('savings_goal', {
          'name': 'Bike', 'target_amount': 120000, 'target_amount_minor': 12000000, 'current_amount': 20000,
          'current_amount_minor': 2000000, 'target_date': '2027-10-24', 'color': '0', 'icon': 'x', 'created_at': '2026-01-01',
        });
        await db.insert('budget', {'category_id': food, 'month': '2026-12', 'limit_amount': 5000, 'limit_amount_minor': 500000});
        Future<void> debt(String name, int balanceMinor, int paymentMinor, {int? linked}) => db.insert('debt_loan', {
              'name': name, 'type': 'loan', 'balance': balanceMinor / 100, 'balance_minor': balanceMinor,
              'original_amount': 90000, 'original_amount_minor': 9000000, 'interest_rate': 9.5,
              'monthly_payment': paymentMinor / 100, 'monthly_payment_minor': paymentMinor,
              'start_date': '2026-01-01', 'created_at': '2026-01-01', 'linked_account_id': linked,
            });
        await debt('Car loan', 5000000, 500000);
        // Paid through its linked account: a transfer, so not in spending.
        await debt('Home loan', 1000000, 200000, linked: loanAccount);
        await debt('Old phone', 0, 300000);

        final facts = await FinanceFactsLoader.load(db, today: today);
        final s = facts['summary'] as Map;
        final nov = (facts['months'] as List).firstWhere((m) => m['month'] == '2026-11') as Map;
        final all = jsonEncode(facts);

        expect(s['full_months_of_records'], 2);
        expect(nov['spending'], 27000.0, reason: 'the split once; the transfer and card bill are internal');
        expect(nov['spending_by_category'], {'UAT_Rent': 23000.0, 'UAT_Food': 4000.0});
        expect((s['average_monthly_income'], s['average_monthly_spending']), (80000.0, 26000.0));
        expect((s['debt_payments_per_month'], s['debt_payments_not_in_spending_per_month']), (7000.0, 2000.0),
            reason: 'a paid-off debt asks for nothing; the linked loan is paid by transfer');
        expect((s['income_needed_to_cover_spending'], s['income_needed_to_cover_spending_and_goals']), (28000.0, 38000.0));
        expect((s['average_monthly_surplus'], s['average_left_after_loan_payments']), (54000.0, 52000.0),
            reason: 'the linked loan is paid out of the surplus');
        expect(s['spendable_balance'], 105000.0, reason: 'UAT_Bank and UAT_Cash');
        expect(s['credit_cards_owed'], 0.0, reason: 'the card account the home loan is paid into is that loan');
        expect((s['goal_saving_needed_per_month'], s['recurring_bills_per_month']), (10000.0, 20000.0));
        expect((s['this_month'] as Map)['spending_so_far'], 3500.0, reason: 'a private record still counts');
        expect(all, isNot(contains('Secret gift')));
        final secret = (facts['recent_records'] as List).cast<Map>().singleWhere((r) => r['title'] == 'Private record');
        expect(secret.keys.toSet(), {'title', 'type', 'amount'}, reason: 'a private record goes as its amount only');
        final shop = (facts['recent_records'] as List).cast<Map>().singleWhere((r) => r['title'] == 'Big shop');
        expect((shop['amount'], shop['category']), (7000.0, 'Split: UAT_Food, UAT_Rent'),
            reason: 'a split is one record, under the categories its parts went to');
        expect(all, isNot(contains('UAT_NOTE_TEXT')));
        expect(all, isNot(contains('for someone')));
        expect(facts['net_worth'], 105000.0,
            reason: '₹1,05,000 in bank and cash; the loan paid into a card account, the goal and the other loan are left out');
      });
    });
  });

  group('confidence is worked out on the phone', () {
    final facts = {
      'summary': {'average_monthly_spending': 65000.0, 'average_monthly_surplus': 16000.0},
    };

    test('months of records set the ceiling; figures in the facts, or a sum of two, are checked', () {
      expect(AnswerConfidence.rate(fullMonths: 2, answer: 'About **₹65,000** a month.', facts: facts).line,
          'Confidence: Medium (72%) · based on 2 full months of records');
      expect(AnswerConfidence.rate(fullMonths: 6, answer: '₹65,000 + ₹16,000 = ₹81,000', facts: facts).percent, 92);
    });

    test("a figure not in the records lowers it below High, and the AI's own rating can only lower it", () {
      final c = AnswerConfidence.rate(fullMonths: 6, answer: 'Aim for ₹1,23,457.', facts: facts);
      expect((c.percent, c.label, c.reason.contains("AI's own estimate")), (79, 'Medium', true));
      expect(AnswerConfidence.rate(fullMonths: 6, answer: 'ok', facts: facts, aiRating: 50).label, 'Low');
      expect(AnswerConfidence.rate(fullMonths: 6, answer: 'ok', facts: facts, aiRating: 99).percent, 92);
      // An amount in a title the user typed is not a figure from the records; one in the app's own sentence is.
      const chit = {
        'currency': 'INR',
        'matching_records': {
          'finished_total': '₹30,000.00 spent, 6 records, 2026, on Chit fund Rs 1,00,000',
          'groups': [{'title': 'Chit fund Rs 1,00,000', 'total': 30000.0}],
        },
      };
      int rated(String answer) => AnswerConfidence.rate(fullMonths: 6, answer: answer, facts: chit).percent;
      expect((rated('You put ₹30,000 in it.'), rated('You put ₹1,00,000 in it.')), (92, 79));
    });

    test('lakh, k and rupees are read; a sum counts when the answer shows it or its parts sit together; '
        'no averaged month is never High', () {
      String rated(String answer, [Object? other]) =>
          AnswerConfidence.rate(fullMonths: 6, answer: answer, facts: other ?? facts).line;
      for (final made in ['You need about ₹1.2 lakh a month.', 'Save ₹95k by June.', 'Keep 95,000 rupees aside.',
          'Aim for Rs.1,23,457 a month.', 'Aim for INR1,23,457.']) {
        expect(rated(made), endsWith("1 figure is the AI's own estimate"), reason: made);
      }
      // Two figures side by side in the facts: 65,000 + 16,000, target − saved, December − November.
      final more = {
        ...facts,
        'goals': [{'name': 'UAT_Car', 'target': 100000.0, 'saved': 60000.0}],
        'months': [{'month': '2026-11', 'spending': 30000.0}, {'month': '2026-12', 'spending': 33200.0}],
      };
      for (final derived in ['Aim for ₹81,000.', 'You still need ₹40,000 for the Car goal.',
          'Spending rose by ₹3,200 from November to December.']) {
        expect(rated(derived, more), startsWith('Confidence: High (92%)'), reason: derived);
      }
      expect(rated('Two of your latest records come to ₹1,700.', {
        ...facts,
        'recent_records': [{'amount': 1200.0}, {'amount': 500.0}],
      }), endsWith('estimate'), reason: 'two of the latest records are not a figure the phone worked out');
      // Nor are two habits, or two groups of matching records; what the phone added up is.
      final found = {
        ...facts,
        'usual_spending': [{'total': 1234.0}, {'total': 2345.0}],
        'matching_records': {
          'spending_in_all': 7912.0,
          'groups': [{'total': 1234.0}, {'total': 2345.0}, {'total': 3456.0}, {'total': 877.0}],
        },
      };
      expect(rated('Two of them come to ₹3,579.', found), endsWith('estimate'));
      expect(rated('You spent ₹7,912 in all.', found), startsWith('Confidence: High (92%)'));
      // A sum of any length is checked when the answer writes it out, and only when it is right.
      expect(rated('₹1,234 for Swiggy + **₹2,345** + ₹3,456 = **₹7,035**.', found), startsWith('Confidence: High (92%)'));
      for (final made in ['₹1,234 + ₹2,345 + ₹3,456 = ₹7,135.', '₹1,234, ₹2,345 and ₹3,456. In all ₹7,035.']) {
        expect(rated(made, found), endsWith("1 figure is the AI's own estimate"), reason: made);
      }
      expect(rated('₹1,234 + ₹2,345 + ₹9,999 = ₹13,578.', found), endsWith("2 figures are the AI's own estimate"),
          reason: 'a sum with an invented part proves nothing');
      expect(rated('About KD 950 a month.', {'currency': 'KWD', ...facts}), endsWith('estimate'),
          reason: "the facts' own currency symbol is read");
      expect(rated('About ₹0.65 lakh a month.'), startsWith('Confidence: High (92%)'));
      expect(rated('Spending is Rs.65,000 a month.'), startsWith('Confidence: High (92%)'));
      expect(rated('Spent ₹65,000,₹1,23,457 in all.'), endsWith("1 figure is the AI's own estimate"),
          reason: 'a currency mark straight after a comma still starts a figure');
      expect(rated('Spending ₹65,000 less ₹16,000 kept is ₹49,000.'), startsWith('Confidence: High (92%)'));
      expect(rated('The card owes ₹60,000.', {'accounts': [{'balance': -60000.0}]}), startsWith('Confidence: High (92%)'),
          reason: 'an amount owed is written without its minus');
      expect(
          AnswerConfidence.rate(fullMonths: 24, answer: 'About ₹65,000 a month.', facts: {
            'summary': {'months_averaged': 0, 'average_monthly_spending': 65000.0},
          }).line,
          'Confidence: Medium (55%) · less than one full month of records');
      expect(
          AnswerConfidence.rate(fullMonths: 24, answer: 'About ₹65,000 a month.', facts: {
            'summary': {'months_averaged': 2, 'average_monthly_spending': 65000.0},
          }).line,
          'Confidence: Medium (72%) · based on 2 full months of records',
          reason: 'only the months averaged stand behind the figures');
    });

    test('an offline answer that fell back to the overview says so', () {
      expect(AnswerConfidence.rate(fullMonths: 4, unmatchedQuestion: true).line,
          startsWith('Confidence: Low (40%) · I could not match this question exactly'));
    });
  });

  group('the answer request', () {
    test('holds the accountant instruction, the date, the figures, recent chat and the question; never the key',
        () async {
      final seen = <http.Request>[];
      final client = AiClient(
        const AiConnection(providerId: 'gemini', apiKey: 'test-key-not-real', model: 'gemini-2.5-flash',
            baseUrl: 'https://generativelanguage.googleapis.com/v1beta/openai'),
        httpClient: MockClient((r) async {
          seen.add(r);
          return http.Response.bytes(
              utf8.encode(jsonEncode({
                'choices': [
                  {'message': {'content': '{"answer":"You need **₹65,000** a month.","confidence":88}'}}
                ]
              })),
              200);
        }),
      );
      final answer = await AiAssistant(client, now: () => today).answer(
          'how much should i earn to meet my expenses', {'net_worth': 19251.95},
          // The suggestions after an earlier answer are not sent back, or the AI repeats them.
          recent: [(question: 'my balance?', answer: 'Net worth ₹19,251.95\n\nWatch your grocery spending.')]);
      final body = jsonDecode(seen.single.body) as Map<String, dynamic>;
      final messages = body['messages'] as List;
      expect((answer.text, answer.rating), ('You need **₹65,000** a month.', 88));
      // Besides the words, only how to reply: whole, with little reasoning.
      expect(body.keys.toSet(), {'model', 'messages', 'stream', 'reasoning_effort'});
      expect((body['stream'], body['reasoning_effort']), (false, 'low'));
      expect(messages[0]['content'], AiAssistant.accountantInstruction);
      expect(
          messages[1]['content'],
          'Today is 2026-12-24.\nMy records (JSON): {"net_worth":19251.95}\n'
          'Earlier in this chat:\nQ: my balance?\nA: Net worth ₹19,251.95\n'
          'Question: how much should i earn to meet my expenses');
      expect(seen.single.body, isNot(contains('test-key-not-real')));
    });

    test('of a long chat only the last eight exchanges are sent, each by its direct answer', () async {
      late String sent;
      final client = AiClient(
        const AiConnection(providerId: 'gemini', apiKey: 'test-key-not-real', model: 'gemini-2.5-flash',
            baseUrl: 'https://generativelanguage.googleapis.com/v1beta/openai'),
        httpClient: MockClient((r) async {
          sent = r.body;
          return http.Response(jsonEncode({'choices': [{'message': {'content': 'Fine.\nCONFIDENCE: 80'}}]}), 200);
        }),
      );
      await AiAssistant(client, now: () => today).answer('and now?', const {}, recent: [
        for (var i = 1; i <= 10; i++) (question: 'uat question $i.', answer: 'uat answer $i.\n\nuat tip $i.'),
      ]);
      expect([for (var i = 1; i <= 10; i++) if (sent.contains('uat question $i.')) i], [3, 4, 5, 6, 7, 8, 9, 10]);
      expect(sent, allOf(contains('uat answer 10.'), isNot(contains('uat tip'))));
    });

    test('an amount that is not in the records is asked for again without the old answers, then never shown', () async {
      final sent = <String>[];
      Future<({String text, List<String> shown})> ask(Map<String, Object?> facts, List<String> replies,
          {String question = 'snacks last month?'}) async {
        sent.clear();
        final shown = <String>[];
        final client = AiClient(
          const AiConnection(providerId: 'gemini', apiKey: 'test-key-not-real', model: 'gemini-2.5-flash',
              baseUrl: 'https://generativelanguage.googleapis.com/v1beta/openai'),
          httpClient: MockClient((r) async {
            sent.add((jsonDecode(r.body)['messages'] as List).last['content'] as String);
            return http.Response.bytes(utf8.encode(jsonEncode({
              'choices': [{'message': {'content': '${replies[sent.length - 1]}\nCONFIDENCE: 90'}}],
            })), 200);
          }),
        );
        final a = await AiAssistant(client, now: () => today).answer(question, facts,
            recent: [(question: 'petrol or snacks?', answer: 'Snacks were ₹812.35.')], onText: shown.add);
        return (text: a.text, shown: shown);
      }

      const total = '₹11,900.50 spent, 8 records, 2026-11, on Juice';
      const known = {'currency': 'INR', 'matching_records': {'finished_total': total}, 'months': [{'spending': 812.0}]};
      // Copied from the earlier answer, and within 1% of another figure, so once taken as found in the records.
      var a = await ask(known, ['You spent ₹812.35 on snacks.', 'You spent ₹11,900.50 on snacks.']);
      expect((a.text, sent.length), ('You spent ₹11,900.50 on snacks.', 2));
      expect(a.shown, contains(''), reason: 'the made-up amount leaves the screen');
      expect(sent.first, contains('812.35'));
      expect(sent.last, allOf(contains('Q: petrol or snacks?'), isNot(contains('812.35'))));
      a = await ask(known, ['₹812.35.', '₹812.35.']);
      expect(a.text, 'From your records: $total.');
      // An amount that is in the records, but of something else: a habit over many months is not last month.
      const habit = {...known, 'usual_spending': [{'title': 'Juice', 'total': 2450.75}]};
      a = await ask(habit, ['You spent ₹2,450.75 on snacks.', 'You spent ₹11,900.50, against ₹2,450.75 on juice.']);
      expect((a.text, sent.length), ('You spent ₹11,900.50, against ₹2,450.75 on juice.', 2));
      expect((await ask(habit, ['Usually ₹2,450.75.'], question: 'my usual snacks?')).text, 'Usually ₹2,450.75.');
      // For a purchase, a budget or advice, the records found beside it are not the answer.
      for (final other in ['Can I afford snacks for 5000?', 'how much of my snacks budget is left?', 'should I cut snacks?']) {
        a = await ask({...habit, 'summary': {'left': 1234.5}}, ['Yes, leaving ₹1,234.50.'], question: other);
        expect((a.text, sent.length), ('Yes, leaving ₹1,234.50.', 1), reason: other);
      }
      // Right the first time: asked once. So is a rounded amount, and one the question holds.
      for (final right in ['You spent ₹11,900.50.', 'You spent about ₹11,900.', 'That is more than ₹5,000.75.']) {
        expect((await ask(known, [right], question: 'snacks above 5000.75?')).text, right);
      }
      // Nothing recorded, or no total: no amount at all may be made up.
      a = await ask(const {'matching_records': {'finished_total': 'nothing recorded for this, 2026-12-26'}},
          ['You spent ₹500 on fuel.', 'You spent ₹500 on fuel.']);
      expect(a.text, 'From your records: nothing recorded for this, 2026-12-26.');
      const none = {
        'no_total': FinanceFacts.noTotal,
        'months': [{'spending': 4500.0}],
        'matching_records': {'groups': [{'title': 'Petrol', 'total': 700.0}]},
      };
      a = await ask(none, ['₹4,500 on food.', '₹4,500 on food.']);
      expect(a.text, FinanceFacts.noTotal);
      expect(sent, isEmpty, reason: 'the app answers: a light model said that nothing was recorded');
      expect(AnswerConfidence.rate(fullMonths: 6, answer: a.text, facts: none).line,
          startsWith('Confidence: Low (50%) · no checked total for this question'));
      // Advice may hold a target of the AI's own; the confidence line says so.
      a = await ask(const {'summary': {'average_monthly_spending': 65000.0}}, ['Aim for ₹4,321.50.']);
      expect((a.text, sent.length), ('Aim for ₹4,321.50.', 1));
    });

    test('a right answer is kept and a wrong total caught, whatever the question asks', () {
      const facts = {
        'currency': 'INR',
        'recurring': [{'title': 'Rent', 'amount': 15000.0}],
        'goals': [{'name': 'Goa trip', 'saved': 20000.0, 'target': 50000.0}],
        'budgets_this_month': [{'category': 'Food', 'limit': 10000.0, 'spent': 8500.0}],
        'matching_records': {
          'finished_total': '₹8,500.00 spent, 5 records, 2026-11, on all of Food (Swiggy, Blinkit)',
          'groups': [{'title': 'Swiggy', 'total': 6000.0}, {'title': 'Blinkit', 'total': 2500.0}],
        },
      };
      for (final (question, answer, wrong) in [
        ('food last month', 'You spent ₹8,500.00, most of it ₹6,000.00 on Swiggy.', false),
        ('food last month', 'You spent about ₹8,500.', false),
        ('food last month', 'You spent ₹9,700, most of it ₹6,000 on Swiggy.', true),
        ('food last month', 'You spent ₹6,000.00 on food.', true),
        ('food last month', 'You did not record any food spending.', true),
        ('food last month', 'You spent ₹0 on food.', true),
        ('food last month', 'You spent 7,340.50 on food.', true),
        ('how much do i spend on food', 'You spent ₹31,234.56.', true),
        ('how much did i spend per order on food', '₹8,500.00 / 6 orders = ₹1,416.67', false),
        ('how much did i spend per order on food', '₹8,500.00 / 6 orders = ₹1,816.67', true),
        ('how much is my rent', 'Your rent is ₹15,000.00 a month.', false),
        ('when is my rent due this month', '₹15,000.00 is due on 28 December.', false),
        ('how is my goa trip fund doing', 'You saved ₹20,000.00 of ₹50,000.00.', false),
        ('how to spend less on swiggy', 'One order less saves ₹545.45.', false),
        ('am i overspending on food this month', 'You have ₹1,500.00 left of ₹10,000.00.', false),
      ]) {
        expect(AnswerConfidence.madeUp(answer, facts, question), wrong, reason: '$question: $answer');
      }
      for (final (question, asks) in [
        ('how much did i spend this month', true), ('my swiggy spend this month', true), ('what did i pay for rent last month', true),
        ('how much i paid for car loan emi', true), ('can i know my food total for november', true), ('food last month', true),
        ('rent amount', false), ('netflix price', false), ('next rent date', false), ('goa trip progress', false),
        ('how much cash do i have', false), ('how much more can i spend', false), ('bills next month', false),
        ('highest swiggy order this month', false),
      ]) {
        expect(AnswerConfidence.asksSpending(question), asks, reason: question);
      }
      for (final next in ['and when is rent due?', 'and my budget?', 'and how much did i earn?', 'how about my car loan']) {
        expect(AnswerConfidence.asksSpending(next, before: 'food last month'), isFalse, reason: next);
      }
      expect(AnswerConfidence.madeUp('₹1,500.00 left of ₹10,000.00.', facts, 'and food?', before: 'how is my shopping budget'), isFalse);
      expect(AnswerConfidence.madeUp('₹15,000.00.', facts, 'and food?', before: 'shopping last month'), isTrue);
      const nothing = {
        'matching_records': {'finished_total': 'nothing recorded for this, 2026-12'},
        'months': [{'spending': 1200.0}],
      };
      expect(AnswerConfidence.madeUp('No petrol is recorded. Last month it was ₹1,200.00.', nothing, 'petrol this month'), isFalse);
      expect(AnswerConfidence.madeUp('You spent ₹1,200.00.', nothing, 'petrol this month'), isTrue);
    });

    test('the instruction says what each easily misread figure means', () {
      for (final key in [
        'recent_records_from', 'asked_about', 'same_days_last_month', 'spending_so_far', 'spending_in_month',
        'months_averaged', 'average_left_after_loan_payments', 'balance_is_account', 'spendable_balance',
        'bills_still_due_this_month', 'next_due', 'credit_cards_owed', 'left_after_bills_and_cards',
        'can_afford', 'purchase_sum', 'summary.purchase', 'matching_records', 'usual_spending', 'by_month_from',
        'spending_in_all_by_month', AnswerConfidence.nothingRecorded,
      ]) {
        expect(AiAssistant.accountantInstruction, contains(key), reason: key);
      }
    });

    test('sharing is on unless the user turns it off, and the choice is kept', () {
      final c = AiConnection.fromJson(
          jsonEncode({'provider': 'gemini', 'key': 'k', 'model': 'm', 'base': 'https://example.com'}))!;
      expect(c.shareFigures, isTrue);
      expect(AiConnection.fromJson(c.withSharing(false).toJson())!.shareFigures, isFalse);
    });
  });
}
