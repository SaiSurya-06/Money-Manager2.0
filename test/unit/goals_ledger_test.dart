import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/core/database/category_rules.dart';
import 'package:money_manager/core/database/daos/budget_dao.dart';
import 'package:money_manager/core/database/daos/category_dao.dart';
import 'package:money_manager/core/database/daos/debt_loan_dao.dart';
import 'package:money_manager/core/database/daos/savings_goal_dao.dart';
import 'package:money_manager/core/database/daos/transaction_dao.dart';
import 'package:money_manager/core/database/database.dart';
import 'package:money_manager/core/finance/ledger_rules.dart';
import 'package:money_manager/core/finance/net_worth.dart';
import 'package:money_manager/models/debt_loan.dart';
import 'package:money_manager/models/savings_goal.dart';
import 'package:money_manager/models/transaction.dart';
import 'package:money_manager/providers/transaction_templates_provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' hide Transaction;

/// Goals and debts (audit v2 rows 3, 11, 45, 46, 47, 49, 88, 91, 92, 119) on the
/// real schema of a fresh install. Disposable INR data; every figure is paise.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory dir;
  late Database db;
  late int bank;
  late int card;
  late int food;
  late int salary;
  late int other;
  final goals = SavingsGoalDao();
  final debts = DebtLoanDao();
  final ledger = TransactionDao();
  final day = DateTime(2026, 12, 5);

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('goals_ledger_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => dir.path,
    );
    db = await AppDatabase.instance.database;
    Future<int> account(String name, String type, int minor) => db.insert('account', {
          'name': name, 'type': type,
          'balance': minor / 100, 'balance_minor': minor,
          'initial_balance': minor / 100, 'initial_balance_minor': minor,
          'icon': 'x', 'color': '#000000', 'is_shared': 0, 'created_at': '2026-01-01',
        });
    Future<int> category(String name) async =>
        (await db.query('category', where: 'name = ?', whereArgs: [name])).first['id'] as int;
    bank = await account('UAT_Bank', 'Bank', 5000000);
    card = await account('UAT_Card', 'Credit Card', -300000);
    food = await category('Food');
    salary = await category('Salary');
    other = await category('Other');
  });

  tearDown(() async {
    await AppDatabase.instance.close();
    await dir.delete(recursive: true);
  });

  Future<int> sum(String sql, [List<Object?> args = const []]) async =>
      (await db.rawQuery(sql, args)).single.values.first as int? ?? 0;
  Future<int> spending() => sum(
      'SELECT SUM(r.amount_minor) FROM ${LedgerRules.totalRows} r WHERE ${LedgerRules.spending('r')}');
  Future<int> income() => sum(
      'SELECT SUM(r.amount_minor) FROM ${LedgerRules.totalRows} r WHERE ${LedgerRules.income('r')}');
  Future<int> otherBudgetUse() => sum(
      'SELECT SUM(r.amount_minor) FROM ${LedgerRules.categoryRows} r '
      'WHERE ${LedgerRules.budgetSpending('r')} AND r.category_id = ?',
      [other]);
  Future<int> balance(int id) =>
      sum('SELECT balance_minor FROM account WHERE id = ?', [id]);
  Future<int> goalMinor(int id) =>
      sum('SELECT current_amount_minor FROM savings_goal WHERE id = ?', [id]);
  Future<int> debtMinor(int id) =>
      sum('SELECT balance_minor FROM debt_loan WHERE id = ?', [id]);
  Future<int> ledgerRows() => sum('SELECT COUNT(*) FROM transaction_log');

  Future<int> newGoal(String name, {DateTime? target}) => goals.insertSavingsGoal(SavingsGoal(
      name: name, targetAmount: 100000, targetDate: target, color: '000000', icon: 'savings',
      createdAt: DateTime(2026, 12, 1)));

  Future<int> newDebt(String name, {int? linked, double balance = 45000}) =>
      debts.insertDebtLoan(DebtLoan(
          name: name, type: 'loan', balance: balance, originalAmount: 90000, interestRate: 10,
          monthlyPayment: 5000, startDate: DateTime(2026, 1, 1), createdAt: DateTime(2026, 1, 1),
          linkedAccountId: linked));

  Future<void> ordinaryMonth() async {
    await ledger.insertTransaction(Transaction(
        accountId: bank, categoryId: salary, title: 'UAT Salary', amount: 80000, type: 'income',
        date: day, isPrivate: false, createdAt: day));
    await ledger.insertTransaction(Transaction(
        accountId: bank, categoryId: food, title: 'UAT Groceries', amount: 1200.50, type: 'expense',
        date: day, isPrivate: false, createdAt: day));
  }

  group('row 3: goal moves are internal', () {
    test('contributing and withdrawing never changes spending, income or budget use', () async {
      await ordinaryMonth();
      final goal = await newGoal('UAT_Goa');
      final worthBefore = (await NetWorth.load(db)).minor;
      expect(await spending(), 120050);
      expect(await income(), 8000000);

      await goals.contribute(goalId: goal, fromAccountId: bank, amountMinor: 250000, now: day);
      expect(await spending(), 120050, reason: 'a contribution is not spending');
      expect(await otherBudgetUse(), 0, reason: 'and it uses no budget');
      expect((await NetWorth.load(db)).minor, worthBefore - 250000, reason: 'goal money is in no account');

      await goals.withdraw(goalId: goal, toAccountId: bank, amountMinor: 100000, now: day);
      expect(await income(), 8000000, reason: 'a withdrawal is not income');
      expect(await spending(), 120050);
      expect((await NetWorth.load(db)).minor, worthBefore - 150000);

      // The same answer through the Dart-side rules the screens use.
      final rows = await ledger.getAllTransactions();
      expect(rows.where((t) => t.isGoalMove), hasLength(2));
      expect(LedgerRules.totalTransactions(rows).map((t) => t.title),
          unorderedEquals(['UAT Salary', 'UAT Groceries']));
      expect(LedgerRules.categoryTransactions(rows).map((t) => t.title),
          unorderedEquals(['UAT Salary', 'UAT Groceries']));
      expect(await balance(bank), 5000000 + 8000000 - 120050 - 250000 + 100000);
    });

    test('the goal move is stored with its kind and owner id', () async {
      final goal = await newGoal('UAT_Goa');
      await goals.contribute(goalId: goal, fromAccountId: bank, amountMinor: 250000, now: day);
      final row = (await db.query('transaction_log')).single;
      expect(row['entry_kind'], LedgerRules.goalContribution);
      expect(row['entry_owner_id'], goal);
      expect(row['type'], 'expense');
      expect(row['amount_minor'], 250000);
    });
  });

  group('row 47: limits are checked inside the transaction', () {
    test('two withdrawals racing for one balance cannot both succeed', () async {
      final goal = await newGoal('UAT_Goa');
      await goals.contribute(goalId: goal, fromAccountId: bank, amountMinor: 250000, now: day);
      final before = await balance(bank);

      Future<bool> attempt() => goals
          .withdraw(goalId: goal, toAccountId: bank, amountMinor: 160000, now: day)
          .then((_) => true, onError: (_) => false);
      final results = await Future.wait([attempt(), attempt()]);

      expect(results.where((ok) => ok), hasLength(1));
      expect(await goalMinor(goal), 90000);
      expect(await balance(bank), before + 160000, reason: 'the account is credited once');
    });

    test('an amount above the goal balance is refused and nothing changes', () async {
      final goal = await newGoal('UAT_Goa');
      await goals.contribute(goalId: goal, fromAccountId: bank, amountMinor: 1000, now: day);
      final before = await balance(bank);
      await expectLater(
          goals.withdraw(goalId: goal, toAccountId: bank, amountMinor: 1001, now: day),
          throwsA(isA<StateError>()));
      expect(await goalMinor(goal), 1000);
      expect(await balance(bank), before);
      expect(await ledgerRows(), 1);
    });
  });

  group('row 11: deleting a funded goal returns the money', () {
    test('it needs an account, and the money is back in net worth', () async {
      final goal = await newGoal('UAT_Goa');
      await goals.contribute(goalId: goal, fromAccountId: bank, amountMinor: 250000, now: day);
      final worth = (await NetWorth.load(db)).minor;
      final incomeBefore = await income();

      await expectLater(goals.deleteSavingsGoal(goal), throwsA(isA<StateError>()));
      expect(await goals.getSavingsGoal(goal), isNotNull, reason: 'refused, so the goal stays');
      expect(await goalMinor(goal), 250000);

      await goals.deleteSavingsGoal(goal, returnToAccountId: bank, now: day);
      expect(await goals.getSavingsGoal(goal), isNull);
      expect(await balance(bank), 5000000, reason: 'the whole 2,500.00 is back');
      expect((await NetWorth.load(db)).minor, worth + 250000);
      final refund = (await db.query('transaction_log', where: 'entry_kind = ?',
          whereArgs: [LedgerRules.goalRefund])).single;
      expect(refund['amount_minor'], 250000);
      expect(refund['type'], 'income');
      expect(await income(), incomeBefore, reason: 'the refund is not income');
    });

    test('an empty goal deletes without an account', () async {
      final goal = await newGoal('UAT_Empty');
      expect(await goals.deleteSavingsGoal(goal), 1);
      expect(await ledgerRows(), 0);
    });

    test('an archived destination fails and leaves goal and accounts untouched', () async {
      final goal = await newGoal('UAT_Goa');
      await goals.contribute(goalId: goal, fromAccountId: bank, amountMinor: 250000, now: day);
      await db.update('account', {'is_archived': 1}, where: 'id = ?', whereArgs: [card]);
      await expectLater(goals.deleteSavingsGoal(goal, returnToAccountId: card),
          throwsA(isA<StateError>()));
      expect(await goals.getSavingsGoal(goal), isNotNull);
      expect(await goalMinor(goal), 250000);
    });
  });

  group('row 46: an entry belongs to exactly one goal, whatever it is called', () {
    test('two goals with one name keep their own entries through a rename', () async {
      final first = await newGoal('Trip');
      final second = await newGoal('Trip');
      await goals.contribute(goalId: first, fromAccountId: bank, amountMinor: 100000, now: day);
      await goals.contribute(goalId: second, fromAccountId: bank, amountMinor: 70000, now: day);

      final firstGoal = (await goals.getSavingsGoal(first))!;
      await goals.updateSavingsGoal(firstGoal.copyWith(name: 'Trip 2'));

      expect((await goals.entriesFor(first)).map((e) => e['amount_minor']), [100000]);
      expect((await goals.entriesFor(second)).map((e) => e['amount_minor']), [70000]);
      final notes = {
        for (final r in await db.query('transaction_log'))
          r['entry_owner_id']: r['note'],
      };
      expect(notes[first], 'Contribution to savings goal "Trip 2".');
      expect(notes[second], 'Contribution to savings goal "Trip".', reason: 'the other goal is not renamed');
    });

    test('the ledger refuses to edit or delete the entry by its stored owner', () async {
      final goal = await newGoal('UAT_Goa');
      await goals.contribute(goalId: goal, fromAccountId: bank, amountMinor: 100000, now: day);
      final id = (await db.query('transaction_log')).single['id'] as int;
      // Even a note that no longer reads like the app's own does not free the entry.
      await db.update('transaction_log', {'note': 'edited by hand'}, where: 'id = ?', whereArgs: [id]);
      await expectLater(ledger.deleteCapturing(id), throwsA(isA<LinkedEntryException>()));
      expect(await ledgerRows(), 1);
    });
  });

  group('row 49: reversing an entry restores the balances', () {
    test('a contribution is undone in one step and cannot be undone twice', () async {
      final goal = await newGoal('UAT_Goa');
      await goals.contribute(goalId: goal, fromAccountId: bank, amountMinor: 250000, now: day);
      final id = (await goals.entriesFor(goal)).single['id'] as int;

      await goals.reverseEntry(id);
      expect(await balance(bank), 5000000);
      expect(await goalMinor(goal), 0);
      expect(await ledgerRows(), 0);
      await expectLater(goals.reverseEntry(id), throwsA(isA<StateError>()));
    });

    test('a withdrawal is undone, and a contribution the goal no longer holds is refused', () async {
      final goal = await newGoal('UAT_Goa');
      await goals.contribute(goalId: goal, fromAccountId: bank, amountMinor: 250000, now: day);
      await goals.withdraw(goalId: goal, toAccountId: bank, amountMinor: 100000, now: day);
      final entries = await goals.entriesFor(goal);
      final contribution = entries.firstWhere((e) => e['entry_kind'] == LedgerRules.goalContribution);
      final withdrawal = entries.firstWhere((e) => e['entry_kind'] == LedgerRules.goalWithdrawal);

      await expectLater(goals.reverseEntry(contribution['id'] as int), throwsA(isA<StateError>()));
      expect(await goalMinor(goal), 150000);
      expect(await ledgerRows(), 2);

      await goals.reverseEntry(withdrawal['id'] as int);
      expect(await goalMinor(goal), 250000);
      expect(await balance(bank), 5000000 - 250000);
    });

    test('a debt payment is undone and the debt owes the amount again', () async {
      final debt = await newDebt('UAT_Loan');
      await debts.recordPayment(debtId: debt, fromAccountId: bank, amountMinor: 500000, now: day);
      expect(await debtMinor(debt), 4000000);
      expect(await balance(bank), 4500000);
      final row = (await db.query('transaction_log')).single;
      expect(row['entry_kind'], LedgerRules.debtPayment);
      expect(row['entry_owner_id'], debt);

      await debts.reverseEntry(row['id'] as int);
      expect(await debtMinor(debt), 4500000);
      expect(await balance(bank), 5000000);
      expect(await ledgerRows(), 0);
    });

    test('a payment on a linked debt restores both accounts', () async {
      final debt = await newDebt('UAT_CardDues', linked: card, balance: 3000);
      final worth = (await NetWorth.load(db)).minor;
      await debts.recordPayment(debtId: debt, fromAccountId: bank, amountMinor: 100000, now: day);
      expect(await balance(card), -200000);
      expect((await NetWorth.load(db)).minor, worth - 100000);

      await debts.reverseEntry((await debts.entriesFor(debt)).single['id'] as int);
      expect(await balance(card), -300000);
      expect(await balance(bank), 5000000);
      expect(await debtMinor(debt), 300000);
    });

    test('a debt payment repeated while saving cannot exceed what is owed', () async {
      final debt = await newDebt('UAT_Loan', balance: 1000);
      Future<bool> pay() => debts
          .recordPayment(debtId: debt, fromAccountId: bank, amountMinor: 70000, now: day)
          .then((_) => true, onError: (_) => false);
      final results = await Future.wait([pay(), pay()]);
      expect(results.where((ok) => ok), hasLength(1));
      expect(await debtMinor(debt), 30000);
    });
  });

  group('row 115: helpers cannot overwrite stored values', () {
    test('editing a goal from a stale copy keeps the saved amount and can clear the date', () async {
      final goal = await newGoal('UAT_Goa', target: DateTime(2027, 6, 1));
      final stale = (await goals.getSavingsGoal(goal))!;
      await goals.contribute(goalId: goal, fromAccountId: bank, amountMinor: 250000, now: day);

      expect(stale.targetDate, isNotNull);
      await goals.updateSavingsGoal(stale.copyWith(name: 'UAT_Goa 2', targetDate: null));

      final saved = (await goals.getSavingsGoal(goal))!;
      expect(saved.name, 'UAT_Goa 2');
      expect(saved.targetDate, isNull);
      expect(saved.currentAmountMinorUnits, 250000, reason: 'the stale 0.00 is not written back');
      expect((await db.query('savings_goal')).single['current_amount_minor'], 250000);
    });
  });

  group('row 45: a transfer can be saved as a template', () {
    test('it is stored without a category and with its destination', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final notifier = container.read(transactionTemplatesProvider.notifier);
      await notifier.loadTemplates();

      expect(
          await notifier.addTemplate(
              title: 'UAT To card', amount: 1500, type: 'transfer', accountId: bank,
              destinationAccountId: card),
          isTrue);
      final row = (await db.query('transaction_template')).single;
      expect(row['category_id'], isNull);
      expect(row['destination_account_id'], card);
      expect(notifier.state.templates.single.destinationAccountId, card);
    });

    test('a transfer without a destination is refused with a plain reason', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final notifier = container.read(transactionTemplatesProvider.notifier);
      await notifier.loadTemplates();
      expect(
          await notifier.addTemplate(
              title: 'UAT To nowhere', amount: 10, type: 'transfer', accountId: bank),
          isFalse);
      expect(notifier.state.errorMessage, contains('receive the transfer'));
      expect(await db.query('transaction_template'), isEmpty);
    });

    test('an expense template still needs a category', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final notifier = container.read(transactionTemplatesProvider.notifier);
      await notifier.loadTemplates();
      expect(
          await notifier.addTemplate(
              title: 'UAT Tea', amount: 20, type: 'expense', accountId: bank),
          isFalse);
      expect(await notifier.addTemplate(
              title: 'UAT Tea', amount: 20, type: 'expense', accountId: bank, categoryId: food),
          isTrue);
    });
  });

  group('row 92: one budget per category and month', () {
    test('the database refuses a second budget and upsert keeps one', () async {
      await db.insert('budget', {
        'category_id': food, 'month': '2026-12', 'limit_amount': 8000.0, 'limit_amount_minor': 800000});
      await expectLater(
          db.insert('budget', {
            'category_id': food, 'month': '2026-12', 'limit_amount': 9000.0, 'limit_amount_minor': 900000}),
          throwsA(isA<DatabaseException>()));

      await BudgetDao.upsert(db, categoryId: food, month: '2026-12', limitMinor: 950000);
      final rows = await db.query('budget');
      expect(rows, hasLength(1));
      expect(rows.single['limit_amount_minor'], 950000);
      await BudgetDao.upsert(db, categoryId: food, month: '2027-01', limitMinor: 100000);
      expect(await db.query('budget'), hasLength(2), reason: 'another month is a different budget');
    });
  });

  group('row 88: the protected-category repair runs once per schema version', () {
    Future<int> transferCategory() async => (await db.query('category',
            where: "is_system = 1 AND type = 'transfer'"))
        .single['id'] as int;

    Future<int> badTransfer() => db.insert('transaction_log', {
          'account_id': bank, 'category_id': food, 'title': 'UAT Move', 'amount': 10.0,
          'amount_minor': 1000, 'type': 'transfer', 'date': '2026-12-05', 'recurrence': 'none',
          'is_private': 0, 'created_at': '2026-12-05', 'transfer_to_account_id': card,
        });

    Future<Database> reopen() async {
      await AppDatabase.instance.close();
      db = await AppDatabase.instance.database;
      return db;
    }

    test('the first open stamps the version and the next open does no ledger-wide work', () async {
      expect((await db.query('backup_metadata', where: "key = 'protected_repair_schema'")).single['value'],
          '${AppDatabase.schemaVersion}');
      final id = await badTransfer();
      await reopen();
      expect((await db.query('transaction_log', where: 'id = ?', whereArgs: [id])).single['category_id'],
          food, reason: 'the stamp matches, so nothing was scanned');

      await db.delete('backup_metadata', where: "key = 'protected_repair_schema'");
      await reopen();
      expect((await db.query('transaction_log', where: 'id = ?', whereArgs: [id])).single['category_id'],
          await transferCategory(), reason: 'without the stamp the repair runs');
      expect(AppDatabase.lastRepairError, isNull);
    });

    test('a failing repair is reported, keeps no stamp and is tried again', () async {
      final id = await badTransfer();
      await db.delete('backup_metadata', where: "key = 'protected_repair_schema'");
      await db.execute('CREATE TRIGGER block_repair BEFORE UPDATE ON transaction_log '
          "BEGIN SELECT RAISE(ABORT, 'blocked'); END");
      await reopen();
      expect(AppDatabase.lastRepairError, isNotNull, reason: 'the failure is not swallowed');
      expect(await db.query('backup_metadata', where: "key = 'protected_repair_schema'"), isEmpty);

      await db.execute('DROP TRIGGER block_repair');
      await reopen();
      expect(AppDatabase.lastRepairError, isNull);
      expect((await db.query('transaction_log', where: 'id = ?', whereArgs: [id])).single['category_id'],
          await transferCategory());
    });
  });

  group('row 91: one reading of a legacy transfer note', () {
    test('a note that only mentions the text mid-way is not a transfer in any part of the app', () async {
      Future<int> legacy(String note) => db.insert('transaction_log', {
            'account_id': bank, 'category_id': food, 'title': 'UAT Legacy', 'amount': 5.0,
            'amount_minor': 500, 'type': 'transfer', 'date': '2026-12-05', 'recurrence': 'none',
            'is_private': 0, 'created_at': '2026-12-05', 'note': note,
          });
      final real = await legacy('Transfer to target account ID: $card (UAT_Card).');
      final mid = await legacy('see Transfer to target account ID: $card');
      expect(LedgerRules.parseTransferNote('see Transfer to target account ID: 3'), isNull);

      final report = await CategoryRules.repairTransferCategories(db);
      expect(report.corrected, 1);
      expect(report.ambiguousIds, [mid], reason: 'the repair reads the note like LedgerRules does');
      final transfer = (await db.query('category', where: "is_system = 1 AND type = 'transfer'"))
          .single['id'];
      expect((await db.query('transaction_log', where: 'id = ?', whereArgs: [real])).single['category_id'],
          transfer);
      expect((await db.query('transaction_log', where: 'id = ?', whereArgs: [mid])).single['category_id'],
          food);
    });
  });

  group('row 119: an in-use category cannot change type', () {
    test('income entries keep an income category an income category', () async {
      final dao = CategoryDao();
      final cat = (await dao.getCategory(food))!;
      await ledger.insertTransaction(Transaction(
          accountId: bank, categoryId: food, title: 'UAT Lunch', amount: 10, type: 'expense',
          date: day, isPrivate: false, createdAt: day));
      await expectLater(dao.updateCategory(cat.copyWith(type: 'income')), throwsException);
      expect((await dao.getCategory(food))!.type, cat.type);
      // 'both' still fits the entries it already holds.
      expect(await dao.updateCategory(cat.copyWith(type: 'both')), 1);
    });

    test('an unused category can change type', () async {
      final dao = CategoryDao();
      final id = await dao.insertCategory(
          (await dao.getCategory(food))!.copyWith(id: null, name: 'UAT_Gifts'));
      expect(await dao.updateCategory((await dao.getCategory(id))!.copyWith(type: 'income')), 1);
    });
  });
}
