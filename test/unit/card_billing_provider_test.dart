import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:money_manager/models/account.dart';
import 'package:money_manager/models/transaction.dart';
import 'package:money_manager/providers/accounts_provider.dart';
import 'package:money_manager/providers/card_billing_provider.dart';
import 'package:money_manager/providers/transactions_provider.dart'
    hide DateTimeRange;

import 'card_billing_test.dart' as fixture;

class _Accounts extends AccountsNotifier {
  _Accounts(Account account) {
    replace(account);
  }

  void replace(Account account) => state = AccountsState(accounts: [account]);

  @override
  Future<void> loadAccounts() async {}
}

class _Transactions extends TransactionsNotifier {
  _Transactions(super.ref);
  void replace(List<Transaction> records) {
    state = TransactionsState(transactions: records, projectedTransactions: []);
  }

  @override
  Future<void> loadTransactions({bool postDue = false}) async => replace([]);
  @override
  Future<void> loadPresets() async {}
}

void main() {
  test(
      'the shared provider follows purchases, settlements, refunds, dates and settings',
      () async {
    final initial = fixture.card(-2000000);
    final accounts = _Accounts(initial);
    final day = StateProvider((_) => fixture.day(12, 2));
    final observed = Provider((ref) {
      final account = ref.watch(currentAccountProvider(2))!;
      return ref.watch(cardBillingProvider((account, ref.watch(day))).future);
    });
    final container = ProviderContainer(overrides: [
      accountsProvider.overrideWith((_) => accounts),
      transactionsProvider.overrideWith(_Transactions.new),
    ]);
    addTearDown(container.dispose);
    final subscription = container.listen(observed, (_, __) {});
    addTearDown(subscription.close);

    final records =
        container.read(transactionsProvider.notifier) as _Transactions;
    Future<void> check(int billed, int unbilled, int total) async {
      final summary = await container.read(observed);
      expect((summary.billed, summary.unbilled, summary.credit),
          (billed, unbilled, 0));
      expect(summary.billed + summary.unbilled, total);
      expect(
          container.read(currentAccountProvider(2))!.pendingPaymentMinorUnits,
          total);
    }

    await check(1000000, 1000000, 2000000);
    final purchase = fixture.entry(1, 'expense', 100001, fixture.day(12, 1));
    records.replace([purchase]);
    accounts.replace(fixture.card(-2100001));
    await check(1000000, 1100001, 2100001);

    final payment = fixture.entry(2, 'transfer', 400000, fixture.day(12, 2),
        account: 1, to: 2);
    final refund = fixture.entry(3, 'income', 101, fixture.day(12, 2));
    records.replace([purchase, payment, refund]);
    accounts.replace(fixture.card(-1699900));
    await check(599899, 1100001, 1699900);

    final schedule = fixture.setup().edit(
          enabled: true,
          today: fixture.day(12, 2),
          statementDay: 10,
          dueDay: 7,
        );
    accounts.replace(fixture.card(-1699900, config: schedule));
    expect((await container.read(observed)).nextClose, fixture.day(12, 10));
    container.read(day.notifier).state = fixture.day(12, 10);
    await check(1699900, 0, 1699900);
    expect((await container.read(observed)).oldestDue, fixture.day(12, 5));

    // A same-balance date edit must still invalidate the provider.
    records.replace(
        [purchase.copyWith(date: fixture.day(12, 11)), payment, refund]);
    await check(1599899, 100001, 1699900);
  });
}
