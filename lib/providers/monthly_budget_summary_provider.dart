import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/analytics/daily_budget_calculator.dart';
import '../core/utils/money.dart';
import '../models/budget.dart';
import '../models/transaction.dart';
import 'budgets_provider.dart';
import 'money_intelligence_provider.dart';
import 'planning_state_provider.dart';
import 'transactions_provider.dart';

/// Plan groups whose budgets are money set aside, not money to spend (#31).
const savingsBudgetGroups = {'Savings', 'Investments'};

/// The month's spending limit on the Money Map, also used by Trend Analytics (AN-07). With a saved plan
/// ([planIncomeMinor] above zero) that is completed, or with no budget set, it is the plan's Needs and Wants
/// share, so the figure does not jump when one category budget is saved (#31); otherwise the [budgets]
/// outside the Savings and Investments groups.
int moneyMapLimitMinor(List<Budget> budgets,
    {int planIncomeMinor = 0, double needsPct = 0, double wantsPct = 0, bool planCompleted = false}) {
  if (planIncomeMinor > 0 && (planCompleted || budgets.isEmpty)) {
    final basisPoints = ((needsPct + wantsPct) * 100).round();
    return (planIncomeMinor * basisPoints + 5000) ~/ 10000;
  }
  return budgets.fold<int>(0, (sum, b) => savingsBudgetGroups.contains(b.groupName) ? sum : sum + b.limitAmountMinor);
}

/// [transactions] without those in a category budgeted in the Savings or Investments group: an SIP set
/// aside there is not spending against a limit that leaves those budgets out (VER-1).
List<Transaction> moneyMapSpending(List<Budget> budgets, List<Transaction> transactions) {
  final setAside = {for (final b in budgets) if (savingsBudgetGroups.contains(b.groupName)) b.categoryId};
  return setAside.isEmpty ? transactions : [for (final t in transactions) if (!setAside.contains(t.categoryId)) t];
}

final monthlyBudgetSummaryProvider =
    Provider.family<DailyBudgetMonthSummary, int?>((ref, categoryId) {
  final budget = ref.watch(budgetsProvider);
  final month = DateTime.parse('${budget.selectedMonth}-01');
  final plan = ref.watch(planningStateProvider);
  final transactions = ref.watch(
    transactionsProvider.select((state) => state.transactions),
  );
  final configured = budget.showsSpinner ? const <Budget>[] : budget.budgets;
  final income = Money.fromMajorUnits(plan.salary).minorUnits +
      Money.fromMajorUnits(plan.otherIncome).minorUnits;
  final planReady = !budget.showsSpinner && !plan.isLoading && plan.selectedMonth == budget.selectedMonth;
  final limit = categoryId != null
      ? configured.where((b) => b.categoryId == categoryId).fold<int>(0, (sum, b) => sum + b.limitAmountMinor)
      : moneyMapLimitMinor(configured,
          planIncomeMinor: planReady ? income : 0,
          needsPct: plan.needsPct,
          wantsPct: plan.wantsPct,
          planCompleted: plan.isCompleted);

  return DailySpendingCalculator.calculate(
    year: month.year,
    month: month.month,
    monthlyBudgetMinor: limit,
    transactions: categoryId == null ? moneyMapSpending(configured, transactions) : transactions,
    categoryId: categoryId,
  );
});

final selectMoneyMapMonthProvider = Provider<void Function(String)>((ref) {
  return (month) {
    ref.read(budgetsProvider.notifier).selectMonth(month);
    ref.read(planningStateProvider.notifier).changeMonth(month);
    ref.read(moneyIntelligenceProvider.notifier).selectMonth(month);
  };
});
