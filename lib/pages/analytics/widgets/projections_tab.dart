import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/analytics/goal_odds.dart';
import '../../../core/utils/currency_formatter.dart';
import '../../../models/transaction.dart';
import '../../../widgets/common/empty_state.dart';
import '../../../widgets/common/glassmorphism_card.dart';
import '../../../widgets/common/notice.dart';
import '../../../widgets/common/page_hero.dart';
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

    final text = Theme.of(context).textTheme;
    final palette = AppPalette.of(context);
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
        // Live impact result metrics
        PageHero(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Projected Runway', style: text.labelMedium),
              const SizedBox(height: 4),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  newRunwayDays.isInfinite ? '∞' : '${newRunwayDays.toStringAsFixed(0)} Days',
                  style: text.displayMedium,
                ),
              ),
              const SizedBox(height: 16),
              _buildFigure(
                'New Savings Rate',
                '${newSavingsRate.toStringAsFixed(1)}%',
                color: newSavingsRate > 0 ? palette.income : palette.expense,
                style: text.titleMedium,
              ),
            ],
          ),
        ),

        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Sparse Data warning banner
              if (isSparseData) ...[
                Notice(
                  icon: Icons.info_outline,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Sparse Transaction History', style: text.titleSmall),
                      const SizedBox(height: 4),
                      Text(
                        'You have logged only ${transactions.length} transactions. AI projections and Monte Carlo simulations require a larger dataset to model variance accurately and may be highly speculative.',
                        style: text.bodySmall?.copyWith(color: palette.ink),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 24),
              ],

              // What-If Scenario Modeler
              Text('Interactive What-If Scenario Modeler', style: text.titleMedium),
              const SizedBox(height: 8),
              GlassmorphismCard(
                padding: const EdgeInsets.symmetric(vertical: 16), // a slider brings its own side margin
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Optimize Category Budgets', style: text.titleSmall),
                          const SizedBox(height: 4),
                          Text(
                            'Adjust sliders to model budget cuts or increases (up to 200%) and see instant runway/savings projections.',
                            style: text.bodySmall,
                          ),
                        ],
                      ),
                    ),

                    // Build list of categories with slider
                    for (var cat in categories.where((c) => c.type == 'expense' || c.type == 'both'))
                      if ((currentCategorySpends[cat.id!] ?? 0.0) > 0)
                        _buildScenarioSliderRow(
                          categoryName: cat.name,
                          categoryId: cat.id!,
                          spent: currentCategorySpends[cat.id!] ?? 0.0,
                          currency: currency,
                        ),

                    if (savingsAdjustment != 0)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                        child: Notice(
                          icon: savingsAdjustment > 0 ? Icons.check_circle_outline : Icons.warning_amber_rounded,
                          color: savingsAdjustment > 0 ? palette.income : palette.expense,
                          child: Text(
                            savingsAdjustment > 0
                                ? 'Saving ${CurrencyFormatter.format(savingsAdjustment, currency)} this month will $runwayChange!'
                                : 'Increasing spending by ${CurrencyFormatter.format(-savingsAdjustment, currency)} this month will $runwayChange!',
                            style: text.bodyMedium,
                          ),
                        ),
                      ),
                  ],
                ),
              ),

              const SizedBox(height: 24),

              // Recurring Expense Committed vs Discretionary
              Text('Recurring Bills & Pre-Committed Income', style: text.titleMedium),
              const SizedBox(height: 8),
              GlassmorphismCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.end, // a label may wrap; the figures stay on one line
                      children: [
                        Expanded(
                          child: _buildFigure('Committed Recurring', CurrencyFormatter.format(committedRecurring, currency),
                              color: palette.expense),
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          child: _buildFigure('Discretionary Income', CurrencyFormatter.format(discretionary, currency),
                              color: palette.income),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    if (committedRecurring > (monthlyIncome * 0.5)) ...[
                      Notice(
                        icon: Icons.warning_amber_rounded,
                        color: palette.expense,
                        child: Text(
                          'Pre-committed expenses exceed 50% of your monthly income. Consider cancelling redundant subscriptions.',
                          style: text.bodyMedium,
                        ),
                      ),
                      const SizedBox(height: 16),
                    ],
                    if (recurringTxs.isEmpty)
                      Text('No active recurring transactions tracked.', style: text.bodySmall)
                    else ...[
                      Text('Active Subscriptions/Recurring Bills:', style: text.labelMedium),
                      for (var tx in recurringTxs.take(3))
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Row(
                            children: [
                              Expanded(child: Text(tx.title, overflow: TextOverflow.ellipsis, style: text.bodyMedium)),
                              const SizedBox(width: 16),
                              Text(
                                '${CurrencyFormatter.format(tx.amount, currency)} (${tx.recurrence})',
                                style: text.titleSmall,
                              ),
                            ],
                          ),
                        ),
                    ],
                  ],
                ),
              ),

              const SizedBox(height: 24),

              // Savings Goal Monte Carlo Projections
              Text('Savings Timeline Monte Carlo Simulation', style: text.titleMedium),
              const SizedBox(height: 8),
              GlassmorphismCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Probability of Hitting Goals', style: text.titleSmall),
                    const SizedBox(height: 4),
                    Text(
                      'Probability calculated from 1000 simulated savings rates reflecting historical volatility.',
                      style: text.bodySmall,
                    ),
                    if (goals.isEmpty)
                      const EmptyState('No active savings goals found.')
                    else
                      ListView.builder(
                        shrinkWrap: true,
                        padding: EdgeInsets.zero,
                        physics: const NeverScrollableScrollPhysics(),
                        itemCount: goals.length,
                        itemBuilder: (context, index) {
                          final goal = goals[index];
                          final chance = monteCarloChances[goal.id] ?? 0.0;
                          final pct = chance * 100.0;

                          return Padding(
                            padding: const EdgeInsets.only(top: 16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(goal.name, overflow: TextOverflow.ellipsis, style: text.titleSmall),
                                    ),
                                    const SizedBox(width: 16),
                                    Text(
                                      '${pct.toStringAsFixed(0)}% Probability',
                                      style: text.titleSmall?.copyWith(
                                        color: chance > 0.75
                                            ? palette.income
                                            : (chance > 0.4 ? palette.gold : palette.expense),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                Container(
                                  height: 8,
                                  decoration: BoxDecoration(
                                    color: palette.line,
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        flex: (pct).round(),
                                        child: Container(
                                          decoration: BoxDecoration(
                                            color: AppColors.gold,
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
          ),
        ),
      ],
    );
  }

  /// A label with its figure below; a long amount shrinks instead of breaking across lines.
  Widget _buildFigure(String label, String value, {Color? color, TextStyle? style}) {
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: text.labelMedium),
        const SizedBox(height: 4),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(value, style: (style ?? text.titleLarge)?.copyWith(color: color)),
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
    final text = Theme.of(context).textTheme;
    final palette = AppPalette.of(context);

    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Stack(
        children: [
          Padding(
            padding: EdgeInsets.only(top: MediaQuery.textScalerOf(context).scale(12)),
            child: Slider(
              value: currentReduction,
              onChanged: (val) {
                setState(() {
                  _scenarioReductions[categoryId] = val;
                });
              },
              min: -1.0,
              max: 1.0,
            ),
          ),
          // Over the empty top of the slider's touch target, and it keeps its own touches: they must not move the slider.
          AbsorbPointer(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  Expanded(child: Text(categoryName, overflow: TextOverflow.ellipsis, style: text.bodyMedium)),
                  const SizedBox(width: 16),
                  Text(
                    '$pctText ($amtText)',
                    style: text.titleSmall?.copyWith(
                      color: currentReduction == 0 ? palette.muted : (isIncrease ? palette.expense : palette.income),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
