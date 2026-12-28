import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../core/analytics/budget_recovery.dart';
import '../../../core/utils/currency_formatter.dart';
import '../../../theme/app_theme.dart';
import '../../../widgets/common/notice.dart';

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
    final text = Theme.of(context).textTheme;
    final palette = AppPalette.of(context);
    final days = projection.daysToRecover;
    final title = days == null
        ? 'Budget will not recover within this month at the current allocation.'
        : 'Budget recovery in $days ${days == 1 ? 'day' : 'days'}';

    return Semantics(
      container: true,
      child: Stack(
        children: [
          Notice(
            icon: Icons.trending_up,
            color: palette.expense,
            child: Padding(
              padding: const EdgeInsetsDirectional.only(end: 32), // the info button's corner
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: text.titleSmall),
                  const SizedBox(height: 4),
                  Text('Overspent by ${_format(projection.overspentMinor)}', style: text.bodySmall),
                  if (days != null) ...[
                    Text(
                        'Available on ${DateFormat('d MMM').format(projection.recoveryDate!)}: '
                        '${_format(projection.balanceOnRecoveryMinor!)}',
                        style: text.bodySmall),
                    Text('Assumes no additional spending.', style: text.bodySmall),
                  ],
                ],
              ),
            ),
          ),
          PositionedDirectional(
            top: 0,
            end: 0,
            child: IconButton(
              tooltip: 'How recovery is calculated',
              icon: Icon(Icons.info_outline, size: 16, color: palette.muted),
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
          ),
        ],
      ),
    );
  }
}
