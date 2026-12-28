import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/core/ai/finance_facts_loader.dart';
import 'package:money_manager/core/ai/record_index.dart';
import 'package:money_manager/core/database/database.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// The search by meaning over the user's own records. Disposable INR rows; "today" is 24 December 2026;
/// every expected figure was added up by hand in rupees.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final today = DateTime(2026, 12, 24);
  late Directory dir;
  late Database db;
  late int bank;
  final categories = <String, int>{};

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('record_index_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => dir.path,
    );
    db = await AppDatabase.instance.database;
    categories.clear();
    bank = await db.insert('account', {
      'name': 'UAT_Bank', 'type': 'Bank', 'balance': 100000, 'balance_minor': 10000000, 'initial_balance': 100000,
      'initial_balance_minor': 10000000, 'icon': 'x', 'color': '#000000', 'is_shared': 0, 'created_at': '2026-01-01',
    });
  });

  tearDown(() async {
    await AppDatabase.instance.close();
    await dir.delete(recursive: true);
  });

  Future<int> category(String name) async => categories[name] ??=
      await db.insert('category', {'name': name, 'icon': 'x', 'color': '000000', 'type': 'both'});
  Future<int> add(String title, String cat, int minor, String date,
          {String type = 'expense', int private = 0, int? parent, int? to, String? note, String tags = ''}) async =>
      db.insert('transaction_log', {
        'account_id': bank, 'category_id': await category(cat), 'title': title, 'amount': minor / 100,
        'amount_minor': minor, 'type': type, 'date': date, 'is_private': private, 'parent_id': parent,
        'transfer_to_account_id': to, 'note': note, 'tags': tags, 'created_at': date,
      });

  /// The titles in the index, without version and category.
  Future<List<String>> indexed() async =>
      [for (final r in await db.query('record_vector', orderBy: 'text')) (r['text'] as String).split('\n')[1]];
  Future<Map<String, Object?>?> matching(String question,
          {int? month, int? year, int? other, List<String> earlier = const [],
          ({DateTime from, DateTime until})? days}) async =>
      (await FinanceFactsLoader.load(db,
          today: today, question: question, earlier: earlier, month: month, year: year, otherMonth: other, otherYear: year,
          days: days))['matching_records']
          as Map<String, Object?>?;
  List<Map<String, Object?>> groups(Map<String, Object?>? facts) =>
      (facts!['groups'] as List).cast<Map<String, Object?>>();

  test('labelled questions find the records meant, first the closest, and unrelated ones find nothing', () async {
    const records = [
      ('Swiggy order', 'Food'), ('Zomato dinner', 'Food'), ('Rajdhani thali', 'Food'), ('Office canteen', 'Food'),
      ('Blinkit', 'Groceries'), ('DMart monthly shopping', 'Groceries'), ('Vegetables', 'Groceries'),
      ('Uber ride', 'Transport'), ('Rapido', 'Transport'), ('HPCL petrol', 'Transport'), ('Metro card recharge', 'Transport'),
      ('House rent', 'Rent'), ('Airtel broadband', 'Utilities'), ('BESCOM', 'Utilities'), ('Jio recharge', 'Utilities'),
      ('Pampers pack', 'Shopping'), ('Pedigree 3 kg', 'Shopping'), ('Myntra kurta', 'Shopping'), ('Amazon order', 'Shopping'),
      ('Apollo Pharmacy', 'Health'), ('Dr Rao consultation', 'Health'), ('Cult.fit', 'Health'),
      ('Netflix', 'Entertainment'), ('PVR tickets', 'Entertainment'), ('IndiGo to Goa', 'Travel'),
      ('LIC premium', 'Insurance'), ('Groww SIP', 'Investments'), ('Diwali gifts for family', 'Gifts'),
      ('Sharma ji', 'Miscellaneous'), ('Dinner and movie with kids', 'Fun'), ('December salary', 'Salary'),
    ];
    for (final (title, cat) in records) {
      await add(title, cat, 10000, '2026-12-05', type: cat == 'Salary' ? 'income' : 'expense');
    }

    // Each question with every title it must find, and titles it must not.
    const labelled = <String, (List<String>, List<String>)>{
      // by meaning
      'how much do I spend on eating out?': (
        ['Swiggy order', 'Zomato dinner', 'Rajdhani thali', 'Dinner and movie with kids'],
        ['Blinkit', 'Uber ride']
      ),
      'food delivery this year': (['Swiggy order', 'Zomato dinner', 'Rajdhani thali'], ['House rent', 'Uber ride']),
      'how much went on cabs?': (['Uber ride', 'Rapido'], ['HPCL petrol', 'Swiggy order']),
      'am I spending too much on fuel': (['HPCL petrol'], ['Uber ride']),
      'groceries last month': (['Blinkit', 'DMart monthly shopping', 'Vegetables'], ['Swiggy order', 'Amazon order']),
      'what do I spend on the baby?': (['Pampers pack'], ['Pedigree 3 kg']),
      'dog food': (['Pedigree 3 kg'], ['Pampers pack', 'Uber ride']),
      'how much on medicines': (['Apollo Pharmacy'], ['Cult.fit']),
      'doctor visits': (['Dr Rao consultation'], ['Uber ride']),
      'which streaming subscriptions do I pay for': (['Netflix'], ['PVR tickets']),
      'how often do I go to the movies': (['PVR tickets', 'Dinner and movie with kids'], ['House rent']),
      'my gym cost': (['Cult.fit'], ['Uber ride']),
      'clothes shopping': (['Myntra kurta'], ['House rent']),
      'internet bill': (['Airtel broadband', 'Jio recharge'], ['House rent']),
      'electricity bill': (['BESCOM'], ['House rent']),
      'when did I last book a flight': (['IndiGo to Goa'], ['Uber ride']),
      'how much insurance do I pay': (['LIC premium'], ['House rent']),
      'how much did I invest in mutual funds': (['Groww SIP'], ['LIC premium']),
      'what did I spend on presents': (['Diwali gifts for family'], ['Swiggy order']),
      // by name, and with typos
      'how much on swiggy': (['Swiggy order'], ['Zomato dinner', 'Office canteen']),
      'swigy total': (['Swiggy order'], ['Uber ride']),
      'zomatto': (['Zomato dinner'], ['Uber ride']),
      'petorl expenses': (['HPCL petrol'], ['Uber ride']),
      'rajdani': (['Rajdhani thali'], ['Uber ride']),
      'money given to sharma': (['Sharma ji'], ['Swiggy order']),
      'blinkitt': (['Blinkit'], ['Netflix']),
      // nothing to look for
      'what is my net worth?': ([], []),
      'how much did I save last month?': ([], []),
      'can I afford 50000?': ([], []),
      'what is my average monthly spending?': ([], []),
      'how am I doing this month?': ([], []),
      'how can I save more money?': ([], []),
      'is my financial health ok': ([], []),
      'am I on track with my budget and goals': ([], []),
      'hello': ([], []),
      'who won the match yesterday': ([], []),
      'explain quantum physics': ([], []),
      'compare november and december': ([], []),
    };
    final wrong = <String>[];
    for (final e in labelled.entries) {
      final found = [
        for (final m in (await RecordIndex.search(db, e.key)).entries) (title: m.key.split('\n')[1], score: m.value)
      ]..sort((a, b) => b.score.compareTo(a.score));
      final titles = {for (final f in found) f.title};
      final (must, mustNot) = e.value;
      final missed = must.where((t) => !titles.contains(t.toLowerCase()));
      final extra = must.isEmpty ? titles : mustNot.where((t) => titles.contains(t.toLowerCase()));
      final firstRight = must.isEmpty || missed.isNotEmpty || must.any((t) => t.toLowerCase() == found.first.title);
      if (missed.isNotEmpty || extra.isNotEmpty || !firstRight) {
        wrong.add('${e.key}: missed $missed, extra $extra, found '
            '${found.map((f) => '${f.title} ${f.score.toStringAsFixed(2)}').join(', ')}');
      }
    }
    expect(wrong, isEmpty, reason: wrong.join('\n'));
  });

  test('a question about a kind of spending finds all of it, also when one title says the word itself', () async {
    // Each ledger with the questions asked of it: exactly these titles, whatever else is recorded.
    const cases = <(List<(String, String)>, Map<String, List<String>>)>[
      (
        [
          ('Cab', 'UAT_Travel'), ('Uber ride', 'UAT_Travel'), ('Ola', 'UAT_Travel'), ('Rapido', 'UAT_Travel'),
          ('Cab to mall', 'UAT_Travel'), ('Ola cab', 'UAT_Travel'), ('Share auto', 'Transport'), ('Auto to station', 'Travel'),
          ('Auto debit SIP', 'Investments'), ('Auto debit', 'Investments'), ('Auto insurance', 'Insurance'),
          ('Petrol', 'UAT_Travel'), ('HPCL', 'UAT_Travel'), ('Indian Oil', 'UAT_Travel'), ('Metro card', 'Transport'),
        ],
        {
          'how much on cabs': ['Cab', 'Uber ride', 'Ola', 'Rapido', 'Cab to mall', 'Ola cab', 'Share auto', 'Auto to station'],
          'how much for petrol': ['Petrol', 'HPCL', 'Indian Oil'],
          'how much on uber': ['Uber ride'],
        }
      ),
      (
        [
          ('Groceries', 'UAT_Home'), ('Blinkit', 'UAT_Home'), ('DMart', 'UAT_Home'), ('Zepto', 'UAT_Home'),
          ('BigBasket', 'UAT_Home'), ('Swiggy Instamart', 'UAT_Home'), ('Dinner', 'UAT_Out'), ('Swiggy order', 'UAT_Out'),
          ('Zomato', 'UAT_Out'), ('Dinner at Rajdhani', 'UAT_Out'), ('Biryani', 'UAT_Out'), ('Hot dog', 'UAT_Out'),
          ('Coffee', 'UAT_Out'), ('Starbucks', 'UAT_Out'), ('Chai', 'UAT_Out'), ('Samosa', 'UAT_Out'),
        ],
        {
          'how much on groceries': ['Groceries', 'Blinkit', 'DMart', 'Zepto', 'BigBasket', 'Swiggy Instamart'],
          'how much on dinner': ['Dinner', 'Swiggy order', 'Zomato', 'Dinner at Rajdhani', 'Biryani', 'Hot dog'],
          'dinner at rajdhani': ['Dinner at Rajdhani'],
          'how much on biryani': ['Biryani'],
          'how much on coffee': ['Coffee', 'Starbucks'],
          'how much on zomato': ['Zomato'],
        }
      ),
      (
        [
          ('Electricity bill', 'Utilities'), ('BESCOM', 'Utilities'), ('Gas cylinder', 'UAT_Home'), ('Power bank', 'UAT_Stuff'),
          ('Power adapter', 'Electronics'), ('Medicines', 'Health'), ('Apollo Pharmacy', 'Health'), ('Tablets', 'Health'),
          ('Samsung tablet', 'UAT_Stuff'), ('Tablet cover', 'Electronics'), ('Pedigree 3 kg', 'Pets'), ('Hot dog', 'Food'),
          ('YouTube Premium', 'Entertainment'), ('Amazon Prime', 'Entertainment'), ('LIC premium', 'Insurance'),
          ("Gold's gym", 'Fitness'), ('Tanishq', 'UAT_Stuff'),
        ],
        {
          'electricity cost': ['Electricity bill', 'BESCOM'],
          'how much on medicines': ['Medicines', 'Apollo Pharmacy', 'Tablets'],
          'what do I spend on my pet': ['Pedigree 3 kg'],
          'how much insurance do I pay': ['LIC premium'],
          'how much on gold jewellery': ['Tanishq'],
          'gold rate today': ['Tanishq'],
          'who is the prime minister': [],
        }
      ),
    ];
    final wrong = <String>[];
    for (final (records, questions) in cases) {
      await db.delete('transaction_log');
      for (final (title, cat) in records) {
        await add(title, cat, 100000, '2026-12-05');
      }
      for (final e in questions.entries) {
        final found = {
          for (final m in (await RecordIndex.search(db, e.key)).entries) m.key.split('\n')[1]: m.value.toStringAsFixed(2),
        };
        final wanted = {for (final t in e.value) t.toLowerCase()};
        if (found.length != wanted.length || !wanted.containsAll(found.keys)) {
          wrong.add('${e.key}: wanted $wanted, found $found');
        }
      }
    }
    expect(wrong, isEmpty, reason: wrong.join('\n'));
  });

  test('the index follows every insert, edit, delete, category rename and record made Private', () async {
    await add('Swiggy order', 'UAT_Food', 45000, '2026-12-01');
    await add('swiggy order ', 'UAT_Food', 30000, '2026-12-02');
    final uber = await add('Uber ride', 'UAT_Cabs', 20000, '2026-12-03', note: 'UAT_NOTE', tags: 'uattag');
    await add('UAT_Secret clinic', 'UAT_Food', 90000, '2026-12-04', private: 1);
    // A part follows its parent, also when only the parent is marked.
    final hidden = await add('UAT_Hidden shop', 'UAT_Food', 50000, '2026-12-04', private: 1);
    await add('UAT_Hidden shop (Split)', 'UAT_Food', 50000, '2026-12-04', parent: hidden);
    await add('UAT_To savings', 'UAT_Food', 50000, '2026-12-05', type: 'transfer', to: bank);
    await add('UAT_Card bill', 'UAT_Food', 50000, '2026-12-05', to: bank);
    Future<List<String>> synced() async {
      await RecordIndex.sync(db);
      return indexed();
    }

    expect(await synced(), ['swiggy order', 'uber ride'], reason: 'one row per title and category, none Private or internal');
    final all = [for (final r in await db.query('record_vector')) r['text']].join();
    expect(all, allOf(isNot(contains('UAT_NOTE')), isNot(contains('uattag'))));

    await db.update('transaction_log', {'title': 'Rapido'}, where: 'id = ?', whereArgs: [uber]);
    expect(await synced(), ['rapido', 'swiggy order']);
    await db.update('category', {'name': 'UAT_Eating out'}, where: 'id = ?', whereArgs: [categories['UAT_Food']]);
    await synced();
    expect([for (final r in await db.query('record_vector', orderBy: 'text')) (r['text'] as String).split('\n')[2]],
        ['uat_cabs', 'uat_eating out']);
    await db.update('transaction_log', {'is_private': 1}, where: 'id = ?', whereArgs: [uber]);
    expect(await synced(), ['swiggy order'], reason: 'the words of a record made Private are removed');
    await db.delete('transaction_log', where: "title LIKE 'swiggy%'");
    expect(await synced(), isEmpty);

    // A vector from an older formula has another version in its key, so it is replaced.
    await add('Swiggy order', 'UAT_Food', 45000, '2026-12-01');
    await db.insert('record_vector', {'text': '0\nswiggy order\nuat_eating out', 'vector': utf8.encode('older')});
    await synced();
    expect((await db.query('record_vector')).single['text'], '4\nswiggy order\nuat_eating out');
  });

  test('totals are exact for the period asked: a split counts by its parts, a refund apart, Private never', () async {
    await add('Swiggy order', 'UAT_Food', 45050, '2025-03-08');
    await add('Swiggy order', 'UAT_Food', 30025, '2026-11-20');
    await add('Swiggy order', 'UAT_Food', 20000, '2026-12-02');
    await add('Swiggy order', 'UAT_Food', 99900, '2026-12-03', private: 1);
    await add('Swiggy order', 'UAT_Food', 5000, '2026-12-10', type: 'income'); // a refund
    await add('Swiggy order', 'UAT_Food', 70000, '2027-01-03'); // after this month
    final shop = await add('Big Bazaar', 'UAT_Clothes', 700000, '2026-12-12');
    await add('Big Bazaar (Split)', 'UAT_Groceries', 250000, '2026-12-12', parent: shop);
    await add('Big Bazaar (Split)', 'UAT_Groceries', 150000, '2026-12-12', parent: shop);
    await add('Big Bazaar (Split)', 'UAT_Clothes', 300000, '2026-12-12', parent: shop);

    // No period named: the planner's fallback to this month is not a period.
    final any = await matching('how much do I spend on swiggy', month: 12, year: 2026);
    expect(any, {
      'period': 'all dates',
      'finished_total': '₹950.75 spent, 3 records, all dates (₹200.00 of it this month), on Swiggy order',
      'groups': [
        {'title': 'Swiggy order', 'category': 'UAT_Food', 'type': 'expense', 'records': 3, 'total': 950.75,
          'this_month': 200.0, 'first': '2025-03-08', 'last': '2026-12-02'},
        {'title': 'Swiggy order', 'category': 'UAT_Food', 'type': 'income', 'records': 1, 'total': 50.0,
          'this_month': 50.0, 'first': '2026-12-10', 'last': '2026-12-10'},
      ],
    });
    final november = await matching('swiggy in november', month: 11, year: 2026);
    expect((november!['period'], groups(november).single['total']), ('2026-11', 300.25));
    final year = await matching('swiggy in 2025', year: 2025);
    expect((year!['period'], groups(year).single['total']), ('2025', 450.5));
    expect(await matching('swiggy in october', month: 10, year: 2026), {'period': '2026-10', 'groups': <Object?>[], 'finished_total': 'nothing recorded for this, 2026-10'},
        reason: 'known, but nothing in that month');
    final week = await matching('swiggy this week', days: (from: DateTime(2026, 12, 2), until: DateTime(2026, 12, 4)));
    expect((week!['period'], groups(week).single['total']), ('2026-12-02 to 2026-12-03', 200.0));

    final split = groups(await matching('big bazaar this month', month: 12, year: 2026));
    expect({for (final g in split) g['category']: (g['title'], g['records'], g['total'])},
        {'UAT_Groceries': ('Big Bazaar', 1, 4000.0), 'UAT_Clothes': ('Big Bazaar', 1, 3000.0)},
        reason: 'the parts add up to the 7,000 paid, once');

    expect(split.length, 2);
    expect((await matching('big bazaar this month', month: 12, year: 2026))!['spending_in_all'], 7000.0);

    // A follow-up that names nothing is about what the question before it named; any other question is not.
    const chat = ['how much on swiggy?', 'and in october?'];
    final then = await matching('and in november?', month: 11, year: 2026, earlier: chat);
    expect((then!['period'], groups(then).single['total']), ('2026-11', 300.25));
    expect(await matching('what is my net worth?', month: 12, year: 2026, earlier: chat), isNull);
    expect(await matching('and in november?', month: 11, year: 2026, earlier: [...chat, 'what is my net worth?']), isNull);

    for (final q in ['what is my net worth', 'how much did I save this month']) {
      expect(await matching(q, month: 12, year: 2026), isNull, reason: q);
    }
  });

  test('a question about several months gets each month of them, and a follow-up keeps the period it continues', () async {
    for (final m in [3, 10, 11, 12]) {
      await add('Blinkit', 'UAT_Shop', m * 10000, '2026-${m.toString().padLeft(2, '0')}-02');
      await add('Uber ride', 'UAT_Cabs', m * 1000, '2026-${m.toString().padLeft(2, '0')}-03');
    }
    await add('DMart', 'UAT_Shop', 50000, '2026-11-20');
    // As the planner reads each: one month of the several, and the other one for a comparison.
    for (final (q, month, other) in [
      ('did I spend more on groceries this month than last month?', 11, null),
      ('compare my grocery spending in october and november', 10, 11),
      ('why did my groceries increase this month', 12, 11),
    ]) {
      final found = (await matching(q, month: month, year: 2026, other: other))!;
      expect((found['period'], found['by_month_from']), ('all dates', '2026-06'), reason: q);
      expect(found, isNot(anyOf(contains('finished_total'), contains('spending_in_all'))),
          reason: 'a total of all dates is no answer to $q');
      expect(found['spending_in_all_by_month'], {'2026-10': 1000.0, '2026-11': 1600.0, '2026-12': 1200.0}, reason: q);
      expect({for (final g in groups(found)) g['title']: g['by_month']}, {
        'Blinkit': {'2026-10': 1000.0, '2026-11': 1100.0, '2026-12': 1200.0},
        'DMart': {'2026-11': 500.0},
      }, reason: q);
    }
    // A range is totalled over its own months, with each of them.
    for (final (q, month, period, total, byMonth) in [
      ('groceries since october', 10, '2026-10-01 to 2026-12-31', 3800.0, {'2026-10': 1000.0, '2026-11': 1600.0, '2026-12': 1200.0}),
      ('groceries from october to november', 10, '2026-10-01 to 2026-11-30', 2600.0, {'2026-10': 1000.0, '2026-11': 1600.0}),
      ('groceries in the last 2 months', 12, '2026-10-01 to 2026-11-30', 2600.0, {'2026-10': 1000.0, '2026-11': 1600.0}),
    ]) {
      final found = (await matching(q, month: month, year: 2026))!;
      expect((found['period'], found['by_month_from'], found['spending_in_all']), (period, '2026-10', total), reason: q);
      expect(found['spending_in_all_by_month'], byMonth, reason: q);
    }
    final since = (await matching('groceries since march', month: 3, year: 2026))!;
    expect((since['by_month_from'], (since['spending_in_all_by_month'] as Map)['2026-03']), ('2026-03', 300.0),
        reason: 'from the first month asked about, however long ago');
    expect(await matching('groceries in november', month: 11, year: 2026), isNot(contains('by_month_from')));

    // One month's figure is not sent beside the several asked about.
    Future<Object?> asked(String q, int month) async => (await FinanceFactsLoader.load(db,
        today: today, question: q, merchant: 'blinkit', month: month, year: 2026))['asked_about'];
    expect(await asked('blinkit since october', 10), isNull);
    expect(await asked('blinkit in october', 10), isNull, reason: 'the records found hold it: one question, one total');
    expect((await matching('blinkit in october', month: 10, year: 2026))!['finished_total'],
        '₹1,000.00 spent, 1 record, 2026-10, on Blinkit');

    final cabs = await matching('and cabs?', month: 12, year: 2026, earlier: ['how much on groceries this month?']);
    expect((cabs!['period'], groups(cabs).single['total']), ('2026-12', 120.0));
    final any = await matching('and cabs?', month: 12, year: 2026, earlier: ['how much on groceries?']);
    expect((any!['period'], groups(any).single['total']), ('all dates', 360.0), reason: 'no period was named at all');
  });

  test('no records, and a question that gets no total, are said in words', () async {
    await add('Petrol', 'UAT_Car', 50000, '2026-11-05');
    await add('Juice', 'UAT_Food', 9000, '2026-11-06');
    Future<Map<String, Object?>> facts(String q, {int? month}) => FinanceFactsLoader.load(db,
        today: today, question: q, month: month ?? today.month, year: 2026);
    var f = await facts('petrol this month');
    expect(((f['matching_records'] as Map)['finished_total'], f.containsKey('no_total')),
        ('nothing recorded for this, 2026-12', false));
    for (final q in ['petrol without juice last month', 'petrol or juice in the first fortnight of november',
        'petrol in the first fortnight of november']) {
      f = await facts(q, month: 11);
      expect(f, contains('no_total'), reason: q);
      expect(f['matching_records'] ?? const {}, isNot(contains('finished_total')), reason: q);
    }
    // Each side by its own total; advice is answered from the other figures.
    f = await facts('did I spend more on petrol than juice last month', month: 11);
    expect((f['matching_records'] as Map)['spending_in_all_compared'],
        '₹500.00 on petrol, ₹410.00 more than the ₹90.00 on juice, 2026-11');
    expect(await facts('how can I save without less petrol', month: 11), isNot(contains('no_total')));
    f = await facts('petrol last month', month: 11);
    expect(f, isNot(contains('no_total')));
    expect((f['matching_records'] as Map)['finished_total'], startsWith('₹500.00 spent'));
  });

  test('a name asked for in full is not another that shares a word of it', () async {
    for (final (title, rupees, date) in [
      ('Office lunch', 220, '2026-12-02'), ('Office chair', 6500, '2026-12-03'), ('Apollo pharmacy', 640, '2026-12-04'),
      ('Apollo tyres', 5200, '2026-12-05'), ('Ravi', 2000, '2026-12-06'), ('Ravi salon', 250, '2026-12-07'),
      ('HP petrol', 1500, '2026-12-08'), ('Shell petrol', 700, '2026-12-09'), ('HP laptop', 40000, '2026-12-10'),
      ('HP printer ink', 900, '2026-11-10'), ('Dinner with Priya', 700, '2026-12-11'), ('Priya', 3000, '2026-11-11'),
    ]) {
      await add(title, 'UAT_Misc', rupees * 100, date);
    }
    for (final (q, month, total) in [
      ('office lunch this month', 12, '₹220.00'), ('apollo pharmacy this month', 12, '₹640.00'),
      ('ravi salon this month', 12, '₹250.00'), ('hp petrol this month', 12, '₹1,500.00'), ('petrol this month', 12, '₹2,200.00'),
      ('hp laptop last month', 11, 'nothing'), ('dinner with priya last month', 11, 'nothing'),
    ]) {
      expect((await matching(q, month: month, year: 2026))!['finished_total'], startsWith(total), reason: q);
    }
  });

  test('everyday questions keep their answer; only a spending total can be refused', () async {
    await add('House rent', 'Rent', 1500000, '2026-12-02');
    await add('Salary', 'Pay', 8000000, '2026-12-01', type: 'income');
    await add('Petrol', 'UAT_Car', 150000, '2026-12-03');
    await add('Suresh', 'UAT_Misc', 500000, '2026-11-09');
    await add('Suresh plumber', 'UAT_Misc', 70000, '2026-12-09');
    await add('Zomato', 'UAT_Out', 90000, '2026-12-10');
    await add('Starbucks', 'UAT_Out', 45000, '2026-12-11');
    await add('Medicine', 'UAT_Health', 60000, '2026-12-12');
    await add('Medicine', 'UAT_Health', 20000, '2026-11-12');
    Future<Map<String, Object?>> facts(String q, {bool filtered = false}) => FinanceFactsLoader.load(db,
        today: today, question: q, month: 12, year: 2026, filtered: filtered);
    for (final q in ['did i pay rent this month or not', 'did i pay my rent this month or is it pending',
        'why is my spending not going down', "that's not right", 'which bills are coming next month', 'is netflix due this month',
        'compare my salary and rent this month']) {
      final f = await facts(q);
      expect(f, isNot(contains('no_total')), reason: q);
      expect('${f['matching_records']}', isNot(anyOf(contains('nothing recorded'), contains('0.00 on'))), reason: q);
    }
    for (final q in ['what is my credit card bill', 'show my upi payments this month']) {
      expect(await facts(q, filtered: true), isNot(contains('no_total')), reason: q);
    }
    expect(await FinanceFactsLoader.load(db, today: today, month: 12, year: 2026, filtered: true), isNot(contains('no_total')),
        reason: 'a weekend question is sent without its words');
    Future<Object?> total(String q) async => ((await facts(q))['matching_records'] as Map)['finished_total'];
    expect(await total('how much did i pay suresh this month'), '₹700.00 spent, 1 record, 2026-12, on Suresh plumber');
    expect(await total('how much on petrol or zebra this month'), '₹1,500.00 spent, 1 record, 2026-12, on Petrol');
    // Two things and two months at once have no one comparison.
    for (final q in ['compare petrol and medicine with last month', 'expenses not rent this month', 'petrol not from suresh this month',
        'everything but rent this month']) {
      expect(await facts(q), contains('no_total'), reason: q);
    }
    // What was only found by meaning is named, as no record says biryani.
    expect(((await facts('did i spend more on biryani than petrol this month'))['matching_records'] as Map)['spending_in_all_compared'],
        allOf(contains('on biryani ('), contains('Zomato'), contains('than the ₹1,500.00 on petrol, 2026-12')));
  });

  test('earlier answers that name a record marked Private since are not sent again', () async {
    final clinic = await add('UAT_Clinic', 'UAT_Health', 90000, '2026-12-02');
    await add('Swiggy', 'UAT_Food', 20000, '2026-12-02');
    await add('swiggy', 'UAT_Food', 30000, '2026-12-03', private: 1);
    const chat = [
      (question: 'how much on health?', answer: 'You paid 900 at uat_clinic.'),
      (question: 'and at UAT_Clinic?', answer: 'The same 900.'),
      (question: 'how much on swiggy?', answer: 'You paid 200 at Swiggy.'),
      (question: 'how many clinics?', answer: 'UAT_Clinics are two.'),
    ];
    expect(await FinanceFactsLoader.withoutPrivate(db, chat), chat);
    await db.update('transaction_log', {'is_private': 1}, where: 'id = ?', whereArgs: [clinic]);
    expect(await FinanceFactsLoader.withoutPrivate(db, chat), chat.sublist(2),
        reason: 'a title another record still shows, or a longer word, hides nothing');
  });

  test('more than eight matches: the rest are counted and totalled, not dropped', () async {
    for (var i = 1; i <= 10; i++) {
      await add('Swiggy ${String.fromCharCode(96 + i) * 4}', 'UAT_Food', i * 10000, '2026-12-02');
    }
    final found = (await matching('swiggy', month: 12, year: 2026))!;
    expect((groups(found).length, found['more_groups']), (8, 2));
    expect((found['spending_in_all'], found['spending_in_all_this_month']), (5500.0, 5500.0),
        reason: '100 + 200 + … + 1,000, all ten');
  });

  test('usual spending is what repeats over the full months averaged, never a Private or one-off record', () async {
    for (final m in ['10', '11', '12']) {
      await add('UAT_Rent', 'UAT_Home', 2000000, '2026-$m-01');
      await add('UAT_Chai', 'UAT_Food', 2000, '2026-$m-03');
      await add('uat_chai', 'UAT_Food', 3001, '2026-$m-09');
      await add('UAT_Clinic', 'UAT_Health', 80000, '2026-$m-10', private: 1);
      await add('UAT_Pay', 'UAT_Pay', 9000000, '2026-$m-01', type: 'income');
    }
    await add('UAT_Sofa', 'UAT_Home', 3000000, '2026-11-15');
    final shop = await add('UAT_Mart', 'UAT_Food', 100000, '2026-10-20');
    await add('UAT_Mart (Split)', 'UAT_Food', 60000, '2026-10-20', parent: shop);
    await add('UAT_Mart (Split)', 'UAT_Home', 40000, '2026-10-20', parent: shop);
    await add('UAT_Mart', 'UAT_Food', 50000, '2026-11-20');
    final facts = await FinanceFactsLoader.load(db, today: today);
    // October and November only: December is not finished.
    expect(facts['usual_spending'], [
      {'title': 'UAT_Rent', 'records': 2, 'average_amount': 20000.0, 'average_per_month': 20000.0, 'total': 40000.0},
      {'title': 'UAT_Mart', 'records': 2, 'average_amount': 750.0, 'average_per_month': 750.0, 'total': 1500.0},
      {'title': 'uat_chai', 'records': 4, 'average_amount': 25.0, 'average_per_month': 50.01, 'total': 100.02},
    ]);
    expect(facts.containsKey('matching_records'), isFalse);
    expect(jsonEncode(facts), isNot(contains('UAT_Clinic')));
    // Only what is chosen can be cut: never the rent, the sofa or a deposit. Four teas in two full months.
    expect(facts['could_spend_less_on'],
        ['You spend about ₹50.01 a month on tea, around ₹25.00 each time; one less a month would save you about ₹25.00 a month.']);
    expect(['Rent', 'RD', 'Sent to Ravi', 'SIP', 'Home loan emi', 'Petrol', 'School fee'].map(RecordIndex.choice).toSet(), {null});
    // Not a loan, a school fee, a grocery run, a bill or money sent to a person, whatever else the title says.
    expect(['Flipkart EMI', 'School auto fee', 'Sent to Sweety', 'Sweety', 'Paid to Swiggy Raju'].map(RecordIndex.choice).toSet(), {null});
    expect((RecordIndex.choice('DMart shopping', 'Groceries'), RecordIndex.choice('Uber', 'Transport')), (null, 'Cabs and autos'));
    expect(['Biscuits', 'pastries', 'Icecream', 'Waffle', 'Chocolates', 'Vada'].map(RecordIndex.choice).toSet(), {'Snacks and sweets'});
    expect(['Swiggy order', 'Lunch', 'Uber ride', 'Netflix'].map(RecordIndex.choice),
        ['Eating out', 'Eating out', 'Cabs and autos', 'Subscriptions']);
    expect(await db.rawQuery("SELECT 1 FROM sqlite_master WHERE name = 'record_vector'"), isEmpty,
        reason: 'without a question nothing is indexed');
    final asked = jsonEncode(await FinanceFactsLoader.load(db, today: today, question: 'clinic visits'));
    expect(asked, isNot(contains('UAT_Clinic')), reason: 'not even when asked for by name');
  });

  test('5,000 records are indexed and searched quickly', () async {
    const shops = ['Swiggy', 'Uber', 'DMart', 'Netflix', 'Apollo', 'Petrol pump', 'Amazon', 'Chai', 'Rent', 'Gym'];
    final ids = [for (final c in ['UAT_A', 'UAT_B', 'UAT_C']) await category(c)];
    final batch = db.batch();
    for (var i = 0; i < 5000; i++) {
      final day = today.subtract(Duration(days: i % 700)).toIso8601String().substring(0, 10);
      batch.insert('transaction_log', {
        // 1,500 different titles.
        'account_id': bank, 'category_id': ids[i % 3], 'title': '${shops[i % 10]} uat${i % 1500}', 'amount': 100,
        'amount_minor': 10000, 'type': 'expense', 'date': day, 'created_at': day,
      });
    }
    await batch.commit(noResult: true);
    Future<int> ms(Future<void> Function() work) async {
      final clock = Stopwatch()..start();
      await work();
      return clock.elapsedMilliseconds;
    }

    final first = await ms(() => RecordIndex.sync(db));
    await add('Swiggy lunch', 'UAT_A', 10000, '2026-12-05');
    final next = await ms(() => RecordIndex.sync(db));
    final search = await ms(() => RecordIndex.search(db, 'how much on swiggy'));
    final before = await ms(() => FinanceFactsLoader.load(db, today: today));
    final facts = await ms(() => FinanceFactsLoader.load(db, today: today, question: 'how much on swiggy'));
    debugPrint('record index, 5,000 records: first sync $first ms, after a save $next ms, search $search ms, '
        'facts $before ms, with matching $facts ms');
    // Far above what it takes, so a slow test machine passes and a query gone quadratic does not.
    expect(first, lessThan(10000));
    expect(facts, lessThan(5000));
  });
}
