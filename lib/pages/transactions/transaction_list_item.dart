import 'package:flutter/material.dart';
import '../../../models/transaction.dart';
import '../../../widgets/common/glassmorphism_card.dart';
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
    final isDark = Theme.of(context).brightness == Brightness.dark;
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

    Widget itemContent = GlassmorphismCard(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          // Category Icon Circle
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.12),
              shape: BoxShape.circle,
            ),
            child: Icon(
              isTransfer ? Icons.swap_horiz : _getIconData(categoryIconKey),
              color: color,
              size: 20,
            ),
          ),
          
          const SizedBox(width: 12),
          
          // Text Details
          Expanded(
            flex: 3,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  runSpacing: 4,
                  children: [
                    Text(
                      transaction.title,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 14,
                        ),
                    ),

                    if (isVirtual) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                        decoration: BoxDecoration(
                          color: Colors.amber.withValues(alpha: 0.2),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: const Text(
                          'FUTURE',
                          style: TextStyle(color: Colors.amber, fontSize: 10, fontWeight: FontWeight.bold),
                        ),
                      ),
                    ],

                    if (transaction.type == 'expense' && !transaction.isBudgetIncluded) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                        decoration: BoxDecoration(
                          color: Colors.blueGrey.withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(4),
                          border: Border.all(color: Colors.blueGrey.withValues(alpha: 0.4), width: 0.8),
                        ),
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.pie_chart_outline, size: 9, color: Colors.blueGrey),
                            SizedBox(width: 3),
                            Text(
                              'NO BUDGET',
                              style: TextStyle(
                                color: Colors.blueGrey,
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
                                letterSpacing: 0.4,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 4),
                Row(
                  children: [
                    Flexible(child: Text(
                      accountName,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11,
                        color: Colors.grey,
                        ),
                    )),
                    const SizedBox(width: 8),
                    Container(width: 4, height: 4, decoration: const BoxDecoration(shape: BoxShape.circle, color: Colors.grey)),
                    const SizedBox(width: 8),
                    Flexible(child: Text(
                      DateHelpers.formatDate(transaction.date),
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11,
                        color: Colors.grey,
                        ),
                    )),
                  ],
                ),
                if (tagList.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 4,
                    runSpacing: 4,
                    children: tagList.map((tag) => Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: color.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: color.withValues(alpha: 0.2), width: 0.5),
                      ),
                      child: Text(
                        tag.startsWith('#') ? tag : '#$tag',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                          color: color,
                          ),
                      ),
                    )).toList(),
                  ),
                ],
              ],
            ),
          ),
          
          // Amount Label
          Flexible(flex: 2, child: Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              FittedBox(fit: BoxFit.scaleDown, child: Text(
                '${isPositive ? '+' : '-'}${CurrencyFormatter.format(transaction.amount, currency)}',
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 15,
                  color: isIncome
                      ? (isDark ? AppColors.income : AppColors.incomeLight)
                      : (isTransfer
                          ? (isCreditTransfer ? (isDark ? AppColors.income : AppColors.incomeLight) : (isDark ? AppColors.goldHighlightDk : AppColors.gold))
                          : AppColors.expense),
                  ),
              )),
              if (transaction.recurrence != 'none')
                Padding(
                  padding: const EdgeInsets.only(top: 2.0),
                  child: Row(
                    children: [
                      const Icon(Icons.autorenew, size: 10, color: Colors.grey),
                      const SizedBox(width: 2),
                      Text(
                        transaction.recurrence,
                        style: const TextStyle(fontSize: 10, color: Colors.grey),
                      ),
                    ],
                  ),
                )
            ],
          )),
        ],
      ),
    );

    Widget clickableContent = InkWell(
      onTap: onTap,
      onLongPress: onLongPress,
      borderRadius: BorderRadius.circular(16),
      child: itemContent,
    );

    if (onDismissed != null && !isVirtual) {
      return Dismissible(
        key: ValueKey(transaction.id ?? transaction.createdAt.millisecondsSinceEpoch),
        direction: DismissDirection.endToStart,
        background: Container(
          alignment: Alignment.centerRight,
          padding: const EdgeInsets.only(right: 20.0),
          decoration: BoxDecoration(
            color: AppColors.expense,
            borderRadius: BorderRadius.circular(16),
          ),
          child: const Icon(
            Icons.delete_outline,
            color: Colors.white,
          ),
        ),
        confirmDismiss: confirmDismiss,
        onDismissed: onDismissed,
        child: clickableContent,
      );
    }

    return clickableContent;
  }
}


