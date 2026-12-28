import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../theme/app_theme.dart';

enum FinancialMetric {
  plannedIncome('Planned income',
      'Income you expect in the selected month. It does not change actual account balances.'),
  allocatedIncome('Allocated income',
      'Planned income assigned to expenses, savings, debt repayments or other commitments.'),
  unallocatedIncome('Unallocated income',
      'Planned income minus the amounts assigned to financial purposes.'),
  monthlyBudget('Monthly spending budget',
      'The amount available for eligible spending in the selected month.'),
  eligibleSpending('Eligible spending',
      'Expenses included in budget calculations. Excluded expenses still affect your actual account balances.'),
  remainingBudget('Remaining monthly budget',
      'Monthly spending budget minus eligible expenses recorded for this month.'),
  today('Available to spend today',
      'Today’s base allowance plus same-month rollover, minus today’s eligible spending, but never more than is left '
          'of this month’s budget once spending recorded for later dates is counted. A negative amount is a deficit.'),
  base('Base daily allowance',
      'The share of the monthly spending budget assigned to this date before any rollover.'),
  rollover('Previous-day rollover',
      'The unused allowance or deficit carried from the previous day in the same month.'),
  available('Total available',
      'The base allowance plus signed rollover from the previous day in the same month.'),
  actual('Actual spending',
      'Eligible expenses recorded for the selected day or period.'),
  remainingDay('Remaining after spending',
      'The day’s available allowance minus the eligible expenses already recorded.'),
  carry('Carry forward',
      'Unused allowance or a deficit that moves to the next day. The last day of a month does not carry into the next month.'),
  utilization('Budget utilization',
      'Eligible spending divided by the monthly spending budget, expressed as a percentage.'),
  savings('Budget savings',
      'Unused spending budget. This does not create an account deposit.'),
  exceeded('Budget exceeded',
      'The amount by which eligible spending exceeds the monthly budget.'),
  projected('Projected allowance',
      'The future day’s base allowance. The displayed projection excludes rollover from days that have yet to finish.'),
  cardOutstanding('Total outstanding',
      'The total amount currently owed on this credit card, including billed and unbilled amounts.'),
  cardBilled('Billed amount due',
      'The remaining unpaid amount from generated credit card statements.'),
  cardUnbilled('Unbilled amount',
      'The net outstanding amount accumulated during the current billing cycle that has not yet been included in a statement.'),
  cardClose('Statement generation date',
      'The date on which your credit card billing cycle closes. Transactions on this date are included.'),
  cardDue('Payment due date',
      'The deadline for paying the generated statement. The earliest unpaid deadline is shown.'),
  cardEstimate('Estimated statement',
      "Calculated using the transactions recorded in Money Manager. Your bank's actual statement may differ."),
  category('Category budget',
      'The amount allocated to this spending category for the selected month.');

  const FinancialMetric(this.title, this.description);
  final String title;
  final String description;
}

class FinancialLabel extends StatelessWidget {
  const FinancialLabel(this.metric, {super.key, this.label, this.style});

  final FinancialMetric metric;
  final String? label;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(child: Text(label ?? metric.title, style: style ?? Theme.of(context).textTheme.labelMedium)),
          _InfoButton(metric),
        ],
      );
}

/// Explains [metric]: a small mark close to what stands before it, in a touch target of 48.
class _InfoButton extends StatelessWidget {
  const _InfoButton(this.metric);

  final FinancialMetric metric;

  @override
  Widget build(BuildContext context) => Transform.translate(
        offset: const Offset(-8, 0),
        child: IconButton(
          constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
          icon: const Icon(Icons.info_outline, size: 16),
          color: AppPalette.of(context).muted,
          tooltip: 'About ${metric.title.toLowerCase()}',
          onPressed: () => showDialog<void>(
            context: context,
            builder: (dialogContext) => AlertDialog(
              scrollable: true,
              title: Text(metric.title),
              content: Text(metric.description),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: const Text('Close'),
                ),
              ],
            ),
          ),
        ),
      );
}

/// A figure under its label. The info button stands beside the figure, so a long label has the line to itself.
class FinancialValue extends StatelessWidget {
  const FinancialValue(this.metric, this.value, {super.key, this.label, this.style});
  final FinancialMetric metric;
  final String value;

  /// Shown instead of the metric's own title.
  final String? label;

  /// The figure's style, titleMedium by default.
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final style = this.style ?? text.titleMedium!;
    final line = MediaQuery.textScalerOf(context).scale(style.fontSize!) * style.height!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        // The button makes the figure's row 48 high; the label moves down to 4 above the figure itself.
        Transform.translate(
          offset: Offset(0, math.max(0, 48 - line) / 2 - 4),
          child: Padding(
            padding: const EdgeInsetsDirectional.only(end: 8),
            child: Text(label ?? metric.title, style: text.labelMedium),
          ),
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(child: FittedBox(fit: BoxFit.scaleDown, child: Text(value, style: style))),
            _InfoButton(metric),
          ],
        ),
      ],
    );
  }
}

/// Figures in two even columns, or under each other where the screen is narrow or the text large.
class FinancialGrid extends StatelessWidget {
  const FinancialGrid(this.values, {super.key});

  final List<Widget> values;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, constraints) {
          final columns = constraints.maxWidth >= 270 && MediaQuery.textScalerOf(context).scale(14) <= 20 ? 2 : 1;
          return Wrap(
            crossAxisAlignment: WrapCrossAlignment.end, // the figures share a line when one label needs two
            children: [
              // No gap: the info button of the first column ends in empty space.
              for (final value in values) SizedBox(width: constraints.maxWidth / columns, child: value),
            ],
          );
        },
      );
}
