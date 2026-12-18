import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/analytics/daily_budget_calculator.dart';
import '../core/utils/money.dart';
import '../models/budget.dart';
import 'budgets_provider.dart';
import 'money_intelligence_provider.dart';
import 'planning_state_provider.dart';
import 'transactions_provider.dart';

/// Plan groups whose budgets are money set aside, not money to spend (#31).
const savingsBudgetGroups = {'Savings', 'Investments'};

final monthlyBudgetSummaryProvider =
    Provider.family<DailyBudgetMonthSummary, int?>((ref, categoryId) {
  final budget = ref.watch(budgetsProvider);
  final month = DateTime.parse('${budget.selectedMonth}-01');
  final plan = ref.watch(planningStateProvider);
  final transactions = ref.watch(
    transactionsProvider.select((state) => state.transactions),
  );
  final configured = budget.showsSpinner ? const <Budget>[] : budget.budgets;
  var limit = 0;
  for (final item in configured) {
    if (categoryId != null
        ? item.categoryId == categoryId
        : !savingsBudgetGroups.contains(item.groupName)) {
      limit += item.limitAmountMinor;
    }
  }
  // With a saved plan the spending budget is its Needs and Wants share, so the
  // figure does not jump when one category budget is saved (#31).
  final income = Money.fromMajorUnits(plan.salary).minorUnits +
      Money.fromMajorUnits(plan.otherIncome).minorUnits;
  final planned = categoryId == null &&
      !budget.showsSpinner &&
      !plan.isLoading &&
      plan.selectedMonth == budget.selectedMonth &&
      income > 0 &&
      (plan.isCompleted || configured.isEmpty);
  if (planned) {
    final basisPoints = ((plan.needsPct + plan.wantsPct) * 100).round();
    limit = (income * basisPoints + 5000) ~/ 10000;
  }

  return DailySpendingCalculator.calculate(
    year: month.year,
    month: month.month,
    monthlyBudgetMinor: limit,
    transactions: transactions,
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
