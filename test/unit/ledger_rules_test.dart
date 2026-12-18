import 'dart:io';
import 'dart:convert';
import 'package:flutter/widgets.dart' show BuildContext;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:money_manager/providers/transactions_provider.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' hide Transaction;
import 'package:money_manager/core/agent/execution_plan.dart';
import 'package:money_manager/core/agent/financial_brain.dart';
import 'package:money_manager/core/agent/metrics_engine.dart';
import 'package:money_manager/core/agent/retriever.dart';
import 'package:money_manager/core/analytics/recurrence_engine.dart';
import 'package:money_manager/core/backup/backup_service.dart';
import 'package:money_manager/core/database/category_rules.dart';
import 'package:money_manager/core/database/daos/account_dao.dart';
import 'package:money_manager/core/database/daos/category_dao.dart';
import 'package:money_manager/core/database/daos/transaction_dao.dart';
import 'package:money_manager/core/database/database.dart';
import 'package:money_manager/core/finance/input_rules.dart';
import 'package:money_manager/core/finance/ledger_rules.dart';
import 'package:money_manager/models/account.dart';
import 'package:money_manager/models/category.dart';
import 'package:money_manager/models/transaction.dart';
import 'package:money_manager/pages/transactions/bulk_transaction_screen.dart';

/// Day 2 (#2 #3 #4 #7 #8 #11 #15 #16 #40 #46 #47 #48 #49 #53 #100, NEW-002).
/// One reusable ledger fixture with disposable INR data; every amount is
/// checked in paise, and live balances must equal a full recalculation.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Database db;
  late TransactionDao dao;
  late AccountDao accounts;
  late int bank, card, cash;
  late int food, rent, other, salary, cardPaymentCategory;
  final today = DateTime(2026, 12, 15);

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  Future<void> schema() async {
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
  }

  Future<int> category(String name, String type, {int system = 0}) => db.insert('category', {
        'name': name, 'icon': 'x', 'color': '000000', 'type': type,
        'is_default': 1, 'is_system': system,
      });

  Transaction entry(String title, double amount, String type,
          {int? account, int? cat, DateTime? date, String? note, int? to,
          bool budget = true, String recurrence = 'none'}) =>
      Transaction(
        accountId: account ?? bank, categoryId: cat ?? food, title: title,
        amount: amount, type: type, date: date ?? DateTime(2026, 12, 10),
        note: note, transferToAccountId: to, isBudgetIncluded: budget,
        recurrence: recurrence, isPrivate: false, createdAt: today,
      );

  /// Paise per account, straight from the stored balance.
  Future<List<int>> live() async => [
        for (final id in [bank, card, cash])
          (await db.query('account', where: 'id = ?', whereArgs: [id])).single['balance_minor'] as int
      ];

  /// The invariant behind #40: live balances equal a full recalculation.
  Future<void> expectLedger(int bankMinor, int cardMinor, int cashMinor) async {
    final liveBalances = await live();
    expect(liveBalances, [bankMinor, cardMinor, cashMinor]);
    await AppDatabase.instance.recalculateAllBalances(db);
    expect(await live(), liveBalances, reason: 'recalculation must match live balances');
  }

  Future<int> one(String sql) async =>
      ((await db.rawQuery(sql)).single.values.first as num?)?.toInt() ?? 0;

  /// The fixture: salary, expense, 3-part split, card purchase, card payment
  /// by column, two legacy card notes, a legacy note-only transfer, and a
  /// budget-excluded expense.
  Future<int> seed() async {
    await dao.insertTransaction(entry('Salary', 30000, 'income', cat: salary));
    await dao.insertTransaction(entry('Groceries', 1250.75, 'expense'));
    final splitId = await dao.insertTransaction(
      entry('Weekly shop', 900.10, 'expense'),
      splits: [
        {'categoryId': food, 'amount': 500.05},
        {'categoryId': rent, 'amount': 300.00},
        {'categoryId': other, 'amount': 100.05},
      ],
    );
    await dao.insertTransaction(entry('Phone', 3000, 'expense', account: card, cat: other));
    await dao.insertTransaction(
        entry('Card bill', 2000, 'expense', cat: cardPaymentCategory, to: card));
    await dao.insertTransaction(entry('Card bill (form note)', 500, 'expense',
        cat: cardPaymentCategory,
        note: 'Credit Card Payment to target account ID: $card (Card). part'));
    await dao.insertTransaction(entry('Card bill (old note)', 100, 'expense',
        cat: cardPaymentCategory, note: 'Credit Card payment to account ID: $card'));
    await dao.insertTransaction(entry('To cash', 300, 'transfer',
        note: 'Transfer to target account ID: $cash (Cash).'));
    await dao.insertTransaction(entry('Gift', 60, 'expense', cat: other, budget: false));
    return splitId;
  }

  setUp(() async {
    db = await databaseFactory.openDatabase(inMemoryDatabasePath);
    AppDatabase.setMockDatabase(db);
    await schema();
    dao = TransactionDao();
    accounts = AccountDao();
    food = await category('Food', 'expense');
    rent = await category('Rent', 'expense');
    other = await category('Other', 'both');
    salary = await category('Salary', 'income');
    cardPaymentCategory = await category('Credit Card Payment', 'expense', system: 1);
    Account account(String name, String type, double balance) => Account(
          name: name, type: type, balance: balance, icon: 'x', color: '#000000',
          isShared: false, createdAt: today);
    bank = await accounts.insertAccount(account('Bank', 'Bank', 50000));
    card = await accounts.insertAccount(account('Card', 'Credit Card', 0));
    cash = await accounts.insertAccount(account('Cash', 'Cash', 2000.50));
  });

  tearDown(() => db.close());

  test('#40 live and recalculated balances agree for every note format (INR, to the paise)', () async {
    await seed();
    // Bank 50,000.00 + 30,000.00 - 1,250.75 - 900.10 - 2,000 - 500 - 100 - 300 - 60 = 74,889.15
    // Card -3,000 + 2,000 + 500 + 100 = -400.00 ; Cash 2,000.50 + 300 = 2,300.50
    await expectLedger(7488915, -40000, 230050);
  });

  test('#7 #8 totals count each split purchase once and ignore card payments and transfers', () async {
    await seed();
    final spending = await one('''SELECT SUM(r.amount_minor) FROM ${LedgerRules.totalRows} r
        WHERE ${LedgerRules.spending('r')}''');
    // 1,250.75 + 900.10 + 3,000 + 60 = 5,210.85 (card payments 2,600 and the transfer excluded)
    expect(spending, 521085);
    final income = await one('''SELECT SUM(r.amount_minor) FROM ${LedgerRules.totalRows} r
        WHERE ${LedgerRules.income('r')}''');
    expect(income, 3000000);
  });

  test('#7 category figures use split parts and add up to the total', () async {
    await seed();
    final rows = await db.rawQuery('''SELECT r.category_id AS c, SUM(r.amount_minor) AS m
        FROM ${LedgerRules.categoryRows} r WHERE ${LedgerRules.spending('r')} GROUP BY r.category_id''');
    final byCategory = {for (final r in rows) r['c'] as int: r['m'] as int};
    expect(byCategory[food], 125075 + 50005);
    expect(byCategory[rent], 30000);
    expect(byCategory[other], 300000 + 6000 + 10005);
    expect(byCategory.values.fold<int>(0, (a, b) => a + b), 521085,
        reason: 'category spending must equal total spending to the paise');
  });

  test('R3 budget-excluded rows stay out of budget figures only', () async {
    await seed();
    final budget = await one('''SELECT SUM(r.amount_minor) FROM ${LedgerRules.categoryRows} r
        WHERE ${LedgerRules.spending('r')} AND r.is_budget_included = 1''');
    expect(budget, 521085 - 6000);
  });

  test('#15 a split is saved completely or not at all; parts follow the parent', () async {
    final id = await seed();
    final parent = (await dao.getTransaction(id))!;
    await expectLater(
      dao.updateTransaction(parent.copyWith(amount: 900.10), parent, splits: [
        {'categoryId': food, 'amount': 500.00},
        {'categoryId': rent, 'amount': 400.09},
      ]),
      throwsStateError,
    );
    expect((await dao.getParts(id)).map((p) => p.amountMinorUnits), [50005, 30000, 10005]);
    // Budget flag and date are copied to the parts.
    final moved = parent.copyWith(isBudgetIncluded: false, date: DateTime(2026, 12, 11));
    await dao.updateTransaction(moved, parent);
    final parts = await dao.getParts(id);
    expect(parts.every((p) => !p.isBudgetIncluded && p.date == DateTime(2026, 12, 11)), isTrue);
    // A new split replaces the old parts in the same database transaction.
    await dao.updateTransaction(moved, moved, splits: [
      {'categoryId': food, 'amount': 900.10},
    ]);
    expect((await dao.getParts(id)).length, 1);
    await expectLater(
      dao.updateTransaction(moved.copyWith(amount: 1000), moved),
      throwsStateError,
      reason: 'changing the amount of a split needs a new split',
    );
  });

  test('#16 undo returns the split with all its parts, the same ids and balances', () async {
    final id = await seed();
    final before = await db.query('transaction_log', orderBy: 'id');
    final deleted = (await dao.deleteCapturing(id))!;
    expect(deleted.parts.length, 3);
    expect(await dao.getParts(id), isEmpty);
    await dao.restoreDeleted(deleted);
    expect(await db.query('transaction_log', orderBy: 'id'), before);
    await expectLedger(7488915, -40000, 230050);
  });

  test('#4 a deleted automatic occurrence stays deleted; undo restores exactly one', () async {
    final templateId = await dao.insertTransaction(entry('Gym', 100, 'expense',
        date: DateTime(2026, 9, 1), recurrence: 'monthly'));
    expect(await dao.postDueRecurrences(today), isTrue);
    final posted = await db.query('transaction_log',
        where: 'recurrence_template_id = ?', whereArgs: [templateId], orderBy: 'date');
    expect(posted.length, 3);
    final last = posted.last;
    final deleted = (await dao.deleteCapturing(last['id'] as int))!;
    expect(await dao.postDueRecurrences(today), isFalse, reason: 'must not repost');
    expect(await one("SELECT COUNT(*) FROM transaction_log WHERE recurrence_template_id = $templateId"), 2);
    // The deletion corrects the balance and a later load does not move it again.
    expect((await live())[0], 5000000 - 30000);
    await dao.restoreDeleted(deleted);
    final restored = (await db.query('transaction_log', where: 'id = ?', whereArgs: [last['id']])).single;
    expect(restored['recurrence_template_id'], templateId);
    expect(restored['recurrence_scheduled_date'], last['recurrence_scheduled_date']);
    expect(await dao.postDueRecurrences(today), isFalse);
    expect(await one("SELECT COUNT(*) FROM transaction_log WHERE recurrence_template_id = $templateId"), 3);
    // 50,000 - 100 (template) - 3 x 100
    expect((await live())[0], 5000000 - 40000);
  });

  test('#4 deleting one occurrence blocks only that one; later ones still post; undo restores it', () async {
    final templateId = await dao.insertTransaction(entry('Gym', 100, 'expense',
        date: DateTime(2026, 9, 1), recurrence: 'monthly'));
    await dao.postDueRecurrences(today); // Oct 1, Nov 2, Dec 1
    final middle = (await db.query('transaction_log',
        where: 'recurrence_template_id = ? AND recurrence_scheduled_date = ?',
        whereArgs: [templateId, '2026-11-02'])).single;
    final deleted = (await dao.deleteCapturing(middle['id'] as int))!;
    // Two months later the next occurrences post; the deleted one does not return.
    expect(await dao.postDueRecurrences(DateTime(2027, 2, 15)), isTrue);
    final dates = (await db.query('transaction_log',
            columns: ['recurrence_scheduled_date'],
            where: 'recurrence_template_id = ?', whereArgs: [templateId],
            orderBy: 'recurrence_scheduled_date'))
        .map((r) => r['recurrence_scheduled_date']).toList();
    expect(dates, ['2026-10-01', '2026-12-01', '2027-01-04', '2027-02-01']);
    await dao.restoreDeleted(deleted);
    expect(await dao.postDueRecurrences(DateTime(2027, 2, 15)), isFalse);
    expect(await one("SELECT COUNT(*) FROM transaction_log WHERE recurrence_template_id = $templateId"), 5);
    // 50,000 - template 100 - 5 occurrences x 100
    expect((await live())[0], 5000000 - 60000);
  });

  test('ordinary user notes are never read as generated payment metadata', () async {
    await dao.insertTransaction(entry('Rent', 500, 'expense',
        note: 'Rent payment to landlord, account ID: $card'));
    await dao.insertTransaction(entry('Cab', 200, 'expense',
        note: 'Credit Card payment idea, Transfer to target account ID is a phrase'));
    expect(LedgerRules.destinationOf('expense', null, 'Rent payment to landlord, account ID: 2'), isNull);
    expect(LedgerRules.isInternal('expense', null, 'see Credit Card payment to me'), isFalse);
    // The generated text typed in the middle of a note is still a user note.
    const midText = 'Re: Credit Card Payment to target account ID: 2 was wrong';
    expect(LedgerRules.destinationOf('expense', null, midText), isNull);
    await dao.insertTransaction(entry('Oops', 40, 'expense', note: midText));
    final spending = await one('''SELECT SUM(r.amount_minor) FROM ${LedgerRules.totalRows} r
        WHERE ${LedgerRules.spending('r')}''');
    expect(spending, 74000, reason: 'all ordinary expenses count as spending');
    expect((await live())[1], 0, reason: 'the card was not credited');
    await expectLedger(4926000, 0, 200050);
  });

  test('#2 a transfer or card payment without a destination is rejected', () async {
    await expectLater(dao.insertTransaction(entry('Move', 10, 'transfer')), throwsStateError);
    await expectLater(
        dao.insertTransaction(entry('Bill', 10, 'expense', cat: cardPaymentCategory)),
        throwsStateError);
    await dao.insertTransaction(entry('Bill', 10, 'expense', cat: cardPaymentCategory, to: card));
    expect(await one('SELECT COUNT(*) FROM transaction_log'), 1);
  });

  test('#3 an unchanged bulk row keeps the card link, tags, subcategory, budget flag and recurrence end', () async {
    final id = await dao.insertTransaction(entry('Card bill', 2000, 'expense',
        cat: cardPaymentCategory, to: card, budget: false)
        .copyWith(tags: 'bill', subcategoryId: food));
    final saved = (await dao.getTransaction(id))!;
    final mapped = bulkRowTransaction(saved,
        accountId: saved.accountId, categoryId: saved.categoryId, title: saved.title,
        amount: saved.amount, type: saved.type, date: saved.date, note: saved.note,
        recurrence: saved.recurrence, isPrivate: saved.isPrivate,
        transferToAccountId: null /* the screen has no card field */);
    expect(mapped, saved);
    await dao.updateBatch([mapped], [saved]);
    expect(await dao.getTransaction(id), saved);
    await expectLedger(4800000, 200000, 200050);
    // A new row gets no destination.
    expect(bulkRowTransaction(null, accountId: bank, categoryId: food, title: 'x', amount: 1,
        type: 'expense', date: today, note: null, recurrence: 'none', isPrivate: false,
        transferToAccountId: card).transferToAccountId, isNull);
  });

  test('#4 upgrade: deleting an old-build occurrence (no recurrence link) does not repost it', () async {
    final templateId = await dao.insertTransaction(entry('Rent share', 100, 'expense',
        date: DateTime(2026, 9, 1), recurrence: 'monthly'));
    // v14-style rows: identifying note, no link columns
    for (final date in ['2026-10-01', '2026-11-02', '2026-12-01']) {
      await db.insert('transaction_log', {
        'account_id': bank, 'category_id': food, 'title': 'Rent share', 'amount': 100.0,
        'amount_minor': 10000, 'type': 'expense', 'date': date,
        'note': 'Auto-posted recurring instance of "Rent share".',
        'created_at': '2026-12-01',
      });
    }
    expect(await dao.postDueRecurrences(today), isFalse, reason: 'old rows are honoured');
    final last = (await db.query('transaction_log', where: "date = '2026-12-01' AND recurrence_template_id IS NULL AND parent_id IS NULL AND id != ?", whereArgs: [templateId])).single;
    await dao.deleteCapturing(last['id'] as int);
    expect(await dao.postDueRecurrences(today), isFalse, reason: 'must not repost');
  });

  test('#49 bulk category change accepts only valid categories and never touches split rows', () async {
    final groceries = await dao.insertTransaction(entry('Groceries', 10, 'expense'));
    final pay = await dao.insertTransaction(entry('Pay', 10, 'income', cat: salary));
    final splitId = await dao.insertTransaction(entry('Shop', 10, 'expense'), splits: [
      {'categoryId': food, 'amount': 4.00},
      {'categoryId': rent, 'amount': 6.00},
    ]);
    final groceryTx = (await dao.getTransaction(groceries))!;
    final payTx = (await dao.getTransaction(pay))!;
    final splitTx = (await dao.getTransaction(splitId))!;
    await db.update('category', {'is_archived': 1}, where: 'id = ?', whereArgs: [rent]);
    final transferCategory = await CategoryRules.ensureTransferCategory(db);
    // archived, transfer, income-only for an expense, and split rows are all refused
    await expectLater(dao.bulkChangeCategory([groceryTx], rent), throwsStateError);
    await expectLater(dao.bulkChangeCategory([groceryTx], transferCategory), throwsStateError);
    await expectLater(dao.bulkChangeCategory([groceryTx], salary), throwsStateError);
    await expectLater(dao.bulkChangeCategory([groceryTx, splitTx], other), throwsStateError);
    expect((await dao.getTransaction(groceries))!.categoryId, food, reason: 'all or nothing');
    await dao.bulkChangeCategory([groceryTx], other);
    expect((await dao.getTransaction(groceries))!.categoryId, other);
    await dao.bulkChangeCategory([payTx], other); // "both" fits income too
    expect((await dao.getTransaction(pay))!.categoryId, other);
  });

  test('#53 the card payment category is protected and found by flag, not by name', () async {
    await db.update('category', {'is_system': 0, 'is_archived': 1}, where: 'id = ?', whereArgs: [cardPaymentCategory]);
    await CategoryRules.ensureSystemCategories(db);
    final row = (await db.query('category', where: 'id = ?', whereArgs: [cardPaymentCategory])).single;
    expect((row['is_system'], row['is_archived']), (1, 0));
    final category = Category.fromMap(row);
    expect(CategoryRules.isCardPayment(category), isTrue);
    await expectLater(
        CategoryDao().updateCategory(category.copyWith(name: 'Bills')), throwsException);
    await expectLater(CategoryDao().deleteCategory(cardPaymentCategory), throwsA(anything));
  });

  test('#53 upgrade: an old database keeps its balances and gains the protected category', () async {
    // An old build: the category is unflagged and lower-case, and a card payment
    // exists with only the old note format (no destination column).
    await db.update('category', {'is_system': 0, 'name': 'credit card payment'},
        where: 'id = ?', whereArgs: [cardPaymentCategory]);
    await db.insert('transaction_log', {
      'account_id': bank, 'category_id': cardPaymentCategory, 'title': 'Old card bill',
      'amount': 100.0, 'amount_minor': 10000, 'type': 'expense',
      'date': '2026-12-10T00:00:00.000', 'note': 'Credit Card payment to account ID: $card',
      'created_at': '2026-12-10T00:00:00.000',
    });
    await AppDatabase.instance.recalculateAllBalances(db);
    final before = await live();
    expect(before, [5000000 - 10000, 10000, 200050]);

    await CategoryRules.protectCardPaymentCategory(db);
    final row = (await db.query('category', where: 'id = ?', whereArgs: [cardPaymentCategory])).single;
    expect((row['is_system'], row['is_archived'], row['name']), (1, 0, 'Credit Card Payment'));
    expect(CategoryRules.isCardPayment(Category.fromMap(row)), isTrue);
    expect((await db.query('category', where: "LOWER(name) = 'credit card payment'")).length, 1,
        reason: 'the existing category is flagged, never duplicated');

    // An old build also let the category be renamed; its payments still credit the card.
    await db.update('category', {'is_system': 0, 'name': 'Bills'},
        where: 'id = ?', whereArgs: [cardPaymentCategory]);
    await AppDatabase.instance.recalculateAllBalances(db);
    expect(await live(), before, reason: 'stored balances are not moved by the upgrade');

    // A database that never had the category gets none created.
    await db.delete('category', where: 'id = ?', whereArgs: [cardPaymentCategory]);
    await CategoryRules.protectCardPaymentCategory(db);
    expect((await db.query('category', where: "LOWER(name) LIKE '%card payment%'")), isEmpty);
  });

  test('#10 assistant totals and category shares use the same ledger rules as the screens', () async {
    await seed();
    final data = await DatabaseRetriever.retrieve(ExecutionPlan.empty());
    final context = await MetricsEngine().execute(
        FinancialContext.initial('totals', ExecutionPlan.empty(), data));
    final m = context.metrics;

    // Same figures as the SQL ledger rules: 5,210.85 spent, 30,000.00 earned.
    expect(m['totalExpense'] as double, closeTo(5210.85, 0.001));
    expect(m['totalIncome'] as double, closeTo(30000.00, 0.001));
    final shares = (m['categoryShares'] as Map).values.cast<double>();
    expect(shares.fold<double>(0, (a, b) => a + b), closeTo(5210.85, 0.001),
        reason: 'category shares use split parts and add up to the total');
    // Card payments and transfers stay listed for search but are not counted.
    final titles = data.transactions.map((r) => r['title']).toList();
    expect(titles, containsAll(['Card bill', 'To cash']));
    expect(m['transactionCount'], 5); // salary, groceries, weekly shop, phone, gift
  });

  test('NEW-002 debt and savings entries use Other, not the id-8 category', () async {
    final id = await CategoryRules.otherOrUncategorized(db, 'expense');
    expect(id, other);
    expect(await CategoryRules.otherOrUncategorized(db, 'income'), other);
    await db.update('category', {'is_archived': 1}, where: 'id = ?', whereArgs: [other]);
    final fallback = await CategoryRules.otherOrUncategorized(db, 'expense');
    expect(fallback, isNot(other));
  });

  test('#11 CSV export leaves split parts out and a restore keeps balances and totals', () async {
    await seed();
    final service = BackupService.instance;
    final folder = await Directory.systemTemp.createTemp('day2_csv_');
    final path = '${folder.path}/source.db';
    await db.execute('VACUUM INTO ?', [path]);
    final persisted = await databaseFactory.openDatabase(path);
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    messenger.setMockMethodCallHandler(channel, (_) async => folder.path);
    final String csv;
    try {
      AppDatabase.setMockDatabase(persisted);
      csv = await service.exportDataToCsv();
    } finally {
      AppDatabase.setMockDatabase(db);
      messenger.setMockMethodCallHandler(channel, null);
      await persisted.close();
      await folder.delete(recursive: true);
    }
    expect(csv.contains('(Split)'), isFalse);
    await service.importDataFromCsv(csv);
    expect(await one('SELECT COUNT(*) FROM transaction_log WHERE parent_id IS NOT NULL'), 0);
    expect(await live(), [7488915, -40000, 230050]);
    final spending = await one('''SELECT SUM(r.amount_minor) FROM ${LedgerRules.totalRows} r
        WHERE ${LedgerRules.spending('r')}''');
    expect(spending, 521085);
  });

  test('#5 CSV and JSON exports hold the recorded row and leave out the Upcoming occurrence', () async {
    final n = DateTime.now();
    final day = DateTime(n.year, n.month, n.day);
    await dao.insertTransaction(entry('UAT_Rent', 100, 'expense', date: day, recurrence: 'monthly'));

    final folder = await Directory.systemTemp.createTemp('day2_export_');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    messenger.setMockMethodCallHandler(channel, (_) async => folder.path);
    final container = ProviderContainer();
    try {
      final notifier = container.read(transactionsProvider.notifier);
      await notifier.loadTransactions();
      final state = container.read(transactionsProvider);
      final upcoming = state.projectedTransactions.where((t) => (t.id ?? 0) < 0).toList();
      expect(state.transactions.length, 1, reason: 'one recorded row');
      expect(upcoming, isNotEmpty, reason: 'the fixture really has Upcoming occurrences');

      await notifier.exportTransactionsToCsv(_Unmounted());
      await notifier.exportTransactionsToJson(_Unmounted());
      final csv = await File('${folder.path}/money_manager_transactions.csv').readAsString();
      final json = jsonDecode(await File('${folder.path}/money_manager_transactions.json').readAsString()) as List;

      String ymd(DateTime d) => d.toIso8601String().substring(0, 10);
      final dataRows = csv.split(RegExp(r'\r?\n')).where((l) => RegExp(r'^\d{4}-\d\d-\d\d,').hasMatch(l)).toList();
      expect(dataRows.length, 1, reason: 'CSV: only the recorded row');
      expect(dataRows.single, startsWith('${ymd(day)},UAT_Rent,-100'));
      expect(json.length, 1, reason: 'JSON: only the recorded row');
      expect((json.single as Map)['title'], 'UAT_Rent');
      expect((json.single as Map)['date'], ymd(day));
      for (final up in upcoming) {
        expect(csv.contains(ymd(up.date)), isFalse, reason: 'CSV has no ${ymd(up.date)}');
        expect(jsonEncode(json).contains(ymd(up.date)), isFalse, reason: 'JSON has no ${ymd(up.date)}');
      }
      expect(csv.contains('(Projected)'), isFalse);
      expect(jsonEncode(json).contains('(Projected)'), isFalse);
    } finally {
      container.dispose();
      messenger.setMockMethodCallHandler(channel, null);
      await folder.delete(recursive: true);
    }
  });

  test('#46 the generated destination text is removed when a note is loaded', () {
    expect(InputRules.userNote('Transfer to target account ID: 3 (Cash). rent share'), 'rent share');
    expect(InputRules.userNote('Credit Card Payment to target account ID: 2 (HDFC (Gold)). x'), 'x');
    expect(InputRules.userNote('plain note'), 'plain note');
    expect(LedgerRules.destinationOf('expense', null, 'Credit Card Payment to target account ID: 10'), 10);
    expect(LedgerRules.destinationOf('expense', null, 'Credit Card Payment to target account ID: 1'), 1);
  });

  test('#47 amounts accept digits with two decimals only and are exact in paise', () {
    for (final bad in ['', 'NaN', 'Infinity', '1e-5', '0.00', '0', '-5', '1.234', '1,5', '9999999999999']) {
      expect(InputRules.amountError(bad), isNotNull, reason: bad);
    }
    expect(InputRules.amountError('250.5'), isNull);
    expect(InputRules.minorUnits('1250.75'), 125075);
    expect(InputRules.minorUnits('0.07'), 7);
    expect(InputRules.minorUnits('19.99'), 1999);
  });

  test('#48 date limits always contain the saved value and keep moving', () {
    final now = DateTime(2026, 12, 15);
    final old = InputRules.dateLimits(DateTime(1999, 3, 4), today: now);
    expect(old.first.isAfter(DateTime(1999, 3, 4)), isFalse);
    final far = InputRules.dateLimits(DateTime(2099, 1, 1), today: now);
    expect(far.last.isBefore(DateTime(2099, 1, 1)), isFalse);
    expect(InputRules.dateLimits(null, today: DateTime(2040, 1, 1)).last.year, 2060);
  });

  test('#100 holiday adjustment never lands on a weekend, New Year or Christmas', () {
    bool working(DateTime d) =>
        d.weekday != DateTime.saturday && d.weekday != DateTime.sunday &&
        !(d.month == 1 && d.day == 1) && !(d.month == 12 && d.day == 25);
    expect(RecurrenceEngine.adjustForWeekendsAndHolidays(DateTime(2027, 1, 1)), DateTime(2027, 1, 4)); // Friday
    expect(RecurrenceEngine.adjustForWeekendsAndHolidays(DateTime(2028, 12, 25)), DateTime(2028, 12, 22)); // Monday, moves back
    for (var d = DateTime(2024, 1, 1); d.isBefore(DateTime(2034, 1, 1)); d = d.add(const Duration(days: 1))) {
      expect(working(RecurrenceEngine.adjustForWeekendsAndHolidays(d)), isTrue, reason: '$d');
    }
  });
}

/// A context that is no longer mounted: the export writes its file, then skips sharing and toasts.
class _Unmounted implements BuildContext {
  @override
  bool get mounted => false;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
