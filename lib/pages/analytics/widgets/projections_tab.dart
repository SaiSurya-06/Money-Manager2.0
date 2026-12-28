import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/analytics/goal_odds.dart';
import '../../../core/utils/currency_formatter.dart';
import '../../../models/transaction.dart';
import '../../../widgets/common/glassmorphism_card.dart';
import '../../../providers/analytics_provider.dart';
import '../../../providers/auth_provider.dart';
import '../../../providers/savings_goals_provider.dart';
import '../../../providers/categories_provider.dart';
import '../../../providers/transactions_provider.dart' hide DateTimeRange;
import '../trend_analytics_page.dart';
import '../../../theme/app_theme.dart';

/// The repeating expense rules still running on [today]. Split parts, card bills, transfers and
/// goal moves are not spending, and a rule whose end date has passed no longer commits money (AN-13).
@visibleForTesting
List<Transaction> activeRecurringExpenses(Iterable<Transaction> transactions, DateTime today) {
  final day = DateTime(today.year, today.month, today.day);
  return transactions.where((tx) =>
      tx.recurrence != 'none' &&
      tx.type == 'expense' &&
      tx.parentId == null &&
      !tx.isInternal &&
      (tx.recurrenceEndDate == null || !tx.recurrenceEndDate!.isBefore(day))).toList();
}

class ProjectionsTab extends ConsumerStatefulWidget {
  const ProjectionsTab({super.key});

  @override
  ConsumerState<ProjectionsTab> createState() => _ProjectionsTabState();
}

class _ProjectionsTabState extends ConsumerState<ProjectionsTab> {
  final Map<int, double> _scenarioReductions = {};
  
  // Goal odds are recomputed only when an input changes (Audit v2 #70).
  Map<int, double>? _localMonteCarloCache;
  int? _lastInputsKey;

  @override
  Widget build(BuildContext context) {
    final derivedValues = ref.watch(derivedAnalyticsProvider);
    final authState = ref.watch(authProvider);
    final goalsState = ref.watch(savingsGoalsProvider);
    final categoriesState = ref.watch(categoriesProvider);
    final analyticsState = ref.watch(analyticsProvider);

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final currency = authState.profile?.preferredCurrency ?? 'USD';

    // The whole ledger: a date range would drop rules and history (AN-02).
    final transactions = ref.watch(transactionsProvider.select((s) => s.transactions));
    final goals = goalsState.goals;
    final categories = categoriesState.categories;
    final cashBalance = derivedValues.cashBalance;
    final burnRateDays = derivedValues.burnRateDays;
    final monthlyIncome = derivedValues.monthlyIncome;
    final monthlyExpense = derivedValues.monthlyExpense;
    final dailyBurnRate = derivedValues.dailyBurnRate;
    final currentCategorySpends = derivedValues.currentCategorySpends;

    // 1. Calculate locally cached Monte Carlo simulations
    final thisMonthSavings = monthlyIncome - monthlyExpense;

    // The finished months the goal cards read; without one GoalOdds uses this month (AN-01, AN-04).
    final monthlySavings = scoredMonths(analyticsState.completedHistory).map((d) => d.income - d.expense).toList();
    final inputsKey = GoalOdds.inputsKey(goals, monthlySavings, thisMonthSavings);
    if (_localMonteCarloCache == null || inputsKey != _lastInputsKey) {
      _localMonteCarloCache = GoalOdds.simulate(goals, monthlySavings, thisMonthSavings, now: DateTime.now());
      _lastInputsKey = inputsKey;
    }
    final monteCarloChances = _localMonteCarloCache!;

    // 2. Recurring Expense committed
    final recurringTxs = activeRecurringExpenses(transactions, DateTime.now());
    double committedRecurring = 0.0;
    for (var tx in recurringTxs) {
      double monthlyEquiv = 0.0;
      switch (tx.recurrence) {
        case 'daily': monthlyEquiv = tx.amount * 30.43; break;
        case 'weekly': monthlyEquiv = tx.amount * 4.35; break;
        case 'monthly': monthlyEquiv = tx.amount; break;
        case 'yearly': monthlyEquiv = tx.amount / 12.0; break;
      }
      committedRecurring += monthlyEquiv;
    }
    double discretionary = monthlyIncome - committedRecurring;

    // What-If Scenario Calculation
    double savingsAdjustment = 0.0;
    _scenarioReductions.forEach((catId, reduction) {
      final spent = currentCategorySpends[catId] ?? 0.0;
      savingsAdjustment += spent * reduction;
    });

    final newExpense = (monthlyExpense - savingsAdjustment).clamp(0.0, double.infinity);
    final newSavingsRate = monthlyIncome > 0 ? ((monthlyIncome - newExpense) / monthlyIncome * 100) : 0.0;
    // On the burn rate's own basis, the last 30 days, less what the sliders take off this month,
    // so the runway change below compares like with like (AN-06).
    final newDailyBurn = burnRateDays > 0
        ? (dailyBurnRate - savingsAdjustment / burnRateDays).clamp(0.0, double.infinity)
        : 0.0;
    final runwayCash = cashBalance < 0 ? 0.0 : cashBalance;
    final newRunwayDays = newDailyBurn > 0 ? (runwayCash / newDailyBurn) : double.infinity;
    final oldRunwayDays = dailyBurnRate > 0 ? (runwayCash / dailyBurnRate) : double.infinity;
    final runwayChange = newRunwayDays == oldRunwayDays
        ? 'leave your runway unchanged'
        : newRunwayDays.isInfinite
            ? 'make your runway ∞'
            : oldRunwayDays.isInfinite
                ? 'bring your runway to ${newRunwayDays.toStringAsFixed(0)} days'
                : '${newRunwayDays > oldRunwayDays ? 'increase' : 'reduce'} your runway by ${(newRunwayDays - oldRunwayDays).abs().toStringAsFixed(0)} days';

    final isSparseData = transactions.length < 10;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Sparse Data warning banner
        if (isSparseData) ...[
          Container(
            margin: const EdgeInsets.only(bottom: 16),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.amber.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: Colors.amber.withValues(alpha: 0.4), width: 1),
            ),
            child: Row(
              children: [
                const Icon(Icons.info_outline, color: Colors.amber, size: 22),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Sparse Transaction History',
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Colors.amber),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'You have logged only ${transactions.length} transactions. AI projections and Monte Carlo simulations require a larger dataset to model variance accurately and may be highly speculative.',
                        style: TextStyle(fontSize: 11, color: isDark ? Colors.white70 : Colors.black87, height: 1.3),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],

        // What-If Scenario Modeler
        Text(
          'Interactive What-If Scenario Modeler',
          style: TextStyle(
            fontSize: 10, 
            color: isDark ? Colors.white38 : Colors.black38, 
            fontWeight: FontWeight.bold, 
            letterSpacing: 1.0
          ),
        ),
        const SizedBox(height: 8),
        GlassmorphismCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Optimize Category Budgets',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
              ),
              const SizedBox(height: 4),
              const Text(
                'Adjust sliders to model budget cuts or increases (up to 200%) and see instant runway/savings projections.',
                style: TextStyle(color: Colors.grey, fontSize: 11),
              ),
              const SizedBox(height: 16),

              // Build list of categories with slider
              for (var cat in categories.where((c) => c.type == 'expense' || c.type == 'both')) ...[
                if ((currentCategorySpends[cat.id!] ?? 0.0) > 0) ...[
                  _buildScenarioSliderRow(
                    categoryName: cat.name,
                    categoryId: cat.id!,
                    spent: currentCategorySpends[cat.id!] ?? 0.0,
                    currency: currency,
                  ),
                  const SizedBox(height: 10),
                ],
              ],

              const Divider(height: 20, thickness: 0.5),

              // Live impact result metrics
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('New Savings Rate', style: TextStyle(color: Colors.grey, fontSize: 10)),
                      const SizedBox(height: 4),
                      Text(
                        '${newSavingsRate.toStringAsFixed(1)}%',
                        style: TextStyle(
                          fontWeight: FontWeight.bold, 
                          fontSize: 14, 
                          color: newSavingsRate > 0 ? Colors.green : AppColors.expense
                        ),
                      ),
                    ],
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      const Text('Projected Runway', style: TextStyle(color: Colors.grey, fontSize: 10)),
                      const SizedBox(height: 4),
                      Text(
                        newRunwayDays.isInfinite ? '∞' : '${newRunwayDays.toStringAsFixed(0)} Days',
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: Colors.blue),
                      ),
                    ],
                  ),
                ],
              ),

              if (savingsAdjustment != 0) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: savingsAdjustment > 0 ? Colors.green.withValues(alpha: 0.1) : AppColors.expense.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        savingsAdjustment > 0 ? Icons.check_circle_outline : Icons.warning_amber_rounded, 
                        color: savingsAdjustment > 0 ? Colors.green : AppColors.expense, 
                        size: 16
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          savingsAdjustment > 0
                              ? 'Saving ${CurrencyFormatter.format(savingsAdjustment, currency)} this month will $runwayChange!'
                              : 'Increasing spending by ${CurrencyFormatter.format(-savingsAdjustment, currency)} this month will $runwayChange!',
                          style: TextStyle(
                            color: savingsAdjustment > 0 ? Colors.green : AppColors.expense, 
                            fontSize: 10, 
                            fontWeight: FontWeight.bold
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),

        const SizedBox(height: 16),

        // Recurring Expense Committed vs Discretionary
        Text(
          'Recurring Bills & Pre-Committed Income',
          style: TextStyle(
            fontSize: 10, 
            color: isDark ? Colors.white38 : Colors.black38, 
            fontWeight: FontWeight.bold, 
            letterSpacing: 1.0
          ),
        ),
        const SizedBox(height: 8),
        GlassmorphismCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Committed Recurring', style: TextStyle(color: Colors.grey, fontSize: 11)),
                      const SizedBox(height: 4),
                      Text(
                        CurrencyFormatter.format(committedRecurring, currency),
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: AppColors.expense),
                      ),
                    ],
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      const Text('Discretionary Income', style: TextStyle(color: Colors.grey, fontSize: 11)),
                      const SizedBox(height: 4),
                      Text(
                        CurrencyFormatter.format(discretionary, currency),
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: Colors.green),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 14),
              if (committedRecurring > (monthlyIncome * 0.5))
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: AppColors.expense.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Row(
                    children: [
                      Icon(Icons.warning_amber_rounded, color: AppColors.expense, size: 16),
                      SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Pre-committed expenses exceed 50% of your monthly income. Consider cancelling redundant subscriptions.',
                          style: TextStyle(color: AppColors.expense, fontSize: 10, fontWeight: FontWeight.bold),
                        ),
                      ),
                    ],
                  ),
                ),
              if (recurringTxs.isEmpty)
                const Padding(
                  padding: EdgeInsets.only(top: 10),
                  child: Text('No active recurring transactions tracked.', style: TextStyle(color: Colors.grey, fontSize: 11)),
                )
              else ...[
                const SizedBox(height: 10),
                const Text('Active Subscriptions/Recurring Bills:', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                const SizedBox(height: 6),
                for (var tx in recurringTxs.take(3)) ...[
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4.0),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(tx.title, style: const TextStyle(fontSize: 12)),
                        Text(
                          '${CurrencyFormatter.format(tx.amount, currency)} (${tx.recurrence})',
                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ],
          ),
        ),

        const SizedBox(height: 16),

        // Savings Goal Monte Carlo Projections
        Text(
          'Savings Timeline Monte Carlo Simulation',
          style: TextStyle(
            fontSize: 10, 
            color: isDark ? Colors.white38 : Colors.black38, 
            fontWeight: FontWeight.bold, 
            letterSpacing: 1.0
          ),
        ),
        const SizedBox(height: 8),
        GlassmorphismCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Probability of Hitting Goals',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
              ),
              const SizedBox(height: 4),
              const Text(
                'Probability calculated from 1000 simulated savings rates reflecting historical volatility.',
                style: TextStyle(color: Colors.grey, fontSize: 11),
              ),
              const SizedBox(height: 14),
              if (goals.isEmpty)
                const Center(
                  child: Padding(
                    padding: EdgeInsets.symmetric(vertical: 20),
                    child: Text('No active savings goals found.', style: TextStyle(color: Colors.grey)),
                  ),
                )
              else
                ListView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: goals.length,
                  itemBuilder: (context, index) {
                    final goal = goals[index];
                    final chance = monteCarloChances[goal.id] ?? 0.0;
                    final pct = chance * 100.0;

                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8.0),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(goal.name, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                              Text(
                                '${pct.toStringAsFixed(0)}% Probability',
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 12,
                                  color: chance > 0.75 
                                      ? Colors.green 
                                      : (chance > 0.4 ? Colors.orange : AppColors.expense),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Container(
                            height: 8,
                            decoration: BoxDecoration(
                              color: isDark ? Colors.white10 : Colors.black.withValues(alpha: 0.04),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  flex: (pct).round(),
                                  child: Container(
                                    decoration: BoxDecoration(
                                      color: chance > 0.75 
                                          ? Colors.green 
                                          : (chance > 0.4 ? Colors.orange : AppColors.expense),
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                  ),
                                ),
                                Expanded(
                                  flex: (100 - pct).round(),
                                  child: const SizedBox.shrink(),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildScenarioSliderRow({
    required String categoryName,
    required int categoryId,
    required double spent,
    required String currency,
  }) {
    final currentReduction = _scenarioReductions[categoryId] ?? 0.0;
    final isIncrease = currentReduction < 0;
    final pctText = isIncrease 
        ? '+${(-currentReduction * 100).toStringAsFixed(0)}%'
        : '-${(currentReduction * 100).toStringAsFixed(0)}%';
    final amtText = CurrencyFormatter.format(spent * currentReduction.abs(), currency);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(categoryName, style: const TextStyle(fontWeight: FontWeight.w500, fontSize: 12)),
            Text(
              '$pctText ($amtText)',
              style: TextStyle(
                fontWeight: FontWeight.bold, 
                fontSize: 12, 
                color: isIncrease ? AppColors.expense : Colors.green
              ),
            ),
          ],
        ),
        Slider(
          value: currentReduction,
          onChanged: (val) {
            setState(() {
              _scenarioReductions[categoryId] = val;
            });
          },
          min: -1.0,
          max: 1.0,
          activeColor: AppColors.expense,
          inactiveColor: Colors.grey.withValues(alpha: 0.2),
        ),
      ],
    );
  }
}
