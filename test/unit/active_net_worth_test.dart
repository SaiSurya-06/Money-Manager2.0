import 'package:money_manager/providers/debts_provider.dart';
import 'package:money_manager/providers/savings_goals_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/models/account.dart';
import 'package:money_manager/providers/accounts_provider.dart';

class _AccountsFixture extends AccountsNotifier {
  @override
  Future<void> loadAccounts() async {}

  void replace(List<Account> accounts) {
    state = AccountsState(accounts: accounts);
  }
}

class _DebtsFixture extends DebtsNotifier {
  _DebtsFixture(super.ref);

  @override
  Future<void> loadDebts() async {
    state = DebtsState(debts: const [], isLoading: false);
  }
}

class _GoalsFixture extends SavingsGoalsNotifier {
  _GoalsFixture(super.ref);

  @override
  Future<void> loadGoals() async {
    state = SavingsGoalsState(goals: const [], isLoading: false);
  }
}

Account _account(double balance,
    {String type = 'Bank', bool archived = false}) {
  return Account(
    name: type,
    type: type,
    balance: balance,
    icon: '',
    color: '',
    isShared: false,
    createdAt: DateTime(2026),
    isArchived: archived,
    limitAmount: type == 'Credit Card' ? 1000 : null,
  );
}

void main() {
  test('active net worth reacts to signed balances and archive changes', () {
    final fixture = _AccountsFixture();
    final container = ProviderContainer(overrides: [
      accountsProvider.overrideWith((ref) => fixture),
      debtsProvider.overrideWith((ref) => _DebtsFixture(ref)),
      savingsGoalsProvider.overrideWith((ref) => _GoalsFixture(ref)),
    ]);
    addTearDown(container.dispose);

    expect(container.read(activeNetWorthMinorProvider), 0);
    final asset = _account(100.01);
    final liability = _account(-10, type: 'Loan');
    final card = _account(-25, type: 'Credit Card');
    final archived = _account(-7.77, type: 'Credit Card', archived: true);
    fixture.replace([asset, liability, card, archived]);
    // Credit cards are left out of net worth and totalled on their own.
    expect(container.read(activeNetWorthMinorProvider), 9001);
    expect(container.read(activeCardBalanceMinorProvider), -2500);

    fixture
        .replace([asset.copyWith(isArchived: true), liability, card, archived]);
    expect(container.read(activeNetWorthMinorProvider), -1000);

    fixture.replace([asset, liability, card.copyWith(balance: 5.03), archived]);
    expect(container.read(activeNetWorthMinorProvider), 9001);
    fixture.replace([
      _account(50000),
      _account(10000),
      _account(20000),
      _account(15000, archived: true),
      _account(-25000, type: 'Credit Card'),
      _account(2000, type: 'Credit Card'),
      _account(0, type: 'Credit Card'),
    ]);
    expect(container.read(activeNetWorthMinorProvider), 8000000);
    fixture.replace([asset.copyWith(balance: 75.01), liability, card]);
    expect(container.read(activeNetWorthMinorProvider), 6501);
    expect(asset.balanceMinorUnits, 10001);
    expect(card.balanceMinorUnits, -2500);
  });
}
