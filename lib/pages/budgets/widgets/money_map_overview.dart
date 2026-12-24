import 'package:flutter/material.dart';

import '../../../core/analytics/budget_recovery.dart';
import '../../../core/analytics/daily_budget_calculator.dart';
import '../../../core/utils/currency_formatter.dart';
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
  });

  final DailyBudgetMonthSummary summary;
  final String currency;
  final int incomeMinor;
  final int allocatedMinor;
  final bool currentMonth;
  final bool futureMonth;

  String _format(int amount) => CurrencyFormatter.format(
        amount / 100,
        currency,
        locale: currency == 'INR' ? 'en_IN' : null,
      );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final accent = dark ? const Color(0xFFF1CE70) : const Color(0xFF765400);
    final heroSurface =
        dark ? const Color(0xFF242117) : const Color(0xFFFFF4D7);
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

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            color: heroSurface,
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: accent.withValues(alpha: .28)),
          ),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (currentMonth)
                  FinancialLabel(FinancialMetric.today, label: heroLabel)
                else
                  Text(heroLabel, style: theme.textTheme.titleMedium),
                const SizedBox(height: 6),
                if (hasBudget)
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: AlignmentDirectional.centerStart,
                    child: Text(
                      _format(displayAmount),
                      maxLines: 1,
                      style: theme.textTheme.headlineLarge?.copyWith(
                        color:
                            overspent && !futureMonth ? colors.error : accent,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  )
                else
                  Text('No spending budget',
                      style: theme.textTheme.headlineSmall
                          ?.copyWith(color: accent)),
                if (today != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    capped
                        ? overspent
                            ? 'Spending recorded for later this month uses the rest of this month’s budget'
                            : 'Left after spending recorded for later this month'
                        : overspent
                            ? 'Today’s allowance exceeded'
                            : 'Left after today’s spending',
                    style: theme.textTheme.bodyMedium,
                  ),
                  const Divider(height: 22),
                  _metrics([
                    FinancialValue(FinancialMetric.base,
                        _format(today.baseAllowanceMinor)),
                    FinancialValue(FinancialMetric.rollover,
                        _format(today.carriedInMinor)),
                  ]),
                ] else ...[
                  const SizedBox(height: 8),
                  Text(!hasBudget
                      ? 'Set a spending budget in Plan to see your allowance.'
                      : futureMonth
                          ? 'Daily rollover starts when this month begins.'
                          : 'Rollover stays within its original month.'),
                ],
              ],
            ),
          ),
        ),
        if (recovery != null) ...[
          const SizedBox(height: 12),
          BudgetRecoveryIndicator(projection: recovery, currency: currency),
        ],
        const SizedBox(height: 24),
        Text('Monthly overview', style: theme.textTheme.titleLarge),
        const SizedBox(height: 10),
        DecoratedBox(
          decoration: BoxDecoration(
            color: colors.surfaceContainerLow,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: colors.outlineVariant),
          ),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _metrics([
                  FinancialValue(FinancialMetric.eligibleSpending,
                      _format(summary.totalSpentMinor)),
                  FinancialValue(FinancialMetric.monthlyBudget,
                      _format(summary.totalBudgetMinor)),
                ]),
                if (progress != null) ...[
                  const SizedBox(height: 12),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: LinearProgressIndicator(
                      minHeight: 8,
                      value: progress,
                      color: exceeded ? colors.error : accent,
                      backgroundColor: colors.surfaceContainerHighest,
                      semanticsLabel: 'Monthly spending progress',
                      semanticsValue:
                          '${_format(summary.totalSpentMinor)} spent of ${_format(summary.totalBudgetMinor)}',
                    ),
                  ),
                  const SizedBox(height: 12),
                  FinancialValue(
                    exceeded
                        ? FinancialMetric.exceeded
                        : FinancialMetric.remainingBudget,
                    _format(summary.remainingMinor.abs()),
                  ),
                ],
                const Divider(height: 28),
                _metrics([
                  FinancialValue(
                      FinancialMetric.plannedIncome, _format(incomeMinor)),
                  FinancialValue(
                      FinancialMetric.allocatedIncome, _format(allocatedMinor)),
                  FinancialValue(FinancialMetric.unallocatedIncome,
                      _format(incomeMinor - allocatedMinor)),
                  if (!currentMonth && !futureMonth && hasBudget && !exceeded)
                    FinancialValue(FinancialMetric.savings,
                        _format(summary.remainingMinor)),
                ]),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _metrics(List<Widget> values) => LayoutBuilder(
        builder: (context, constraints) {
          final columns = constraints.maxWidth >= 270 &&
                  MediaQuery.textScalerOf(context).scale(14) <= 20
              ? 2
              : 1;
          final width = (constraints.maxWidth - (columns - 1) * 12) / columns;
          return Wrap(
            spacing: 12,
            runSpacing: 8,
            children: [
              for (final value in values) SizedBox(width: width, child: value),
            ],
          );
        },
      );
}
