import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/core/database/daos/account_dao.dart';
import 'package:money_manager/core/database/daos/transaction_dao.dart';
import 'package:money_manager/models/account.dart';

import 'real_ledger_support.dart';

// Audit v2 No. 89: account edits and bulk deletes use targeted SQL and still give the same answers.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late RealLedger ledger;
  late int category;

  setUp(() async {
    ledger = await RealLedger.open();
    category = await ledger.anyCategory();
  });

  tearDown(() => ledger.dispose());

  Future<Map<String, Object?>> row(int id) async =>
      (await ledger.db.query('account', where: 'id = ?', whereArgs: [id])).single;

  test('setting an account balance counts its income, expenses and transfers in and out', () async {
    final bank = await ledger.account('Bank');
    final wallet = await ledger.account('Wallet');
    final other = await ledger.account('Other');
    await ledger.entry(bank, category, 'income', 1000000); // +10,000.00
    await ledger.entry(bank, category, 'expense', 250000); // -2,500.00
    await ledger.entry(wallet, category, 'transfer', 300000, to: bank); // +3,000.00 into bank
    await ledger.entry(wallet, category, 'transfer', 100000,
        note: 'Transfer to target account ID: $bank'); // older row: destination only in the note
    await ledger.entry(other, category, 'expense', 999900); // must not matter

    final saved = Account.fromMap(await row(bank)).copyWith(balance: 20000.0);
    expect(await AccountDao().updateAccount(saved, updateBalance: true), 1);

    final updated = await row(bank);
    expect(updated['balance_minor'], 2000000);
    // 20,000.00 now, and the ledger moved it by +10,000 -2,500 +3,000 +1,000 = +11,500.
    expect(updated['initial_balance_minor'], 850000);
    expect((await row(other))['initial_balance_minor'], 0);
  });

  test('bulk delete removes exactly the chosen rows and their split parts', () async {
    final bank = await ledger.account('Bank');
    final keep = await ledger.entry(bank, category, 'expense', 10000);
    final doomed = await ledger.entry(bank, category, 'expense', 20000);
    final parent = await ledger.entry(bank, category, 'expense', 30000);
    final part = await ledger.entry(bank, category, 'expense', 30000, parent: parent);

    final dao = TransactionDao();
    final all = await dao.getAllTransactions();
    await dao.bulkDeleteTransactions(all.where((t) => t.id == doomed || t.id == parent).toList());

    final left = (await dao.getAllTransactions()).map((t) => t.id).toList();
    expect(left, [keep]);
    expect(left, isNot(contains(part)));
  });
}
