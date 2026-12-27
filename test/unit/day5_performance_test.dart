import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/core/database/daos/transaction_dao.dart';
import 'package:money_manager/core/database/database.dart';
import 'package:money_manager/core/utils/date_helpers.dart';
import 'package:money_manager/models/transaction.dart';
import 'package:money_manager/providers/accounts_provider.dart';
import 'package:money_manager/providers/analytics_provider.dart';
import 'package:money_manager/providers/budgets_provider.dart';
import 'package:money_manager/providers/day_rollover.dart';
import 'package:money_manager/providers/transactions_provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' hide Transaction;

/// Day 5 (#69 #82 #83 #91 #92 #93 #102): disposable INR ledger on a real
/// database file, so migrations and queries are the shipped ones.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late int bank, food;
  final dao = TransactionDao();
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('day5_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => dir.path,
    );
    final db = await AppDatabase.instance.database;
    bank = await db.insert('account', {
      'name': 'UAT_Bank', 'type': 'Bank', 'balance': 50000.0, 'balance_minor': 5000000,
      'initial_balance': 50000.0, 'initial_balance_minor': 5000000,
      'icon': 'x', 'color': '000000', 'created_at': '2026-01-01',
    });
    food = await db.insert('category',
        {'name': 'UAT_Food', 'icon': 'x', 'color': '000000', 'type': 'expense'});
  });

  tearDown(() async {
    await Future<void>.delayed(const Duration(milliseconds: 150));
    await AppDatabase.instance.close();
    await dir.delete(recursive: true);
  });

  Transaction entry(double amount, {DateTime? date, String recurrence = 'none', String title = 'UAT'}) =>
      Transaction(
        accountId: bank, categoryId: food, title: title, amount: amount, type: 'expense',
        date: date ?? today, recurrence: recurrence, isPrivate: false, createdAt: now,
      );

  Future<void> eventually(bool Function() check, String what) async {
    for (var i = 0; i < 150 && !check(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 30));
    }
    expect(check(), isTrue, reason: what);
  }

  Future<int> postedFor(int templateId) async {
    final db = await AppDatabase.instance.database;
    final rows = await db.rawQuery(
        'SELECT COUNT(*) AS n FROM transaction_log WHERE recurrence_template_id = ?', [templateId]);
    return rows.single['n'] as int;
  }

  group('#82 #83 schema v24', () {
    test('a fresh database has the ledger indexes', () async {
      final db = await AppDatabase.instance.database;
      final names = (await db.rawQuery(
              "SELECT name FROM sqlite_master WHERE type = 'index' AND tbl_name = 'transaction_log'"))
          .map((r) => r['name'])
          .toSet();
      expect(names, containsAll([
        'transaction_log_date', 'transaction_log_account',
        'transaction_log_category', 'transaction_log_parent',
        'transaction_recurrence_occurrence',
      ]));
    });

    test('upgrading from v23 adds the indexes, empties the sync queue and keeps every row and balance', () async {
      var db = await AppDatabase.instance.database;
      for (var i = 0; i < 40; i++) {
        await db.insert('transaction_log', {
          'account_id': bank, 'category_id': food, 'title': 'Item $i', 'amount': 12.34 + i,
          'amount_minor': 1234 + i * 100, 'type': 'expense',
          'date': '2026-${(i % 12 + 1).toString().padLeft(2, '0')}-15', 'created_at': '2026-01-01',
        });
        await db.insert('sync_queue', {
          'action': 'insert', 'table_name': 'transaction_log', 'record_id': i,
          'record_data': '{}', 'created_at': '2026-01-01',
        });
      }
      // Later upgrade steps may add columns, so the rows are compared on what v23 stored.
      const stored = ['id', 'account_id', 'category_id', 'title', 'amount', 'amount_minor', 'type', 'date'];
      final rows = await db.query('transaction_log', columns: stored, orderBy: 'id');
      final balances = await db.query('account', columns: ['id', 'balance', 'balance_minor']);
      for (final index in ['date', 'account', 'category', 'parent']) {
        await db.execute('DROP INDEX transaction_log_$index');
      }
      await db.setVersion(23);
      await AppDatabase.instance.close();

      db = await AppDatabase.instance.database;
      expect(await db.getVersion(), AppDatabase.schemaVersion);
      expect(AppDatabase.schemaVersion, greaterThanOrEqualTo(24));
      expect(await db.query('sync_queue'), isEmpty);
      expect(await db.query('transaction_log', columns: stored, orderBy: 'id'), rows);
      expect(await db.query('account', columns: ['id', 'balance', 'balance_minor']), balances);
      final indexes = (await db.rawQuery(
              "SELECT name FROM sqlite_master WHERE type = 'index' AND name LIKE 'transaction_log_%'"))
          .map((r) => r['name'])
          .toSet();
      expect(indexes, containsAll([
        'transaction_log_date', 'transaction_log_account',
        'transaction_log_category', 'transaction_log_parent',
      ]));
    });

    test('changing accounts and transactions no longer fills the sync queue', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final ledger = container.read(transactionsProvider.notifier);
      final accounts = container.read(accountsProvider.notifier);
      await eventually(() => !container.read(transactionsProvider).isLoading, 'ledger loaded');
      expect(await ledger.addTransaction(accountId: bank, categoryId: food, title: 'UAT',
          amount: 123.45, type: 'expense', date: today, recurrence: 'none', isPrivate: false), isTrue);
      final saved = (await dao.getAllTransactions()).single;
      await ledger.updateTransaction(saved.copyWith(amount: 200.05), saved);
      await ledger.deleteTransaction(saved.copyWith(amount: 200.05));
      await accounts.addAccount('UAT_Wallet', 'Cash', 100.0, 'x', '000000', true);
      final db = await AppDatabase.instance.database;
      expect(await db.query('sync_queue'), isEmpty);
    });

    test('a month is read as a date range, with the same rows strftime gave', () async {
      expect(DateHelpers.monthRange('2026-12'), ['2026-12-01', '2027-01-01']);
      expect(DateHelpers.monthRange('2026-02'), ['2026-02-01', '2026-03-01']);
      final db = await AppDatabase.instance.database;
      for (final d in ['2026-11-30', '2026-12-01', '2026-12-15', '2026-12-31', '2027-01-01']) {
        await dao.insertTransaction(entry(100, date: DateTime.parse(d)));
      }
      final byRange = (await dao.getTransactionsForMonth('2026-12')).map((t) => t.id).toList();
      final byStrftime = (await db.query('transaction_log',
              where: "strftime('%Y-%m', date) = ?", whereArgs: ['2026-12'], orderBy: 'date DESC, id DESC'))
          .map((r) => r['id'])
          .toList();
      expect(byRange, byStrftime);
      expect(byRange, hasLength(3));
      final plan = (await db.rawQuery(
              'EXPLAIN QUERY PLAN SELECT * FROM transaction_log WHERE date >= ? AND date < ?',
              ['2026-12-01', '2027-01-01']))
          .map((r) => r['detail'])
          .join(' ');
      expect(plan, contains('transaction_log_date'));
    });
  });

  test("a save, edit or delete also updates the assistant's search index; a closed database only skips it", () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final ledger = container.read(transactionsProvider.notifier);
    await eventually(() => !container.read(transactionsProvider).isLoading, 'first load');
    final db = await AppDatabase.instance.database;
    Future<void> holds(List<String> titles, String what) async {
      var found = <String>[];
      for (var i = 0; i < 150; i++) {
        final made = await db.rawQuery("SELECT 1 FROM sqlite_master WHERE name = 'record_vector'");
        found = made.isEmpty
            ? ['no index yet']
            : [for (final r in await db.query('record_vector')) (r['text'] as String).split('\n')[1]];
        if (found.join(',') == titles.join(',')) return;
        await Future<void>.delayed(const Duration(milliseconds: 30));
      }
      expect(found, titles, reason: what);
    }

    final id = await ledger.addTransactionAndReturnId(
        accountId: bank, categoryId: food, title: 'UAT_Idli', amount: 60, type: 'expense', date: today,
        recurrence: 'none', isPrivate: false);
    await holds(['uat_idli'], 'after a save');
    final saved = container.read(transactionsProvider).transactions.singleWhere((t) => t.id == id);
    final edited = saved.copyWith(title: 'UAT_Dosa');
    expect(await ledger.updateTransaction(edited, saved), isTrue);
    await holds(['uat_dosa'], 'after an edit');
    expect(await ledger.deleteTransaction(edited), isTrue);
    await holds([], 'after a delete');

    await dao.insertTransaction(entry(50, title: 'UAT_Vada'));
    await ledger.loadTransactions();
    await AppDatabase.instance.close();
    // An error the index did not catch would fail the test here.
    await Future<void>.delayed(const Duration(milliseconds: 100));
  });

  group('#91 #92 #93 reload, recurrence and resume', () {
    test('a reload keeps the rows on screen and never raises the loading flag again', () async {
      await dao.insertTransaction(entry(250));
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final ledger = container.read(transactionsProvider.notifier);
      final accounts = container.read(accountsProvider.notifier);
      await eventually(() =>
          !container.read(transactionsProvider).isLoading && !container.read(accountsProvider).isLoading,
          'first load');
      final seenLoading = <bool>[];
      final seenEmpty = <bool>[];
      container.listen(transactionsProvider, (_, s) {
        seenLoading.add(s.isLoading);
        seenEmpty.add(s.transactions.isEmpty);
      });
      final accountLoading = <bool>[];
      container.listen(accountsProvider, (_, s) => accountLoading.add(s.isLoading));
      await ledger.loadTransactions();
      await accounts.loadAccounts();
      expect(seenLoading, isNot(contains(true)));
      expect(seenEmpty, isNot(contains(true)));
      expect(accountLoading, isNot(contains(true)));
      expect(container.read(transactionsProvider).transactions, hasLength(1));
    });

    test('a reload posts nothing; startup, a recurring edit and a new day post each entry once', () async {
      final start = DateTime(now.year, now.month - 3, 1);
      final firstId = await dao.insertTransaction(entry(500, date: start, recurrence: 'monthly', title: 'UAT_Rent'));
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final ledger = container.read(transactionsProvider.notifier);
      await eventually(() => !container.read(transactionsProvider).isLoading, 'startup load');
      final afterStartup = await postedFor(firstId);
      expect(afterStartup, greaterThanOrEqualTo(2), reason: 'startup posts what is due');

      // A second rule that is due, added behind the provider's back.
      final secondId = await dao.insertTransaction(entry(300, date: start, recurrence: 'monthly', title: 'UAT_Gym'));
      await ledger.loadTransactions();
      expect(await postedFor(secondId), 0, reason: 'an ordinary reload does not post');

      await ledger.loadTransactions(postDue: true);
      final posted = await postedFor(secondId);
      expect(posted, greaterThanOrEqualTo(2));
      await ledger.loadTransactions(postDue: true);
      await ledger.loadTransactions(postDue: true);
      expect(await postedFor(secondId), posted, reason: 'each due date posts exactly once');
      expect(await postedFor(firstId), afterStartup);

      // Saving a recurring entry posts what it makes due.
      expect(await ledger.addTransaction(accountId: bank, categoryId: food, title: 'UAT_Plan',
          amount: 99.99, type: 'expense', date: start, recurrence: 'monthly', isPrivate: false), isTrue);
      final plan = (await dao.getAllTransactions()).firstWhere((t) => t.title == 'UAT_Plan' && t.recurrence == 'monthly');
      expect(await postedFor(plan.id!), greaterThanOrEqualTo(2));
    });

    test('opening the app on a new day posts due entries, reloads and moves the budget month', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      var clock = today;
      final rollover = Provider<DayRollover>((ref) => DayRollover(ref, clock: () => clock));
      final controller = container.read(rollover);
      container.read(transactionsProvider);
      await eventually(() => !container.read(transactionsProvider).isLoading, 'startup load');
      final budgets = container.read(budgetsProvider.notifier);
      await eventually(() => !container.read(budgetsProvider).isLoading, 'budgets loaded');

      final start = DateTime(now.year, now.month - 2, 1);
      final id = await dao.insertTransaction(entry(750, date: start, recurrence: 'monthly', title: 'UAT_Sub'));
      expect(await controller.onResumed(), isFalse, reason: 'same day: nothing to do');
      expect(await postedFor(id), 0);

      clock = today.add(const Duration(days: 1));
      expect(await controller.onResumed(), isTrue);
      expect(await postedFor(id), greaterThanOrEqualTo(1));
      expect(await controller.onResumed(), isFalse, reason: 'once per day');

      // The month follows the calendar unless the user chose another one.
      clock = DateTime(now.year, now.month + 1, 2);
      final nextMonth = DateHelpers.toMonthString(clock);
      expect(await controller.onResumed(), isTrue);
      await eventually(() => container.read(budgetsProvider).selectedMonth == nextMonth, 'month moves on');

      final chosen = DateHelpers.toMonthString(DateTime(now.year, now.month - 1));
      budgets.selectMonth(chosen);
      await eventually(() => container.read(budgetsProvider).selectedMonth == chosen, 'user choice');
      clock = DateTime(now.year, now.month + 1, 3);
      expect(await controller.onResumed(), isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(container.read(budgetsProvider).selectedMonth, chosen, reason: 'a deliberate month stays');
    });
  });

  group('#69 #102 analytics and the filtered ledger', () {
    test('searching does not recalculate analytics; add, edit and delete still do, to the paise', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final ledger = container.read(transactionsProvider.notifier);
      container.read(analyticsProvider);
      await eventually(() => container.read(analyticsProvider).hasData && !container.read(analyticsProvider).isLoading,
          'first analytics');
      await Future<void>.delayed(const Duration(milliseconds: 500));

      var published = 0;
      container.listen(analyticsProvider, (_, __) => published++);
      ledger.setSearchQuery('zzz');
      ledger.setSearchQuery('');
      ledger.setFilterType('expense');
      await Future<void>.delayed(const Duration(milliseconds: 900));
      expect(published, 0, reason: 'search and filters leave analytics alone');
      ledger.setFilterType(null);

      double spent() => container.read(analyticsProvider).monthlyExpenses;
      expect(await ledger.addTransaction(accountId: bank, categoryId: food, title: 'UAT',
          amount: 1234.56, type: 'expense', date: today, recurrence: 'none', isPrivate: false), isTrue);
      await eventually(() => spent() == 1234.56 && !container.read(analyticsProvider).isLoading, 'after add');
      final saved = (await dao.getAllTransactions()).single;
      await ledger.updateTransaction(saved.copyWith(amount: 200.05), saved);
      await eventually(() => spent() == 200.05 && !container.read(analyticsProvider).isLoading, 'after edit');
      await ledger.deleteTransaction(saved.copyWith(amount: 200.05));
      await eventually(() => spent() == 0 && !container.read(analyticsProvider).isLoading, 'after delete');
    });

    test('the filtered list is reused until the rows or a filter change, and stays sorted', () async {
      // Always before today, so the entry added below (dated today) is newest on any date.
      for (final (title, daysAgo, amount) in [('UAT_A', 7, 10.0), ('UAT_B', 1, 20.0), ('UAT_C', 4, 30.0)]) {
        await dao.insertTransaction(entry(amount, date: today.subtract(Duration(days: daysAgo)), title: title));
      }
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final ledger = container.read(transactionsProvider.notifier);
      await eventually(() => container.read(transactionsProvider).transactions.length == 3, 'loaded');
      await eventually(() => !container.read(accountsProvider).isLoading, 'accounts loaded');

      final first = ledger.getFilteredTransactions();
      expect(first.map((t) => t.title), ['UAT_B', 'UAT_C', 'UAT_A']);
      expect(identical(ledger.getFilteredTransactions(), first), isTrue, reason: 'unrelated rebuilds reuse it');
      expect(identical(ledger.getFilteredTransactions(includeProjected: true), first), isFalse);

      ledger.setSearchQuery('uat_c');
      final searched = ledger.getFilteredTransactions();
      expect(searched.map((t) => t.title), ['UAT_C']);
      ledger.setSearchQuery('');
      ledger.setFilterCategory(food);
      expect(ledger.getFilteredTransactions(), hasLength(3));
      ledger.setFilterCategory(food + 99);
      expect(ledger.getFilteredTransactions(), isEmpty);
      ledger.setFilterCategory(null);

      await ledger.addTransaction(accountId: bank, categoryId: food, title: 'UAT_D',
          amount: 5, type: 'expense', date: today, recurrence: 'none', isPrivate: false);
      final afterAdd = ledger.getFilteredTransactions();
      expect(afterAdd, hasLength(4));
      expect(afterAdd.first.title, 'UAT_D');
    });
  });
}
