import '../../models/transaction.dart';
import '../../models/category.dart';
import '../../models/budget.dart';
import '../../models/savings_goal.dart';
import '../../models/debt_loan.dart';
import '../../models/account.dart';

class FinancialSnapshot {
  final List<Transaction> transactions;
  final List<Category> categories;
  final List<Budget> budgets;
  final List<SavingsGoal> goals;
  final List<DebtLoan> debts;
  final List<Account> accounts;
  final String selectedMonth; // e.g. '2026-07'
  final DateTime selectedDate;
  /// True when [selectedMonth] is over: figures are final, so nothing is forecast.
  final bool isClosedMonth;
  final double estimatedIncome;

  const FinancialSnapshot({
    required this.transactions,
    required this.categories,
    required this.budgets,
    required this.goals,
    required this.debts,
    required this.accounts,
    required this.selectedMonth,
    required this.selectedDate,
    this.isClosedMonth = false,
    this.estimatedIncome = 0.0,
  });

  String get snapshotId {
    // Generate a unique fingerprint based on content to detect database changes
    // Every field the insights read goes into the key, so an edit to a category, type, date,
    // budget flag, destination or parent refreshes them (Audit v2 #52).
    final txFingerprint = Object.hashAll(transactions.map((tx) => Object.hash(
        tx.id, tx.amountMinorUnits, tx.categoryId, tx.subcategoryId, tx.type, tx.date,
        tx.isBudgetIncluded, tx.accountId, tx.parentId, tx.transferToAccountId, tx.note, tx.recurrence)));
    final double budgetSum = budgets.fold(0.0, (sum, b) => sum + b.limitAmount + (b.id ?? 0));
    final double goalSum = goals.fold(0.0, (sum, g) => sum + g.currentAmount + (g.id ?? 0));
    final double debtSum = debts.fold(0.0, (sum, d) => sum + d.balance + (d.id ?? 0));
    final double accSum = accounts.fold(0.0, (sum, a) => sum + a.balance + (a.id ?? 0));
    return '${selectedMonth}_d${selectedDate.day}${isClosedMonth ? 'c' : ''}_${transactions.length}_${txFingerprint}_${budgetSum.toStringAsFixed(2)}_${goalSum.toStringAsFixed(2)}_${debtSum.toStringAsFixed(2)}_${accSum.toStringAsFixed(2)}';
  }

  Map<String, dynamic> toJson() => {
        'transactionsCount': transactions.length,
        'categoriesCount': categories.length,
        'budgetsCount': budgets.length,
        'goalsCount': goals.length,
        'debtsCount': debts.length,
        'accountsCount': accounts.length,
        'selectedMonth': selectedMonth,
        'selectedDate': selectedDate.toIso8601String(),
        'snapshotId': snapshotId,
      };
}
