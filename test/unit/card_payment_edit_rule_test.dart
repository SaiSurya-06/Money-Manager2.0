import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/core/database/daos/transaction_dao.dart';
import 'package:money_manager/models/transaction.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' hide Transaction;

import 'real_ledger_support.dart';

/// Editing one entry keeps the protected Credit Card Payment category for payments into a
/// card, as saving a new entry and bulk change already do. Disposable INR data.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late RealLedger ledger;
  late Database db;
  late TransactionDao dao;
  late int bank, card, food, cardPayment;

  setUp(() async {
    ledger = await RealLedger.open();
    db = ledger.db;
    dao = TransactionDao();
    Future<int> category(String name) async =>
        (await db.query('category', where: 'name = ?', whereArgs: [name])).single['id']! as int;
    food = await category('Food');
    cardPayment = await category('Credit Card Payment');
    bank = await ledger.account('UAT_Bank');
    card = await ledger.account('UAT_Card', type: 'Credit Card');
  });

  tearDown(() => ledger.dispose());

  Transaction entry(String title, double amount, int category, {int? to}) => Transaction(
        accountId: bank, categoryId: category, title: title, amount: amount, type: 'expense',
        date: DateTime(2026, 12, 4), transferToAccountId: to, isPrivate: false,
        createdAt: DateTime(2026, 12, 1),
      );

  Future<List<Map<String, Object?>>> snapshot() async => [
        ...await db.query('transaction_log', orderBy: 'id'),
        ...await db.query('account', columns: ['id', 'balance_minor'], orderBy: 'id'),
      ];

  test('an expense cannot be moved to Credit Card Payment without a card', () async {
    final saved = (await dao.getTransaction(await dao.insertTransaction(entry('UAT_Lunch', 500, food))))!;
    final before = await snapshot();

    await expectLater(dao.updateTransaction(saved.copyWith(categoryId: cardPayment), saved),
        throwsStateError);
    await expectLater(dao.updateBatch([saved.copyWith(categoryId: cardPayment)], [saved]),
        throwsStateError);
    expect(await snapshot(), before, reason: 'nothing is saved and no balance moves');
  });

  test('a card payment can be edited but not turned into plain spending under that category', () async {
    final id = await dao.insertTransaction(entry('UAT_Card bill', 12000, cardPayment, to: card));
    var saved = (await dao.getTransaction(id))!;

    await dao.updateTransaction(saved.copyWith(title: 'UAT_HDFC bill', amount: 15000), saved);
    saved = (await dao.getTransaction(id))!;
    await dao.updateBatch([saved.copyWith(amount: 16000)], [saved]);
    saved = (await dao.getTransaction(id))!;
    expect((saved.title, saved.amountMinorUnits, saved.transferToAccountId),
        ('UAT_HDFC bill', 1600000, card));

    await expectLater(
        dao.updateTransaction(saved.copyWith(transferToAccountId: null), saved), throwsStateError);
    expect((await dao.getTransaction(id))!.transferToAccountId, card);
  });

  test('an older entry that already uses the category without a card can still be retitled', () async {
    final id = await ledger.entry(bank, cardPayment, 'expense', 30000, date: '2026-11-20');
    final saved = (await dao.getTransaction(id))!;

    await dao.updateTransaction(saved.copyWith(title: 'UAT_Old bill'), saved);
    expect((await dao.getTransaction(id))!.title, 'UAT_Old bill');
  });
}
