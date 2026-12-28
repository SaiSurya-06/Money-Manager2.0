import 'package:flutter/material.dart';
import '../../../models/transaction.dart';
import '../../../widgets/common/glassmorphism_card.dart';
import '../../../widgets/common/icon_tile.dart';
import '../../../widgets/common/status_pill.dart';
import '../../../core/utils/currency_formatter.dart';
import '../../../core/utils/date_helpers.dart';
import '../../../core/utils/category_icon_helper.dart';
import '../../theme/app_theme.dart';

class TransactionListItem extends StatelessWidget {
  final Transaction transaction;
  final String categoryName;
  final String categoryColorHex;
  final String categoryIconKey;
  final String accountName;
  final String currency;
  final int? filterAccountId;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final DismissDirectionCallback? onDismissed;
  final ConfirmDismissCallback? confirmDismiss;

  const TransactionListItem({
    super.key,
    required this.transaction,
    required this.categoryName,
    required this.categoryColorHex,
    required this.categoryIconKey,
    required this.accountName,
    required this.currency,
    this.filterAccountId,
    required this.onTap,
    required this.onLongPress,
    this.onDismissed,
    this.confirmDismiss,
  });

  IconData _getIconData(String iconName) {
    if (iconName == 'transfer') return Icons.swap_horiz;
    return CategoryIconHelper.getIcon(iconName);
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final palette = AppPalette.of(context);
    final hex = '0xFF${categoryColorHex.replaceAll("#", "")}';
    final color = Color(int.tryParse(hex) ?? 0xFF757575);
    final isIncome = transaction.type == 'income';
    final isTransfer = transaction.type == 'transfer';
    final isCreditTransfer = isTransfer &&
        filterAccountId != null &&
        transaction.effectiveDestinationAccountId == filterAccountId;
    final isPositive = isIncome || isCreditTransfer;
    final isVirtual = transaction.id != null && transaction.id! < 0;

    final tagList = transaction.tags
        .split(',')
        .map((t) => t.trim())
        .where((t) => t.isNotEmpty)
        .toList();

    final row = GlassmorphismCard(
      padding: EdgeInsets.zero,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              IconTile(isTransfer ? Icons.swap_horiz : _getIconData(categoryIconKey), color: color),
              const SizedBox(width: 12),

              // Text Details
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2), // as high as the amount's line beside it
                      child: Wrap(
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 8,
                        runSpacing: 4,
                        children: [
                          Text(transaction.title, overflow: TextOverflow.ellipsis, style: text.titleSmall),
                          if (isVirtual) const StatusPill('FUTURE'),
                          if (transaction.type == 'expense' && !transaction.isBudgetIncluded)
                            const StatusPill('NO BUDGET', icon: Icons.pie_chart_outline),
                        ],
                      ),
                    ),
                    Text(accountName, overflow: TextOverflow.ellipsis, style: text.bodySmall),
                    if (tagList.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 4,
                        runSpacing: 4,
                        children: [
                          for (final tag in tagList) StatusPill(tag.startsWith('#') ? tag : '#$tag', color: color),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),

              // Amount Label: as wide as it needs, up to two fifths of the screen
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        '${isPositive ? '+' : '-'}${CurrencyFormatter.format(transaction.amount, currency)}',
                        style: text.titleMedium?.copyWith(
                          color: isPositive ? palette.income : (isTransfer ? palette.gold : palette.expense),
                        ),
                      ),
                    ),
                    Text(
                      DateHelpers.formatDate(transaction.date),
                      overflow: TextOverflow.ellipsis,
                      style: text.bodySmall,
                    ),
                    if (transaction.recurrence != 'none')
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.autorenew, size: 12, color: palette.muted),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(transaction.recurrence, overflow: TextOverflow.ellipsis, style: text.bodySmall),
                          ),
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

    if (onDismissed != null && !isVirtual) {
      return Dismissible(
        key: ValueKey(transaction.id ?? transaction.createdAt.millisecondsSinceEpoch),
        direction: DismissDirection.endToStart,
        background: Container(
          alignment: Alignment.centerRight,
          padding: const EdgeInsets.only(right: 24),
          decoration: BoxDecoration(
            color: AppColors.expenseDark,
            borderRadius: BorderRadius.circular(16),
          ),
          child: const Icon(
            Icons.delete_outline,
            color: Colors.white,
          ),
        ),
        confirmDismiss: confirmDismiss,
        onDismissed: onDismissed,
        child: row,
      );
    }

    return row;
  }
}
