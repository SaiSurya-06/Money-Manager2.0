import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:go_router/go_router.dart';
import '../../../widgets/common/glassmorphism_card.dart';
import '../../../widgets/common/icon_tile.dart';
import '../../../core/utils/currency_formatter.dart';
import '../../../theme/app_theme.dart';

class TodaySummaryCard extends StatelessWidget {
  final double todayIncome;
  final double todayExpenses;
  final String majorExpenseCategory;
  final double majorExpenseAmount;
  final String majorIncomeCategory;
  final double majorIncomeAmount;
  final String currency;

  const TodaySummaryCard({
    super.key,
    required this.todayIncome,
    required this.todayExpenses,
    required this.majorExpenseCategory,
    required this.majorExpenseAmount,
    required this.majorIncomeCategory,
    required this.majorIncomeAmount,
    required this.currency,
  });

  /// Money in or out today, with its label.
  Widget _flow(BuildContext context, IconData icon, Color color, String label, double amount) {
    final text = Theme.of(context).textTheme;
    return Expanded(
      child: Row(
        children: [
          IconTile(icon, color: color, size: 32),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: text.labelMedium),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(CurrencyFormatter.format(amount, currency), style: text.titleMedium),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// The category that moved most of today's money.
  Widget _source(BuildContext context, String label, String category, double amount, Color color) {
    final text = Theme.of(context).textTheme;
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: text.labelMedium),
          const SizedBox(height: 4),
          Text(category != "None" ? category : "N/A", style: text.titleSmall),
          if (amount > 0)
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                CurrencyFormatter.format(amount, currency),
                style: text.bodySmall?.copyWith(color: color),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final palette = AppPalette.of(context);
    final hasTransactions = todayIncome > 0 || todayExpenses > 0;

    return GlassmorphismCard(
      padding: EdgeInsets.zero,
      child: InkWell(
        onTap: () => GoRouter.of(context).go('/transactions'),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text("TODAY'S SUMMARY", style: text.titleSmall),
                        Text(DateFormat.yMMMMd().format(DateTime.now()), style: text.bodySmall),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                    decoration: ShapeDecoration(color: palette.well, shape: const StadiumBorder()),
                    child: Row(
                      children: [
                        Icon(Icons.circle, size: 8, color: hasTransactions ? palette.gold : palette.muted),
                        const SizedBox(width: 8),
                        Text(
                          // A transfer or card bill alone is activity, but not spending (AN-14).
                          hasTransactions ? "Active Today" : "Nothing Spent",
                          style: text.labelMedium,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              if (!hasTransactions)
                Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    child: Text(
                      "No income or spending today.",
                      textAlign: TextAlign.center,
                      style: text.bodyMedium?.copyWith(color: palette.muted),
                    ),
                  ),
                )
              else ...[
                Row(
                  children: [
                    _flow(context, Icons.arrow_downward, palette.income, "INFLOW", todayIncome),
                    const SizedBox(width: 16),
                    _flow(context, Icons.arrow_upward, palette.expense, "OUTFLOW", todayExpenses),
                  ],
                ),
                const SizedBox(height: 16),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _source(context, "MAJOR SPENDING", majorExpenseCategory, majorExpenseAmount, palette.expense),
                    const SizedBox(width: 16),
                    _source(context, "PRIMARY SOURCE", majorIncomeCategory, majorIncomeAmount, palette.income),
                  ],
                ),
              ],
              const SizedBox(height: 16),
              const Divider(),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Flexible(
                    child: Text(
                      "Tap to view all transactions",
                      style: text.labelMedium?.copyWith(color: palette.gold),
                    ),
                  ),
                  const SizedBox(width: 4),
                  Icon(Icons.chevron_right_rounded, size: 16, color: palette.gold),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
