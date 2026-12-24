import 'package:flutter/material.dart';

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
          Flexible(child: Text(label ?? metric.title, style: style)),
          IconButton(
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            icon: const Icon(Icons.info_outline, size: 18),
            color: Theme.of(context).colorScheme.primary,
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
        ],
      );
}

class FinancialValue extends StatelessWidget {
  const FinancialValue(this.metric, this.value, {super.key});
  final FinancialMetric metric;
  final String value;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          FinancialLabel(metric),
          Text(value, style: Theme.of(context).textTheme.titleMedium),
        ],
      );
}
