import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/core/database/daos/debt_loan_dao.dart';
import 'package:money_manager/core/database/daos/transaction_dao.dart';
import 'package:money_manager/core/database/database.dart';
import 'package:money_manager/core/finance/ledger_rules.dart';
import 'package:money_manager/models/account.dart';
import 'package:money_manager/models/debt_loan.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// DEBT-1, DEBT-2: a recorded payment lowers a debt by its principal only, and a
/// debt linked to an active account owes what that account owes. Disposable INR
/// data on the real schema; every figure is paise.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory dir;
  late Database db;
  late int bank;
  final debts = DebtLoanDao();
  final day = DateTime(2026, 12, 5);

  Future<int> account(String name, String type, int minor) => db.insert('account', {
        'name': name, 'type': type,
        'balance': minor / 100, 'balance_minor': minor,
        'initial_balance': minor / 100, 'initial_balance_minor': minor,
        'icon': 'x', 'color': '#000000', 'is_shared': 0, 'created_at': '2026-01-01',
      });
  Future<int> minor(String table, int id) async => (await db.query(table,
          columns: ['balance_minor'], where: 'id = ?', whereArgs: [id]))
      .single['balance_minor'] as int;
  Future<int> newDebt(int balanceMinor, {double rate = 10, int? linked}) =>
      debts.insertDebtLoan(DebtLoan(
          name: 'UAT_Home', type: 'loan', balance: balanceMinor / 100, originalAmount: 500000,
          interestRate: rate, monthlyPayment: 10623.52, startDate: DateTime(2026, 1, 1),
          createdAt: DateTime(2026, 1, 1), linkedAccountId: linked));

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('debt_split_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => dir.path,
    );
    db = await AppDatabase.instance.database;
    bank = await account('UAT_Bank', 'Bank', 100000000);
  });

  tearDown(() async {
    await AppDatabase.instance.close();
    await dir.delete(recursive: true);
  });

  test('an EMI lowers the debt by its principal and saves the interest as its own expense', () async {
    // 5,00,000 at 10%: the 10,623.52 EMI is 4,166.67 interest and 6,456.85 principal.
    final debt = await newDebt(50000000);
    await debts.recordPayment(
        debtId: debt, fromAccountId: bank, amountMinor: 1062352, interestMinor: 416667, now: day);
    expect(await minor('debt_loan', debt), 49354315);
    expect(await minor('account', bank), 100000000 - 1062352);
    final rows = await db.query('transaction_log', orderBy: 'id');
    expect(rows.map((r) => r['amount_minor']), [416667, 645685]);
    expect(rows.map((r) => r['entry_kind']), [null, LedgerRules.debtPayment]);
    final spent = (await db.rawQuery('SELECT SUM(r.amount_minor) AS s FROM ${LedgerRules.totalRows} r '
            'WHERE ${LedgerRules.spending('r')}'))
        .single['s'];
    expect(spent, 1062352, reason: 'the whole EMI is still money spent');
  });

  test('Undo gives back the principal; the interest stays an expense that can be deleted', () async {
    final debt = await newDebt(50000000);
    await debts.recordPayment(
        debtId: debt, fromAccountId: bank, amountMinor: 1062352, interestMinor: 416667, now: day);
    final payment = (await debts.entriesFor(debt)).single;
    expect(payment['amount_minor'], 645685);

    await debts.reverseEntry(payment['id'] as int);
    expect(await minor('debt_loan', debt), 50000000);
    expect(await minor('account', bank), 100000000 - 416667);
    final interest = (await db.query('transaction_log')).single;
    expect(interest['title'], 'Debt Interest: UAT_Home');
    expect(await TransactionDao().deleteCapturing(interest['id'] as int), isNotNull);
    expect(await minor('account', bank), 100000000);
  });

  test('the last EMI may be the balance plus its interest, and no more', () async {
    // 10,535.90 left: 87.80 interest, so 10,623.70 pays it off.
    final debt = await newDebt(1053590);
    await expectLater(
        debts.recordPayment(
            debtId: debt, fromAccountId: bank, amountMinor: 1062371, interestMinor: 8780, now: day),
        throwsA(isA<StateError>()));
    await debts.recordPayment(
        debtId: debt, fromAccountId: bank, amountMinor: 1062370, interestMinor: 8780, now: day);
    expect(await minor('debt_loan', debt), 0);
  });

  test('an interest-only payment leaves the debt as it is; interest above the payment is refused', () async {
    final debt = await newDebt(50000000);
    await debts.recordPayment(
        debtId: debt, fromAccountId: bank, amountMinor: 416667, interestMinor: 416667, now: day);
    expect(await minor('debt_loan', debt), 50000000);
    expect(await debts.entriesFor(debt), isEmpty);
    expect((await db.query('transaction_log')).single['amount_minor'], 416667);

    await expectLater(
        debts.recordPayment(
            debtId: debt, fromAccountId: bank, amountMinor: 100000, interestMinor: 100001, now: day),
        throwsA(isA<StateError>()));
    expect(await minor('account', bank), 100000000 - 416667);
    expect(await db.query('transaction_log'), hasLength(1));
  });

  test('a linked debt owes what its account owes, even when its own balance is stale', () async {
    final card = await account('UAT_Card', 'Credit Card', -6000000);
    final debt = await newDebt(5000000, rate: 42, linked: card);
    await expectLater(
        debts.recordPayment(debtId: debt, fromAccountId: bank, amountMinor: 6000001, now: day),
        throwsA(isA<StateError>()));
    await expectLater(
        debts.recordPayment(
            debtId: debt, fromAccountId: bank, amountMinor: 100000, interestMinor: 1000, now: day),
        throwsA(isA<StateError>()),
        reason: 'a linked debt follows its account, so it has no interest part');
    await debts.recordPayment(debtId: debt, fromAccountId: bank, amountMinor: 6000000, now: day);
    expect(await minor('account', card), 0);
    expect(await minor('debt_loan', debt), 0);
  });

  test('VER-4 a payment keeps the day it was debited and is still saved now', () async {
    final debt = await newDebt(50000000);
    await debts.recordPayment(
        debtId: debt, fromAccountId: bank, amountMinor: 1062352, interestMinor: 416667,
        date: DateTime(2026, 10, 31), now: day);
    final rows = await db.query('transaction_log', orderBy: 'id');
    expect(rows.map((r) => r['date']), ['2026-10-31', '2026-10-31']);
    expect(rows.map((r) => r['created_at']), [day.toIso8601String(), day.toIso8601String()]);
  });

  test('the screens show a linked debt at its account balance and prefill one month of interest', () {
    final card = Account(
        id: 3, name: 'UAT_Card', type: 'Credit Card', balance: -60000, icon: 'x',
        color: '#000000', isShared: false, createdAt: DateTime(2026));
    final debt = DebtLoan(
        name: 'UAT_Card dues', type: 'credit_card', balance: 50000, originalAmount: 50000,
        interestRate: 42, monthlyPayment: 5000, startDate: DateTime(2026), createdAt: DateTime(2026),
        linkedAccountId: 3);
    expect(debt.withLinkedBalance([card]).balance, 60000);
    expect(debt.withLinkedBalance([card.copyWith(isArchived: true)]).balance, 50000);
    expect(debt.withLinkedBalance([card.copyWith(balance: 5000)]).balance, 0);
    expect(debt.copyWith(linkedAccountId: null).withLinkedBalance([card]).balance, 50000);
    expect(debt.copyWith(balance: 500000, interestRate: 10).monthInterestMinor, 416667);
  });
}
