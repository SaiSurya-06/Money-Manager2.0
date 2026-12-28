import '../database/daos/transaction_dao.dart';
import '../database/daos/category_dao.dart';
import '../database/daos/budget_dao.dart';
import '../database/daos/savings_goal_dao.dart';
import '../database/daos/debt_loan_dao.dart';
import '../database/daos/account_dao.dart';
import '../database/database.dart';
import 'financial_snapshot.dart';
import 'package:flutter/foundation.dart';

class FinancialSnapshotBuilder {
  FinancialSnapshotBuilder({DateTime Function()? clock}) : _clock = clock ?? DateTime.now;

  final DateTime Function() _clock;
  final TransactionDao _transactionDao = TransactionDao();
  final CategoryDao _categoryDao = CategoryDao();
  final BudgetDao _budgetDao = BudgetDao();
  final SavingsGoalDao _savingsGoalDao = SavingsGoalDao();
  final DebtLoanDao _debtLoanDao = DebtLoanDao();
  final AccountDao _accountDao = AccountDao();

  /// The day [month] is analysed as of: today for the current month, the last
  /// day for a month that is over and the first day for one that has not begun,
  /// so burn rates never divide a closed month by today's day number (#2).
  static DateTime analysisDate(String month, DateTime now) {
    final parts = month.split('-');
    final year = int.parse(parts[0]), monthNumber = int.parse(parts[1]);
    final key = year * 12 + monthNumber;
    final nowKey = now.year * 12 + now.month;
    if (key == nowKey) return now;
    return key < nowKey ? DateTime(year, monthNumber + 1, 0) : DateTime(year, monthNumber);
  }

  /// Completed months before the selected one that the forecasts and the income stability
  /// read. Older entries are not loaded: they cannot change a figure of the last two years.
  /// shortcut: a longer history is not read, raise this if forecasts need it.
  static const historyMonths = 24;

  /// 'yyyy-MM' of the first month the snapshot reads for [month].
  static String historyStart(String month) {
    final parts = month.split('-');
    final first = DateTime(int.parse(parts[0]), int.parse(parts[1]) - historyMonths);
    return '${first.year.toString().padLeft(4, '0')}-${first.month.toString().padLeft(2, '0')}';
  }

  Future<FinancialSnapshot> build(String month) async {
    final now = _clock();
    final transactions = await _transactionDao.getTransactionsFromMonth(historyStart(month));
    final categories = await _categoryDao.getAllCategories();
    final budgets = await _budgetDao.getBudgetsForMonth(month);
    final goals = await _savingsGoalDao.getAllSavingsGoals();
    final debts = await _debtLoanDao.getAllDebtLoans();
    // An archived account's balance is not spendable cash (A12).
    final accounts = await _accountDao.getAllAccounts(includeArchived: false);

    double estimatedIncome = 0.0;
    try {
      final db = await AppDatabase.instance.database;
      final results = await db.query(
        'planning_meta',
        where: 'month = ?',
        whereArgs: [month],
      );
      if (results.isNotEmpty) {
        estimatedIncome = (results.first['estimated_income'] as num).toDouble();
      }
    } catch (e, stack) {
      debugPrint('[FinancialSnapshotBuilder] Error querying planning_meta for estimatedIncome: $e\n$stack');
    }

    return FinancialSnapshot(
      transactions: transactions,
      categories: categories,
      budgets: budgets,
      goals: goals,
      debts: debts,
      accounts: accounts,
      selectedMonth: month,
      selectedDate: analysisDate(month, now),
      isClosedMonth: analysisDate(month, now).isBefore(DateTime(now.year, now.month)),
      estimatedIncome: estimatedIncome,
    );
  }
}
