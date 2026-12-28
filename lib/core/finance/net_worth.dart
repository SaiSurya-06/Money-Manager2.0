import 'package:sqflite_common/sqlite_api.dart' show DatabaseExecutor;

import '../../models/account.dart';
import '../../models/debt_loan.dart';
import '../../models/savings_goal.dart';

/// Net worth is the total of the account balances with credit cards left out, and
/// every screen takes it from here. Goals and debts are not accounts and are not
/// in it; they are read here for the screens that list them.
class NetWorth {
  final List<Account> accounts;
  final List<DebtLoan> debts;
  final List<SavingsGoal> goals;

  NetWorth(Iterable<Account> accounts, Iterable<DebtLoan> debts, Iterable<SavingsGoal> goals)
      : accounts = [for (final a in accounts) if (!a.isArchived) a],
        debts = debts.toList(),
        goals = goals.toList();

  static int _sum(Iterable<Account> list) => list.fold<int>(0, (sum, a) => sum + a.balanceMinorUnits);

  int get minor => _sum(accounts.where((a) => a.type != 'Credit Card'));

  /// The balance on the cards: negative while something is owed.
  int get cardsMinor => _sum(accounts.where((a) => a.type == 'Credit Card'));

  static Future<NetWorth> load(DatabaseExecutor db) async => NetWorth(
        (await db.query('account')).map(Account.fromMap).toList(),
        (await db.query('debt_loan')).map(DebtLoan.fromMap).toList(),
        (await db.query('savings_goal')).map(SavingsGoal.fromMap).toList(),
      );
}
