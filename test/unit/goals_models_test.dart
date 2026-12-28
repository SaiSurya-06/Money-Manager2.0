import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/core/finance/ledger_rules.dart';
import 'package:money_manager/models/account.dart';
import 'package:money_manager/models/category.dart';
import 'package:money_manager/models/savings_goal.dart';
import 'package:money_manager/models/transaction.dart';

Account _account(String type, double balance, {double? limit, int? opening}) => Account(
      id: 1,
      name: 'Test',
      type: type,
      balance: balance,
      icon: 'i',
      color: 'c',
      isShared: false,
      createdAt: DateTime(2025, 1, 1),
      limitAmount: limit,
      openingBalanceMinor: opening,
    );

void main() {
  test('copyWith can clear a goal target date and keeps it when not given', () {
    final goal = SavingsGoal(
        name: 'Trip',
        targetAmount: 100,
        targetDate: DateTime(2030, 1, 1),
        color: 'c',
        icon: 'i',
        createdAt: DateTime(2025, 1, 1));
    expect(goal.copyWith(targetDate: null).targetDate, isNull);
    expect(goal.copyWith(name: 'Other').targetDate, DateTime(2030, 1, 1));
  });

  test('an account written back keeps the opening balance it was loaded with', () {
    final loaded = Account.fromMap({
      'id': 1,
      'name': 'Bank',
      'type': 'Bank',
      'balance_minor': 8000,
      'initial_balance_minor': 5000,
      'icon': 'i',
      'color': 'c',
      'is_shared': 0,
      'created_at': '2025-01-01T00:00:00.000',
    });
    expect(loaded.toMap()['initial_balance_minor'], 5000);
    expect(loaded.toMap()['balance_minor'], 8000);
    expect(_account('Bank', 80).toMap()['initial_balance_minor'], 8000);
  });

  test('canCover: a card spends on credit, any other account needs the balance', () {
    expect(_account('Credit Card', -500, limit: 1000).canCover(50000), isTrue);
    expect(_account('Credit Card', -500, limit: 1000).canCover(50001), isFalse);
    expect(_account('Credit Card', 0).canCover(999999), isTrue);
    expect(_account('Bank', 100).canCover(10000), isTrue);
    expect(_account('Bank', 100).canCover(10001), isFalse);
  });

  test('a category limit is written to the minor-unit column and read back from it', () {
    const category = Category(
        name: 'Food', icon: 'i', color: 'c', isDefault: false, spendingLimit: 1234.5);
    final map = category.toMap();
    expect(map['spending_limit_minor'], 123450);
    expect(Category.fromMap({...map, 'spending_limit': 1.0}).spendingLimit, 1234.5);
  });

  test('parseOwnedEntry reads goal and debt notes and nothing that only looks like them', () {
    final goal = LedgerRules.parseOwnedEntry('Contribution to savings goal "Trip".');
    expect(goal?.kind, LedgerRules.goalContribution);
    expect(goal?.name, 'Trip');
    expect(LedgerRules.parseOwnedEntry('Lunch with the team'), isNull);
    expect(LedgerRules.parseOwnedEntry(null), isNull);
  });

  test('a stored goal kind makes a transaction internal; none stored leaves it alone', () {
    final base = Transaction(
        accountId: 1,
        categoryId: 1,
        amount: 10,
        type: 'expense',
        date: DateTime(2025, 1, 1),
        title: 't',
        isPrivate: false,
        createdAt: DateTime(2025, 1, 1));
    expect(base.isInternal, isFalse);
    expect(base.toMap().containsKey('entry_kind'), isFalse);
    final moved = base.copyWith(entryKind: LedgerRules.goalContribution, entryOwnerId: 3);
    expect(moved.isInternal, isTrue);
    expect(moved.toMap()['entry_owner_id'], 3);
  });
}
