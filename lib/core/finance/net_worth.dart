import 'package:sqflite_common/sqlite_api.dart' show DatabaseExecutor;

import '../../models/account.dart';
import '../../models/debt_loan.dart';
import '../../models/savings_goal.dart';

/// Net worth is assets minus liabilities, and every screen takes it from here (#66).
///
/// * Active accounts count with their signed balance. Card debt is a negative
///   card balance, so it is already in this sum.
/// * Savings goals are assets: a contribution leaves its account for the goal.
/// * Debts from the Debts screen are liabilities, except one that has a card or
///   loan account of the same name: that account already holds it.
class NetWorth {
  final List<Account> accounts;
  final List<DebtLoan> debts;
  final List<SavingsGoal> goals;

  NetWorth(Iterable<Account> accounts, Iterable<DebtLoan> debts, Iterable<SavingsGoal> goals)
      : accounts = [for (final a in accounts) if (!a.isArchived) a],
        debts = _notInLedger(accounts, debts),
        goals = goals.toList();

  static String _key(String name) => name.trim().toLowerCase();

  static List<DebtLoan> _notInLedger(Iterable<Account> accounts, Iterable<DebtLoan> debts) {
    final held = {
      for (final a in accounts)
        if (!a.isArchived && (a.type == 'Credit Card' || a.type == 'Loan')) _key(a.name),
    };
    return [for (final d in debts) if (!held.contains(_key(d.name))) d];
  }

  int get minor =>
      accounts.fold<int>(0, (sum, a) => sum + a.balanceMinorUnits) +
      goals.fold<int>(0, (sum, g) => sum + g.currentAmountMinorUnits) -
      debts.fold<int>(0, (sum, d) => sum + d.balanceMinorUnits);

  /// Notes of ledger rows that only move money between an account and a counted
  /// goal or debt, so they leave net worth unchanged.
  Set<String> get neutralNotes => {
        for (final g in goals) ...[
          'Contribution to savings goal "${g.name}".',
          'Withdrawal from savings goal "${g.name}".',
        ],
        for (final d in debts) 'Payment towards debt/loan "${d.name}".',
      };

  static Future<NetWorth> load(DatabaseExecutor db) async => NetWorth(
        (await db.query('account')).map(Account.fromMap).toList(),
        (await db.query('debt_loan')).map(DebtLoan.fromMap).toList(),
        (await db.query('savings_goal')).map(SavingsGoal.fromMap).toList(),
      );
}
