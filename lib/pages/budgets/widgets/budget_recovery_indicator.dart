import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../core/analytics/budget_recovery.dart';
import '../../../core/utils/currency_formatter.dart';

/// Compact Money Map hint shown only while the spendable balance is negative.
class BudgetRecoveryIndicator extends StatelessWidget {
  const BudgetRecoveryIndicator({
    super.key,
    required this.projection,
    required this.currency,
  });

  final BudgetRecoveryProjection projection;
  final String currency;

  String _format(int minor) => CurrencyFormatter.formatMinorUnits(
        CurrencyFormatter.fromStored(minor, currency),
        currency,
        locale: currency == 'INR' ? 'en_IN' : null,
      );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final days = projection.daysToRecover;
    final title = days == null
        ? 'Budget will not recover within this month at the current allocation.'
        : 'Budget recovery in $days ${days == 1 ? 'day' : 'days'}';

    return Semantics(
      container: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.errorContainer.withValues(alpha: .35),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: colors.error.withValues(alpha: .3)),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 4, 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Icon(Icons.trending_up, size: 20, color: colors.error),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        style: theme.textTheme.titleSmall
                            ?.copyWith(fontWeight: FontWeight.w700)),
                    const SizedBox(height: 2),
                    Text('Overspent by ${_format(projection.overspentMinor)}',
                        style: theme.textTheme.bodySmall),
                    if (days != null) ...[
                      Text(
                          'Available on ${DateFormat('d MMM').format(projection.recoveryDate!)}: '
                          '${_format(projection.balanceOnRecoveryMinor!)}',
                          style: theme.textTheme.bodySmall),
                      Text('Assumes no additional spending.',
                          style: theme.textTheme.bodySmall
                              ?.copyWith(color: colors.onSurfaceVariant)),
                    ],
                  ],
                ),
              ),
              IconButton(
                tooltip: 'How recovery is calculated',
                icon: const Icon(Icons.info_outline, size: 20),
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (context) => AlertDialog(
                    title: const Text('Budget recovery'),
                    content: const Text(
                        'Each day adds that day’s allowance to your spendable '
                        'balance. Recovery is the first day the balance is above '
                        'zero (exactly zero is not spendable). It assumes no more '
                        'spending and never carries a deficit into next month.'),
                    actions: [
                      TextButton(
                          onPressed: () => Navigator.pop(context),
                          child: const Text('OK')),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
