import 'package:flutter/material.dart';

import '../../core/utils/currency_formatter.dart';
import '../../models/account.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common/glassmorphism_card.dart';
import 'account_card.dart';

/// The account as it will look, live above the Add/Edit form.
class AccountFormPreview extends StatelessWidget {
  const AccountFormPreview({
    super.key,
    required this.account,
    required this.currency,
  });

  final Account account;
  final String currency;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final palette = AppPalette.of(context);
    final limit = account.limitAmount ?? 0;
    final credit = account.type == 'Credit Card' && limit > 0;
    final used = credit ? account.pendingPayment / limit : 0.0;
    final amount = credit ? limit - account.pendingPayment : account.balance;

    return GlassmorphismCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              accountIconTile(account),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(account.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: text.titleSmall),
                    if (account.isArchived) Text('Archived', style: text.bodySmall),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Text(account.type.toUpperCase(), style: text.labelMedium),
            ],
          ),
          const SizedBox(height: 16),
          if (credit) Text('Remaining Limit', style: text.labelMedium),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              CurrencyFormatter.format(amount, currency),
              style: text.headlineMedium?.copyWith(color: amount < 0 ? palette.expense : null),
            ),
          ),
          if (credit) ...[
            const SizedBox(height: 8),
            Text(
              'Pending Payment: ${CurrencyFormatter.format(account.pendingPayment, currency)}',
              style: text.bodySmall,
            ),
            const SizedBox(height: 8),
            AnimatedCreditProgressBar(
              ratio: used.clamp(0.0, 1.0),
              // AccountCard's rule: this card shows what the saved one will look like.
              activeColor: used > 0.8
                  ? palette.expense
                  : used > 0.5
                      ? AppColors.gold
                      : palette.income,
            ),
            const SizedBox(height: 8),
            Text(
              'Utilized: ${(used * 100).toStringAsFixed(0)}% of ${CurrencyFormatter.format(limit, currency)}',
              style: text.bodySmall,
            ),
          ],
        ],
      ),
    );
  }
}
