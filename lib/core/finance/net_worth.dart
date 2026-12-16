import 'package:sqflite_common/sqlite_api.dart' show DatabaseExecutor;

import '../../models/account.dart';
import '../../models/debt_loan.dart';
import '../../models/savings_goal.dart';

/// Net worth is assets minus liabilities, and every screen takes it from here (#66).
///
/// * Active accounts count with their signed balance. Card debt is a negative
///   card balance, so it is already in this sum.
/// * Savings goals are assets: a contribution leaves its account for the goal.
/// * Every entry on the Debts screen is a liability. Nothing stored links a
///   debt to an account, so a card tracked in both places is counted twice
///   (open blocker on #66). Names are not evidence and are never compared.
class NetWorth {
  final List<Account> accounts;
  final List<DebtLoan> debts;
  final List<SavingsGoal> goals;

  NetWorth(Iterable<Account> accounts, Iterable<DebtLoan> debts, Iterable<SavingsGoal> goals)
      : accounts = [for (final a in accounts) if (!a.isArchived) a],
        debts = debts.toList(),
        goals = goals.toList();

  int get minor =>
      accounts.fold<int>(0, (sum, a) => sum + a.balanceMinorUnits) +
      goals.fold<int>(0, (sum, g) => sum + g.currentAmountMinorUnits) -
      debts.fold<int>(0, (sum, d) => sum + d.balanceMinorUnits);

  /// Notes of ledger rows that move money between an account and a goal or debt.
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
