import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../../core/finance/period_totals.dart';
import '../../../core/utils/currency_formatter.dart';
import '../../../widgets/common/glass_sheet.dart';
import '../../../widgets/common/glassmorphism_card.dart';
import '../../../widgets/common/icon_tile.dart';
import '../../../widgets/common/animated_counter.dart';
import '../../../providers/accounts_provider.dart';
import '../../../providers/transactions_provider.dart';
import '../../../providers/auth_provider.dart';
import 'combined_credit_card_sheet.dart';
import '../../../theme/app_theme.dart';

class CreditCardUsageCard extends ConsumerWidget {
  const CreditCardUsageCard({super.key});

  void _openCombinedSheet(BuildContext context) {
    showGlassSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (context) => const CombinedCreditCardSheet(),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final palette = AppPalette.of(context);
    final currency = ref.watch(authProvider).profile?.preferredCurrency ?? 'USD';
    final accounts = ref.watch(accountsProvider).accounts;
    // Only the ledger rows matter here; search text and selection must not rebuild this card (#116).
    final transactions = ref.watch(transactionsProvider.select((s) => s.transactions));

    final creditCardAccounts = accounts.where(
      (a) => a.type == 'Credit Card' || a.type.toLowerCase().contains('credit card')
    ).toList();

    if (creditCardAccounts.isEmpty) {
      return const SizedBox.shrink();
    }

    final creditCardIds = creditCardAccounts.map((a) => a.id).whereType<int>().toSet();
    final now = DateTime.now();

    // Same rows as the dashboard: splits once, card payments and transfers left out (Audit v2 #36).
    final ccSpendThisMonth = PeriodTotals.ofMonth(transactions, now, accountIds: creditCardIds).expenseMinor / 100;
    final totalMonthlyExpenses = PeriodTotals.ofMonth(transactions, now).expenseMinor / 100;

    final pctOfExpenses = totalMonthlyExpenses > 0 ? (ccSpendThisMonth / totalMonthlyExpenses) * 100.0 : 0.0;

    return Padding(
      padding: const EdgeInsets.only(top: 8), // its own gap: without a credit card there is neither
      child: GlassmorphismCard(
        padding: EdgeInsets.zero,
        child: InkWell(
          onTap: () => _openCombinedSheet(context),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                const IconTile(Icons.credit_card),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${DateFormat('MMMM').format(now).toUpperCase()} CREDIT CARD USAGE',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: text.labelMedium,
                      ),
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          Expanded(
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: AnimatedCounter(
                                value: ccSpendThisMonth,
                                style: text.titleLarge!,
                                formatter: (val) => CurrencyFormatter.format(val, currency),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text('All Cards', style: text.labelMedium?.copyWith(color: palette.gold)),
                          Icon(Icons.chevron_right, size: 16, color: palette.gold),
                        ],
                      ),
                      if (pctOfExpenses > 0)
                        Text('${pctOfExpenses.toStringAsFixed(0)}% of expenses', style: text.bodySmall),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
