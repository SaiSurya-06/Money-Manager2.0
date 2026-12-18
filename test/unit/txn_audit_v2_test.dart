import 'package:csv/csv.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' hide Transaction;
import 'package:money_manager/core/database/category_rules.dart';
import 'package:money_manager/core/database/daos/account_dao.dart';
import 'package:money_manager/core/database/daos/transaction_dao.dart';
import 'package:money_manager/core/database/database.dart';
import 'package:money_manager/core/finance/ledger_csv.dart';
import 'package:money_manager/core/finance/ledger_rules.dart';
import 'package:money_manager/core/utils/excel_export_helper.dart';
import 'package:money_manager/models/account.dart';
import 'package:money_manager/models/category.dart';
import 'package:money_manager/models/transaction.dart';
import 'package:money_manager/pages/accounts/account_transactions_page.dart';
import 'package:money_manager/pages/dashboard/widgets/combined_credit_card_sheet.dart';
import 'package:money_manager/pages/transactions/bulk_transaction_screen.dart';
import 'package:money_manager/providers/accounts_provider.dart';
import 'package:money_manager/providers/transactions_provider.dart';

import '../widget/ledger_widget_support.dart';

/// Audit v2 transaction rows (No. 1, 9, 37 to 41, 43, 72, 99, 101), checked on a
/// disposable in-memory ledger in INR and with fixed dates. December 2026 starts on a Tuesday.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Database db;
  late TransactionDao dao;
  late int bank, card, cash;
  late int food, rent, other, salary, cardPaymentCategory;
  final created = DateTime(2026, 12, 1);

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    db = await databaseFactory.openDatabase(inMemoryDatabasePath);
    AppDatabase.setMockDatabase(db);
    await db.execute('''
      CREATE TABLE account (
        id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL, type TEXT NOT NULL,
        balance REAL NOT NULL DEFAULT 0.0, balance_minor INTEGER NOT NULL DEFAULT 0,
        initial_balance REAL NOT NULL DEFAULT 0.0, initial_balance_minor INTEGER NOT NULL DEFAULT 0,
        icon TEXT NOT NULL, color TEXT NOT NULL, is_shared INTEGER NOT NULL DEFAULT 1,
        is_archived INTEGER NOT NULL DEFAULT 0, archived_at TEXT, recurrence_resume_after TEXT,
        display_order INTEGER, billing_configuration TEXT,
        billing_cycle_start_day INTEGER, statement_due_day INTEGER, minimum_due REAL,
        minimum_due_minor INTEGER, limit_amount REAL, limit_amount_minor INTEGER,
        created_at TEXT NOT NULL
      )''');
    await db.execute('''
      CREATE TABLE category (
        id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL, icon TEXT NOT NULL,
        color TEXT NOT NULL, is_default INTEGER NOT NULL DEFAULT 0,
        type TEXT NOT NULL DEFAULT 'both', parent_id INTEGER, spending_limit REAL,
        spending_limit_minor INTEGER, dark_color TEXT,
        is_archived INTEGER NOT NULL DEFAULT 0, is_system INTEGER NOT NULL DEFAULT 0
      )''');
    await db.execute('''
      CREATE TABLE transaction_log (
        id INTEGER PRIMARY KEY AUTOINCREMENT, account_id INTEGER NOT NULL,
        category_id INTEGER NOT NULL, title TEXT NOT NULL, amount REAL NOT NULL,
        amount_minor INTEGER NOT NULL DEFAULT 0, type TEXT NOT NULL, date TEXT NOT NULL,
        note TEXT, recurrence TEXT NOT NULL DEFAULT 'none', recurrence_end_date TEXT,
        is_private INTEGER NOT NULL DEFAULT 0, tags TEXT NOT NULL DEFAULT '',
        parent_id INTEGER, transfer_to_account_id INTEGER, created_at TEXT NOT NULL,
        subcategory_id INTEGER, is_budget_included INTEGER NOT NULL DEFAULT 1,
        recurrence_template_id INTEGER, recurrence_scheduled_date TEXT,
        recurrence_resume_after TEXT, entry_kind TEXT, entry_owner_id INTEGER
      )''');
    await db.execute('CREATE TABLE budget (id INTEGER PRIMARY KEY, category_id INTEGER NOT NULL, month TEXT NOT NULL)');
    await db.execute('''
      CREATE TABLE transaction_template (
        id INTEGER PRIMARY KEY AUTOINCREMENT, title TEXT NOT NULL, amount REAL NOT NULL,
        amount_minor INTEGER NOT NULL DEFAULT 0, type TEXT NOT NULL,
        category_id INTEGER NOT NULL, account_id INTEGER NOT NULL
      )''');
    dao = TransactionDao();
    Future<int> category(String name, String type, {int system = 0}) => db.insert('category', {
          'name': name, 'icon': 'x', 'color': '000000', 'type': type,
          'is_default': 1, 'is_system': system,
        });
    food = await category('Food', 'expense');
    rent = await category('Rent', 'expense');
    other = await category('Other', 'both');
    salary = await category('Salary', 'income');
    cardPaymentCategory = await category('Credit Card Payment', 'expense', system: 1);
    Account account(String name, String type, double balance) => Account(
          name: name, type: type, balance: balance, icon: 'x', color: '#000000',
          isShared: false, createdAt: created);
    final accounts = AccountDao();
    bank = await accounts.insertAccount(account('Bank', 'Bank', 50000));
    card = await accounts.insertAccount(account('Card', 'Credit Card', 0));
    cash = await accounts.insertAccount(account('Cash', 'Cash', 2000.50));
  });

  tearDown(() => db.close());

  Transaction entry(String title, double amount, String type,
          {int? account, int? cat, DateTime? date, String? note, int? to,
          String recurrence = 'none', DateTime? end, String tags = ''}) =>
      Transaction(
        accountId: account ?? bank, categoryId: cat ?? food, title: title,
        amount: amount, type: type, date: date ?? DateTime(2026, 12, 4),
        note: note, transferToAccountId: to, recurrence: recurrence,
        recurrenceEndDate: end, tags: tags, isPrivate: false, createdAt: created,
      );

  Category categoryOfType(String type) =>
      Category(name: 'Row', icon: 'x', color: '000000', isDefault: false, type: type);

  Future<int> balance(int id) async =>
      (await db.query('account', where: 'id = ?', whereArgs: [id])).single['balance_minor'] as int;

  /// Live balances must equal a full recalculation from the ledger rows.
  Future<void> expectBalancesMatchLedger() async {
    final live = [for (final id in [bank, card, cash]) await balance(id)];
    await AppDatabase.instance.recalculateAllBalances(db);
    expect([for (final id in [bank, card, cash]) await balance(id)], live);
  }

  Future<List<String>> postedDates(int templateId) async => [
        for (final r in await db.query('transaction_log',
            columns: ['recurrence_scheduled_date'],
            where: 'recurrence_template_id = ?', whereArgs: [templateId],
            orderBy: 'recurrence_scheduled_date'))
          r['recurrence_scheduled_date'] as String
      ];

  group('No. 1 recurrence through the real posting entry point', () {
    test('a daily rule posts every calendar day, Saturday and Sunday included', () async {
      // Friday 4 December 2026, posted on Tuesday 8 December.
      final id = await dao.insertTransaction(entry('Tea', 100, 'expense', recurrence: 'daily'));
      expect(await dao.postDueRecurrences(DateTime(2026, 12, 8)), isTrue);
      expect(await postedDates(id), ['2026-12-05', '2026-12-06', '2026-12-07', '2026-12-08']);
      // 50,000.00 less the rule's own entry and four posted days of 100.00.
      expect(await balance(bank), 4950000);
      await expectBalancesMatchLedger();
    });

    test('posting again, or on a later day, never repeats a day', () async {
      final id = await dao.insertTransaction(entry('Tea', 100, 'expense', recurrence: 'daily'));
      await dao.postDueRecurrences(DateTime(2026, 12, 8));
      expect(await dao.postDueRecurrences(DateTime(2026, 12, 8)), isFalse);
      expect(await dao.postDueRecurrences(DateTime(2026, 12, 10)), isTrue);
      final dates = await postedDates(id);
      expect(dates.length, 6);
      expect(dates.toSet().length, 6, reason: 'no day is posted twice');
      expect(dates.last, '2026-12-10');
    });

    test('a daily rule stops at its end date, even when that is a Sunday', () async {
      final id = await dao.insertTransaction(
          entry('Tea', 100, 'expense', recurrence: 'daily', end: DateTime(2026, 12, 6)));
      await dao.postDueRecurrences(DateTime(2026, 12, 20));
      expect(await postedDates(id), ['2026-12-05', '2026-12-06']);
    });

    test('a weekly rule posts every seven days', () async {
      final id = await dao.insertTransaction(entry('Gym', 500, 'expense', recurrence: 'weekly'));
      await dao.postDueRecurrences(DateTime(2026, 12, 20));
      expect(await postedDates(id), ['2026-12-11', '2026-12-18']);
    });

    test('a weekly rule that falls on a Saturday still moves to the Friday before', () async {
      final id = await dao.insertTransaction(
          entry('Market', 500, 'expense', recurrence: 'weekly', date: DateTime(2026, 12, 5)));
      await dao.postDueRecurrences(DateTime(2026, 12, 20));
      expect(await postedDates(id), ['2026-12-11', '2026-12-18']);
    });

    test('a monthly rule keeps its day of the month and moves off weekends', () async {
      // 31 August 2026 is a Monday: 30 Sep, 30 Oct (31 Oct is a Saturday), 30 Nov.
      final id = await dao.insertTransaction(
          entry('Rent share', 1000, 'expense', recurrence: 'monthly', date: DateTime(2026, 8, 31)));
      await dao.postDueRecurrences(DateTime(2026, 12, 15));
      expect(await postedDates(id), ['2026-09-30', '2026-10-30', '2026-11-30']);
    });

    test('a yearly rule posts once a year, moved off a weekend', () async {
      // 15 March 2025 is a Saturday and 15 March 2026 a Sunday.
      final id = await dao.insertTransaction(
          entry('Insurance', 8000, 'expense', recurrence: 'yearly', date: DateTime(2024, 3, 15)));
      await dao.postDueRecurrences(DateTime(2026, 12, 15));
      expect(await postedDates(id), ['2025-03-14', '2026-03-16']);
    });

    test('a recurring split carries its parts on every posted copy', () async {
      final id = await dao.insertTransaction(
        entry('Weekly shop', 100, 'expense', recurrence: 'daily', date: DateTime(2026, 12, 4)),
        splits: [
          {'categoryId': food, 'amount': 60.0},
          {'categoryId': rent, 'amount': 40.0},
        ],
      );
      await dao.postDueRecurrences(DateTime(2026, 12, 7));
      final copies = await db.query('transaction_log',
          where: 'recurrence_template_id = ?', whereArgs: [id], orderBy: 'id');
      expect(copies.length, 3);
      for (final copy in copies) {
        final parts = await dao.getParts(copy['id'] as int);
        expect(parts.map((p) => p.categoryId), [food, rent]);
        expect(parts.map((p) => p.amountMinorUnits), [6000, 4000]);
        expect(parts.every((p) => p.date == DateTime.parse(copy['date'] as String)), isTrue);
        expect(parts.every((p) => p.recurrence == 'none'), isTrue);
        expect(parts.fold<int>(0, (a, p) => a + p.amountMinorUnits), copy['amount_minor']);
      }
      // The rule's own entry plus three copies: each category counts each day once.
      Future<int> spent(int category) async => ((await db.rawQuery('''
          SELECT SUM(r.amount_minor) AS m FROM ${LedgerRules.categoryRows} r
          WHERE ${LedgerRules.spending('r')} AND r.category_id = $category''')).single['m'] as int);
      expect(await spent(food), 4 * 6000);
      expect(await spent(rent), 4 * 4000);
      await expectBalancesMatchLedger();
    });

    test('deleting a posted copy and undoing it restores it once, with its parts', () async {
      final id = await dao.insertTransaction(
        entry('Weekly shop', 100, 'expense', recurrence: 'daily'),
        splits: [
          {'categoryId': food, 'amount': 60.0},
          {'categoryId': rent, 'amount': 40.0},
        ],
      );
      await dao.postDueRecurrences(DateTime(2026, 12, 7));
      final last = (await db.query('transaction_log',
              where: 'recurrence_template_id = ? AND recurrence_scheduled_date = ?',
              whereArgs: [id, '2026-12-07']))
          .single;
      final deleted = (await dao.deleteCapturing(last['id'] as int))!;
      expect(deleted.parts.length, 2);
      expect(await dao.postDueRecurrences(DateTime(2026, 12, 7)), isFalse,
          reason: 'a deleted day stays deleted');
      await dao.restoreDeleted(deleted);
      expect(await dao.postDueRecurrences(DateTime(2026, 12, 7)), isFalse);
      final dates = await postedDates(id);
      expect(dates, ['2026-12-05', '2026-12-06', '2026-12-07']);
      expect((await dao.getParts(last['id'] as int)).length, 2);
      await expectBalancesMatchLedger();
    });

    test('existing daily rules do not back-fill the weekend days older builds skipped', () async {
      // Old builds moved Saturday and Sunday onto weekdays and posted weekdays only.
      final id = await dao.insertTransaction(
          entry('Tea', 100, 'expense', recurrence: 'daily', date: DateTime(2026, 11, 20)));
      for (final day in [
        '2026-11-23', '2026-11-24', '2026-11-25', '2026-11-26', '2026-11-27',
        '2026-11-30', '2026-12-01', '2026-12-02', '2026-12-03', '2026-12-04',
      ]) {
        await db.insert('transaction_log', {
          'account_id': bank, 'category_id': food, 'title': 'Tea', 'amount': 100.0,
          'amount_minor': 10000, 'type': 'expense', 'date': day, 'recurrence': 'none',
          'created_at': day, 'recurrence_template_id': id, 'recurrence_scheduled_date': day,
        });
      }
      // The next launch (Tuesday 8 December) posts the days after the last posted one.
      expect(await dao.postDueRecurrences(DateTime(2026, 12, 8)), isTrue);
      final dates = await postedDates(id);
      expect(dates.length, 10 + 4);
      expect(dates.skip(10), ['2026-12-05', '2026-12-06', '2026-12-07', '2026-12-08']);
      for (final skipped in ['2026-11-21', '2026-11-22', '2026-11-28', '2026-11-29']) {
        expect(dates, isNot(contains(skipped)), reason: 'past days are not invented');
      }
    });

    test('a new daily rule dated in the past starts from its own start date', () async {
      final id = await dao.insertTransaction(
          entry('Tea', 100, 'expense', recurrence: 'daily', date: DateTime(2026, 11, 20)));
      await dao.postDueRecurrences(DateTime(2026, 11, 24));
      expect(await postedDates(id),
          ['2026-11-21', '2026-11-22', '2026-11-23', '2026-11-24']);
    });
  });

  group('No. 9 split parts change only through their parent', () {
    late int parentId;
    late Transaction part;

    setUp(() async {
      parentId = await dao.insertTransaction(entry('Shop', 100, 'expense'), splits: [
        {'categoryId': food, 'amount': 60.0},
        {'categoryId': rent, 'amount': 40.0},
      ]);
      part = (await dao.getParts(parentId)).first;
    });

    test('the DAO refuses to delete or edit a part, and nothing changes', () async {
      final before = await db.query('transaction_log', orderBy: 'id');
      await expectLater(dao.deleteTransaction(part), throwsA(isA<LinkedEntryException>()));
      await expectLater(dao.deleteCapturing(part.id!), throwsA(isA<LinkedEntryException>()));
      await expectLater(dao.bulkDeleteTransactions([part]), throwsA(isA<LinkedEntryException>()));
      await expectLater(
          dao.updateTransaction(part.copyWith(title: 'Renamed'), part),
          throwsA(isA<LinkedEntryException>()));
      await expectLater(
          dao.updateBatch([part.copyWith(amount: 1)], [part]), throwsA(isA<LinkedEntryException>()));
      await expectLater(dao.bulkChangeCategory([part], other), throwsStateError);
      expect(await db.query('transaction_log', orderBy: 'id'), before);
      await expectBalancesMatchLedger();
    });

    test('deleting the parent removes its parts', () async {
      final parent = (await dao.getTransaction(parentId))!;
      await dao.deleteTransaction(parent);
      expect(await dao.getParts(parentId), isEmpty);
      expect(await db.query('transaction_log'), isEmpty);
      await expectBalancesMatchLedger();
    });

    test('account history lists the split once, as its parent', () async {
      final all = await dao.getAllTransactions();
      expect(all.length, 3, reason: 'the parent and two parts are stored');
      final rows = accountHistoryRows(all, bank, null, null);
      expect(rows.map((t) => t.id), [parentId]);
    });
  });

  group('No. 99 and 40 history dates are exactly the chosen days', () {
    test('account history includes the first and last chosen day and nothing else', () async {
      final days = [
        DateTime(2026, 12, 4), DateTime(2026, 12, 5), DateTime(2026, 12, 10), DateTime(2026, 12, 11),
      ];
      for (final day in days) {
        await dao.insertTransaction(entry('Day ${day.day}', 10, 'expense', date: day));
      }
      final all = await dao.getAllTransactions();
      // A picked range ends at midnight of its last day; an entry later that day must not be dropped.
      final evening = all.firstWhere((t) => t.title == 'Day 10')
          .copyWith(id: 9999, title: 'Evening', date: DateTime(2026, 12, 10, 15));
      final rows = accountHistoryRows([...all, evening], bank, DateTime(2026, 12, 5), DateTime(2026, 12, 10));
      expect(rows.map((t) => t.title), unorderedEquals(['Day 5', 'Day 10', 'Evening']));
    });
  });

  group('No. 40 99 43 the ledger filters', () {
    final accountsForFilter = [
      for (final kv in {1: 'Bank', 2: 'Credit Card'}.entries)
        Account(
            id: kv.key, name: kv.value, type: kv.value, balance: 0, icon: 'x',
            color: '#000000', isShared: false, createdAt: DateTime(2026, 1, 1)),
    ];

    ProviderContainer container(List<Transaction> rows) {
      final c = ProviderContainer(overrides: [
        accountsProvider.overrideWith((_) => TestAccounts(accountsForFilter)),
        transactionsProvider.overrideWith((ref) => TestTransactions(ref, rows)),
      ]);
      addTearDown(c.dispose);
      return c;
    }

    Transaction row(int id, DateTime date, {String title = 'Row', String tags = '', String? note}) =>
        Transaction(
            id: id, accountId: 1, categoryId: 1, title: title, amount: 10, type: 'expense',
            date: date, tags: tags, note: note, isPrivate: false, createdAt: DateTime(2026, 1, 1));

    test('a month filter shows exactly that month, not the 1st of the next', () {
      final rows = [
        row(1, DateTime(2026, 11, 30)), row(2, DateTime(2026, 12, 1)),
        row(3, DateTime(2026, 12, 31)), row(4, DateTime(2027, 1, 1)),
      ];
      final c = container(rows);
      final notifier = c.read(transactionsProvider.notifier);
      // As the month picker builds it: first day to 23:59:59 on the last day.
      notifier.setFilterDateRange(DateTimeRange(
          start: DateTime(2026, 12, 1), end: DateTime(2026, 12, 31, 23, 59, 59)));
      expect(notifier.getFilteredTransactions().map((t) => t.id), unorderedEquals([2, 3]));
    });

    test('a custom range includes both ends and not the day after', () {
      final rows = [
        row(1, DateTime(2026, 12, 4)), row(2, DateTime(2026, 12, 5)),
        row(3, DateTime(2026, 12, 10)), row(4, DateTime(2026, 12, 11)),
      ];
      final c = container(rows);
      final notifier = c.read(transactionsProvider.notifier);
      notifier.setFilterDateRange(
          DateTimeRange(start: DateTime(2026, 12, 5), end: DateTime(2026, 12, 10)));
      expect(notifier.getFilteredTransactions().map((t) => t.id), unorderedEquals([2, 3]));
    });

    test('the tag filter reads the stored Tags field as well as hashtags in the text', () {
      final rows = [
        row(1, DateTime(2026, 12, 4), tags: 'Trip, work'),
        row(2, DateTime(2026, 12, 4), title: 'Lunch #trip'),
        row(3, DateTime(2026, 12, 4), tags: 'home'),
      ];
      final c = container(rows);
      final notifier = c.read(transactionsProvider.notifier);
      notifier.setSelectedTags(['trip']);
      expect(notifier.getFilteredTransactions().map((t) => t.id), unorderedEquals([1, 2]));
      expect(transactionTags(rows.first), ['trip', 'work']);
    });

    test('the Excel export keeps the ledger filters and whole calendar days, and counts each split once', () {
      final rows = [
        row(1, DateTime(2026, 12, 4), tags: 'Trip'),
        row(2, DateTime(2026, 12, 10, 18, 30), tags: 'trip'), // late on the last chosen day
        row(3, DateTime(2026, 12, 11), tags: 'trip'), // the day after
        row(4, DateTime(2026, 12, 5), tags: 'home'), // another tag
        row(5, DateTime(2026, 12, 6), tags: 'trip').copyWith(accountId: 2),
        row(6, DateTime(2026, 12, 6), tags: 'trip').copyWith(accountId: 3), // not a selected account
        row(7, DateTime(2026, 12, 7), tags: 'trip').copyWith(parentId: 2), // a split part
      ];
      final notifier = container(rows).read(transactionsProvider.notifier);
      notifier.setFilterAccounts([1, 2]);
      notifier.setSelectedTags(['trip']);
      final exported = notifier.excelExportTransactions(
          dateRange: DateTimeRange(start: DateTime(2026, 12, 4), end: DateTime(2026, 12, 10)));
      expect(exported.map((t) => t.id), [2, 5, 1]);
      expect(ExcelExportHelper.transactionRows(exported, const {}, const {}), hasLength(3));
      // No range chosen: the ledger filters alone decide.
      expect(notifier.excelExportTransactions().map((t) => t.id), [3, 2, 5, 1]);
    });

    test('a payment saved as an expense into a card shows in the card sheet and the ledger filtered by that card', () async {
      // Saved the way the form saves it: an expense in the Credit Card Payment category with the card as destination.
      await dao.insertTransaction(entry('Card bill', 2000, 'expense',
          cat: cardPaymentCategory, to: card, date: DateTime(2026, 12, 5),
          note: 'Credit Card Payment to target account ID: $card (Card). Dec'));
      await dao.insertTransaction(entry('Phone', 3000, 'expense',
          account: card, cat: other, date: DateTime(2026, 12, 6)));
      await dao.insertTransaction(entry('Lunch', 150, 'expense', date: DateTime(2026, 12, 7)));
      final saved = await dao.getAllTransactions();
      expect(saved.firstWhere((t) => t.title == 'Card bill').type, 'expense');

      final sheet = cardSheetMonthRows(saved, {card}, DateTime(2026, 12, 1), card);
      expect(sheet.map((t) => t.title), unorderedEquals(['Card bill', 'Phone']));
      expect(cardSheetMonthRows(saved, {card}, DateTime(2026, 11, 1), null), isEmpty);

      final c = ProviderContainer(overrides: [
        accountsProvider.overrideWith((_) => TestAccounts([
              Account(id: bank, name: 'Bank', type: 'Bank', balance: 0, icon: 'x', color: '#000000', isShared: false, createdAt: created),
              Account(id: card, name: 'Card', type: 'Credit Card', balance: 0, icon: 'x', color: '#000000', isShared: false, createdAt: created),
            ])),
        transactionsProvider.overrideWith((ref) => TestTransactions(ref, saved)),
      ]);
      addTearDown(c.dispose);
      final notifier = c.read(transactionsProvider.notifier);
      notifier.setFilterAccounts([card]);
      expect(notifier.getFilteredTransactions().map((t) => t.title),
          unorderedEquals(['Card bill', 'Phone']));
    });

    test('CSV export keeps every selected account and no other', () async {
      await dao.insertTransaction(entry('Bank buy', 10, 'expense', account: bank));
      await dao.insertTransaction(entry('Cash buy', 20, 'expense', account: cash));
      await dao.insertTransaction(entry('Card buy', 30, 'expense', account: card, cat: other));
      final csv = const CsvToListConverter(shouldParseNumbers: false)
          .convert(await LedgerCsv.build(db, accountIds: {bank, cash}));
      final titles = [for (final r in csv.sublist(csv.indexWhere((r) => r.isNotEmpty && r.first == 'Date') + 1)) r[1]];
      expect(titles, unorderedEquals(['Bank buy', 'Cash buy']));
      final closing = csv.firstWhere((r) => r.isNotEmpty && r.first == 'Closing Balance:')[1];
      // Bank 50,000.00 - 10.00 and Cash 2,000.50 - 20.00.
      expect(closing, '51970.50');
    });
  });

  group('No. 37 38 39 bulk rows follow the single-edit rules', () {
    test('changing a transfer to an expense clears the generated note and the destination', () async {
      final id = await dao.insertTransaction(entry('Move', 300, 'transfer',
          to: cash, note: 'Transfer to target account ID: $cash (Cash). rent top-up'));
      final saved = (await dao.getTransaction(id))!;
      final mapped = bulkRowTransaction(saved,
          accountId: saved.accountId, categoryId: food, title: saved.title, amount: saved.amount,
          type: 'expense', date: saved.date, note: saved.note, recurrence: 'none',
          isPrivate: false, transferToAccountId: null);
      expect(mapped.note, 'rent top-up');
      expect(mapped.transferToAccountId, isNull);
      expect(LedgerRules.destinationOf(mapped.type, mapped.transferToAccountId, mapped.note), isNull);
      await dao.updateBatch([mapped], [saved]);
      final stored = (await dao.getTransaction(id))!;
      expect(stored.type, 'expense');
      expect(stored.effectiveDestinationAccountId, isNull);
      // 50,000 less 300 to cash became 50,000 less 300 spent: cash gives its 300 back.
      expect(await balance(cash), 200050);
      expect(await balance(bank), 4970000);
      await expectBalancesMatchLedger();
    });

    test('an unchanged row keeps its generated note', () async {
      final id = await dao.insertTransaction(entry('Move', 300, 'transfer',
          to: cash, note: 'Transfer to target account ID: $cash (Cash). keep'));
      final saved = (await dao.getTransaction(id))!;
      final mapped = bulkRowTransaction(saved,
          accountId: saved.accountId, categoryId: saved.categoryId, title: saved.title,
          amount: saved.amount, type: 'transfer', date: saved.date, note: saved.note,
          recurrence: 'none', isPrivate: false, transferToAccountId: cash);
      expect(mapped, saved);
    });

    test('bulk change category refuses Credit Card Payment and clears the old subcategory', () async {
      final id = await dao.insertTransaction(entry('Snack', 10, 'expense').copyWith(subcategoryId: rent));
      final saved = (await dao.getTransaction(id))!;
      expect(saved.subcategoryId, rent);
      await expectLater(dao.bulkChangeCategory([saved], cardPaymentCategory), throwsStateError);
      expect((await dao.getTransaction(id))!.categoryId, food);
      await dao.bulkChangeCategory([saved], other);
      final changed = (await dao.getTransaction(id))!;
      expect(changed.categoryId, other);
      expect(changed.subcategoryId, isNull);
    });

    test('bulk add refuses income in an expense category and the reverse, and stores nothing', () async {
      await expectLater(
          dao.insertBatch([
            entry('Fine', 10, 'expense'),
            entry('Pay', 500, 'income', cat: food),
          ]),
          throwsStateError);
      await expectLater(
          dao.insertBatch([entry('Lunch', 10, 'expense', cat: salary)]), throwsStateError);
      expect(await db.query('transaction_log'), isEmpty);
      await dao.insertBatch([
        entry('Lunch', 10, 'expense', cat: food),
        entry('Pay', 500, 'income', cat: salary),
        entry('Gift', 20, 'income', cat: other),
      ]);
      expect((await db.query('transaction_log')).length, 3);
    });

    test('bulk edit cannot move a row to a category of the other type', () async {
      final id = await dao.insertTransaction(entry('Lunch', 10, 'expense'));
      final saved = (await dao.getTransaction(id))!;
      await expectLater(
          dao.updateBatch([saved.copyWith(type: 'income')], [saved]), throwsStateError);
      await expectLater(
          dao.updateBatch([saved.copyWith(categoryId: salary)], [saved]), throwsStateError);
      expect(await dao.getTransaction(id), saved);
      await dao.updateBatch([saved.copyWith(title: 'Lunch out')], [saved]);
      expect((await dao.getTransaction(id))!.title, 'Lunch out');
    });

    test('an old row that already breaks the rule can still be renamed', () async {
      final id = await dao.insertTransaction(entry('Pay', 500, 'income', cat: salary));
      await db.update('transaction_log', {'category_id': food}, where: 'id = ?', whereArgs: [id]);
      final saved = (await dao.getTransaction(id))!;
      await dao.updateBatch([saved.copyWith(title: 'Pay (Dec)')], [saved]);
      expect((await dao.getTransaction(id))!.title, 'Pay (Dec)');
    });

    test('bulk rows cannot use a category that fits the other type', () {
      // The screen offers only fitting categories; this is the rule it uses.
      expect(categoryFitsRowType(categoryOfType('expense'), 'income'), isFalse);
      expect(categoryFitsRowType(categoryOfType('income'), 'income'), isTrue);
      expect(categoryFitsRowType(categoryOfType('both'), 'expense'), isTrue);
      expect(categoryFitsRowType(categoryOfType('person'), 'income'), isTrue);
    });
  });

  group('No. 101 recurrence end dates', () {
    test('an end date before the start date is refused when saving and when editing', () async {
      await expectLater(
          dao.insertTransaction(entry('Rent', 100, 'expense', recurrence: 'monthly', end: DateTime(2026, 12, 1))),
          throwsStateError);
      final id = await dao.insertTransaction(entry('Rent', 100, 'expense', recurrence: 'monthly'));
      final saved = (await dao.getTransaction(id))!;
      await expectLater(
          dao.updateTransaction(saved.copyWith(recurrenceEndDate: DateTime(2026, 11, 1)), saved),
          throwsStateError);
      await dao.updateTransaction(saved.copyWith(recurrenceEndDate: DateTime(2027, 1, 1)), saved);
      expect((await dao.getTransaction(id))!.recurrenceEndDate, DateTime(2027, 1, 1));
    });
  });

  group('No. 72 alerts are checked per split part', () {
    test('an unsplit expense is checked once, a split part by part', () {
      expect(alertTargets(7, 100, null), [(categoryId: 7, amount: 100.0)]);
      expect(alertTargets(7, 100, const []), [(categoryId: 7, amount: 100.0)]);
      final parts = alertTargets(7, 100, [
        {'categoryId': 1, 'amount': 60.0},
        {'categoryId': 2, 'amount': 40},
      ]);
      expect(parts, [(categoryId: 1, amount: 60.0), (categoryId: 2, amount: 40.0)]);
    });
  });

  group('No. 82 account failures are told plainly', () {
    test('a failed account action shows a plain sentence and keeps the detail out of the message', () async {
      final accounts = AccountsNotifier();
      addTearDown(accounts.dispose);
      await db.execute('DROP TABLE account');
      expect(await accounts.archiveAccount(bank), isFalse);
      expect(accounts.state.errorMessage, 'Could not archive the account. Please try again.');
      await accounts.loadAccounts();
      expect(accounts.state.errorMessage, 'Could not load the accounts. Please try again.');
      expect(accounts.state.errorMessage, isNot(contains('no such table')));
    });
  });

  test('card payments stay in the category the form saved and are internal moves', () async {
    final id = await dao.insertTransaction(entry('Card bill', 2000, 'expense',
        cat: cardPaymentCategory, to: card));
    final saved = (await dao.getTransaction(id))!;
    expect(await CategoryRules.isCardPaymentId(db, saved.categoryId), isTrue);
    expect(LedgerRules.isInternal(saved.type, saved.transferToAccountId, saved.note), isTrue);
  });
}
