import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/core/analytics/financial_snapshot_builder.dart';
import 'package:money_manager/core/database/daos/account_dao.dart';

import 'real_ledger_support.dart';

// Audit v2 No. 89: the Assistant snapshot reads a bounded history, not the whole ledger,
// and the figures it reads are unchanged inside that window.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late RealLedger ledger;
  late int bank, category;

  setUp(() async {
    ledger = await RealLedger.open();
    bank = await ledger.account('UAT_Bank');
    category = await ledger.expenseCategory();
  });

  tearDown(() => ledger.dispose());

  test('the window starts 24 months before the selected month', () {
    expect(FinancialSnapshotBuilder.historyStart('2026-12'), '2024-12');
    expect(FinancialSnapshotBuilder.historyStart('2026-01'), '2024-01');
    expect(FinancialSnapshotBuilder.historyStart('2026-02'), '2024-02');
  });

  test('an entry before the window is not loaded, and every later one is, with exact amounts', () async {
    await ledger.entry(bank, category, 'expense', 11100, date: '2024-11-30'); // one day too old
    await ledger.entry(bank, category, 'expense', 22200, date: '2024-12-01'); // first day read
    await ledger.entry(bank, category, 'income', 3000050, date: '2026-06-15');
    await ledger.entry(bank, category, 'expense', 45075, date: '2026-12-31'); // last day of the month
    await ledger.entry(bank, category, 'expense', 5000, date: '2027-01-02'); // after the month: still read

    final snapshot = await FinancialSnapshotBuilder(clock: () => DateTime(2026, 12, 19)).build('2026-12');

    expect(snapshot.transactions.map((t) => t.amountMinorUnits), [5000, 45075, 3000050, 22200]);
    expect(snapshot.selectedMonth, '2026-12');
  });

  test('the same ledger gives the same snapshot id each time and a new one after a change', () async {
    await ledger.entry(bank, category, 'expense', 10000, date: '2026-12-01');
    final builder = FinancialSnapshotBuilder(clock: () => DateTime(2026, 12, 19));

    final first = (await builder.build('2026-12')).snapshotId;
    final again = (await builder.build('2026-12')).snapshotId;
    await ledger.entry(bank, category, 'expense', 200, date: '2026-12-02');
    final changed = (await builder.build('2026-12')).snapshotId;

    expect(again, first);
    expect(changed, isNot(first));
  });

  test('A12 an archived account and its balance are not in the snapshot', () async {
    final old = await ledger.account('UAT_OldWallet');
    await ledger.db.update('account', {'balance': 40000.0, 'balance_minor': 4000000}, where: 'id = ?', whereArgs: [old]);
    await AccountDao().archiveAccount(old);

    final snapshot = await FinancialSnapshotBuilder(clock: () => DateTime(2026, 12, 19)).build('2026-12');

    final ids = snapshot.accounts.map((a) => a.id);
    expect(ids, contains(bank));
    expect(ids, isNot(contains(old)));
  });
}
