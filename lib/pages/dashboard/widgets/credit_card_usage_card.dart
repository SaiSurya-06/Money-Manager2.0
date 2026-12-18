import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../../core/utils/currency_formatter.dart';
import '../../../widgets/common/glassmorphism_card.dart';
import '../../../widgets/common/animated_counter.dart';
import '../../../providers/accounts_provider.dart';
import '../../../providers/transactions_provider.dart';
import '../../../providers/auth_provider.dart';
import 'combined_credit_card_sheet.dart';
import '../../../theme/app_theme.dart';

class CreditCardUsageCard extends ConsumerWidget {
  const CreditCardUsageCard({super.key});

  void _openCombinedSheet(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => const CombinedCreditCardSheet(),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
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

    // One pass over the ledger: this month's card spend and all spend, for the ratio.
    var ccSpendThisMonth = 0.0;
    var totalMonthlyExpenses = 0.0;
    for (final tx in transactions) {
      if (tx.type != 'expense' || tx.date.year != now.year || tx.date.month != now.month) continue;
      totalMonthlyExpenses += tx.amount;
      if (creditCardIds.contains(tx.accountId)) ccSpendThisMonth += tx.amount;
    }

    final pctOfExpenses = totalMonthlyExpenses > 0 ? (ccSpendThisMonth / totalMonthlyExpenses) * 100.0 : 0.0;

    return GlassmorphismCard(
      padding: EdgeInsets.zero,
      borderRadius: 20,
      color: isDark
          ? AppColors.expense.withValues(alpha: 0.08)
          : AppColors.expense.withValues(alpha: 0.04),
      borderColor: AppColors.expense.withValues(alpha: 0.2),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: () => _openCombinedSheet(context),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [AppColors.expense, Color(0xFFFF6B6B)],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.circular(14),
                  boxShadow: [
                    BoxShadow(
                      color: AppColors.expense.withValues(alpha: 0.3),
                      blurRadius: 8,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: const Icon(Icons.credit_card, color: Colors.white, size: 24),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Flexible(child: Text(
                          '${DateFormat('MMMM').format(now).toUpperCase()} CREDIT CARD USAGE',
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                            color: Colors.grey,
                            letterSpacing: 0.8,
                            ),
                        )),
                        const Row(
                          children: [
                            Text(
                              'All Cards',
                              style: TextStyle(fontSize: 10, color: Colors.grey),
                            ),
                            Icon(Icons.chevron_right, size: 16, color: Colors.grey),
                          ],
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Flexible(child: FittedBox(fit: BoxFit.scaleDown, child: AnimatedCounter(
                          value: ccSpendThisMonth,
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                            color: isDark ? Colors.white : AppColors.inkDark,
                            ),
                          formatter: (val) => CurrencyFormatter.format(val, currency),
                        ))),
                        if (pctOfExpenses > 0)
                          Flexible(child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                            decoration: BoxDecoration(
                              color: AppColors.expense.withValues(alpha: 0.15),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              '${pctOfExpenses.toStringAsFixed(0)}% of expenses',
                              style: const TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
                                color: AppColors.expense,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          )),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
