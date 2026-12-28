import 'package:flutter/material.dart';

import '../../../core/analytics/budget_recovery.dart';
import '../../../core/analytics/daily_budget_calculator.dart';
import '../../../core/utils/currency_formatter.dart';
import '../../../theme/app_theme.dart';
import '../../../widgets/common/glassmorphism_card.dart';
import '../../../widgets/common/page_hero.dart';
import 'budget_recovery_indicator.dart';
import 'financial_info.dart';

class MoneyMapOverview extends StatelessWidget {
  const MoneyMapOverview({
    super.key,
    required this.summary,
    required this.currency,
    required this.incomeMinor,
    required this.allocatedMinor,
    required this.currentMonth,
    required this.futureMonth,
    this.header,
  });

  final DailyBudgetMonthSummary summary;
  final String currency;
  final int incomeMinor;
  final int allocatedMinor;
  final bool currentMonth;
  final bool futureMonth;

  /// Stands on the hero above the lead figure, from one screen edge to the other.
  final Widget? header;

  String _format(int amount) => CurrencyFormatter.format(
        amount / 100,
        currency,
        locale: currency == 'INR' ? 'en_IN' : null,
      );

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final palette = AppPalette.of(context);
    final hasBudget = summary.totalBudgetMinor > 0;
    final today = currentMonth && hasBudget ? summary.today : null;
    final headline =
        today == null ? summary.remainingMinor : summary.safeTodayMinor!;
    final overspent = headline < 0;
    // Spending dated later this month leaves less than today's allowance.
    final capped = today != null && headline < today.remainingMinor;
    final heroLabel = currentMonth
        ? 'Safe to Spend Today'
        : futureMonth
            ? 'Planned spending'
            : 'Month-end balance';
    final displayAmount = futureMonth ? summary.totalBudgetMinor : headline;
    final exceeded = summary.remainingMinor < 0;
    // A capped headline is the month's deficit, not today's, so no daily recovery.
    final recovery = today != null && overspent && !capped
        ? BudgetRecoveryProjection.project(summary)
        : null;
    final progress = hasBudget
        ? (summary.totalSpentMinor / summary.totalBudgetMinor).clamp(0.0, 1.0)
        : null;

    final lead = hasBudget ? _format(displayAmount) : 'No spending budget';
    final leadStyle = hasBudget
        ? text.displayMedium?.copyWith(color: overspent && !futureMonth ? palette.expense : null)
        : text.headlineMedium;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PageHero(
          padding: const EdgeInsets.fromLTRB(0, 8, 0, 12), // 24 with the empty space under the last figures
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (header != null) header!,
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (currentMonth) ...[
                      const SizedBox(height: 4),
                      FinancialValue(FinancialMetric.today, lead, label: heroLabel, style: leadStyle),
                    ] else ...[
                      Text(heroLabel, style: text.labelMedium),
                      const SizedBox(height: 4),
                      FittedBox(fit: BoxFit.scaleDown, child: Text(lead, style: leadStyle)),
                    ],
                    const SizedBox(height: 4),
                    if (today != null) ...[
                      Text(
                        capped
                            ? overspent
                                ? 'Spending recorded for later this month uses the rest of this month’s budget'
                                : 'Left after spending recorded for later this month'
                            : overspent
                                ? 'Today’s allowance exceeded'
                                : 'Left after today’s spending',
                        style: text.bodySmall,
                      ),
                      const SizedBox(height: 16),
                      FinancialGrid([
                        FinancialValue(FinancialMetric.base, _format(today.baseAllowanceMinor)),
                        FinancialValue(FinancialMetric.rollover, _format(today.carriedInMinor)),
                      ]),
                    ] else ...[
                      Text(
                        !hasBudget
                            ? 'Set a spending budget in Plan to see your allowance.'
                            : futureMonth
                                ? 'Daily rollover starts when this month begins.'
                                : 'Rollover stays within its original month.',
                        style: text.bodySmall,
                      ),
                      const SizedBox(height: 12),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (recovery != null) ...[
                BudgetRecoveryIndicator(projection: recovery, currency: currency),
                const SizedBox(height: 24),
              ],
              Text('Monthly overview', style: text.titleMedium),
              const SizedBox(height: 8),
              GlassmorphismCard(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 4), // the figures bring the rest of the space
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    FinancialGrid([
                      FinancialValue(FinancialMetric.eligibleSpending, _format(summary.totalSpentMinor),
                          style: text.titleLarge),
                      FinancialValue(FinancialMetric.monthlyBudget, _format(summary.totalBudgetMinor),
                          style: text.titleLarge),
                    ]),
                    if (progress != null) ...[
                      const SizedBox(height: 4),
                      LinearProgressIndicator(
                        value: progress,
                        color: exceeded ? palette.expense : null,
                        borderRadius: BorderRadius.circular(4),
                        semanticsLabel: 'Monthly spending progress',
                        semanticsValue:
                            '${_format(summary.totalSpentMinor)} spent of ${_format(summary.totalBudgetMinor)}',
                      ),
                      const SizedBox(height: 8),
                    ],
                    FinancialGrid([
                      if (progress != null)
                        FinancialValue(
                          exceeded ? FinancialMetric.exceeded : FinancialMetric.remainingBudget,
                          _format(summary.remainingMinor.abs()),
                          style: exceeded ? text.titleMedium?.copyWith(color: palette.expense) : null,
                        ),
                      FinancialValue(FinancialMetric.plannedIncome, _format(incomeMinor)),
                      FinancialValue(FinancialMetric.allocatedIncome, _format(allocatedMinor)),
                      FinancialValue(FinancialMetric.unallocatedIncome, _format(incomeMinor - allocatedMinor)),
                      if (!currentMonth && !futureMonth && hasBudget && !exceeded)
                        FinancialValue(FinancialMetric.savings, _format(summary.remainingMinor)),
                    ]),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
