import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../models/account.dart';
import '../../models/transaction.dart';
import '../../core/finance/partner_filter.dart';
import '../../providers/partner_sync_provider.dart';
import '../../widgets/common/glassmorphism_card.dart';
import '../../core/utils/currency_formatter.dart';
import '../transactions/transaction_list_item.dart';
import '../../theme/app_theme.dart';
import 'widgets/partner_filter_button.dart';

class PartnerDetailPage extends ConsumerStatefulWidget {
  final Account account;

  const PartnerDetailPage({super.key, required this.account});

  @override
  ConsumerState<PartnerDetailPage> createState() => _PartnerDetailPageState();
}

class _PartnerDetailPageState extends ConsumerState<PartnerDetailPage> {
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  PartnerFilter _filter = const PartnerFilter();

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _showTransactionDetails(PartnerTransaction tx, String currency) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tx.title, style: const TextStyle(fontWeight: FontWeight.bold)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildDetailRow('Amount', '${tx.type == 'income' ? '+' : '-'}${CurrencyFormatter.format(tx.amount, currency)}', valueColor: tx.type == 'income' ? (isDark ? AppColors.income : AppColors.incomeLight) : AppColors.expense),
            _buildDetailRow('Account', tx.accountName),
            _buildDetailRow('Category', tx.categoryName),
            _buildDetailRow('Date', tx.date.toIso8601String().substring(0, 10)),
            if (tx.note != null && tx.note!.isNotEmpty)
              _buildDetailRow('Note', tx.note!),
            if (tx.recurrence != 'none')
              _buildDetailRow('Recurrence', tx.recurrence),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Widget _buildDetailRow(String label, String value, {Color? valueColor}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4.0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('$label: ', style: const TextStyle(fontWeight: FontWeight.w600, color: Colors.grey)),
          Expanded(
            child: Text(
              value,
              style: TextStyle(color: valueColor, fontWeight: valueColor != null ? FontWeight.bold : null),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final syncState = ref.watch(partnerSyncProvider);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? const Color(0xFF0D0D14) : const Color(0xFFF5F5F7);
    final textColor = isDark ? Colors.white : AppColors.inkDark;
    final subTextColor = isDark ? const Color(0xFFB0B0C0) : AppColors.mutedText;

    // Filter transactions that belong to this account
    final List<PartnerTransaction> accountTxs = syncState.partnerTransactions.where((tx) {
      return tx.accountName == widget.account.name;
    }).toList();

    // Locally filter transactions based on search query
    final filter = _filter.on(accountTxs);
    final filteredTxs = accountTxs.where((tx) {
      if (!filter.shows(tx)) return false;
      if (_searchQuery.isEmpty) return true;
      final q = _searchQuery.toLowerCase();
      final titleMatch = tx.title.toLowerCase().contains(q);
      final noteMatch = tx.note?.toLowerCase().contains(q) ?? false;
      final categoryMatch = tx.categoryName.toLowerCase().contains(q);
      return titleMatch || noteMatch || categoryMatch;
    }).toList();

    final hex = '0xFF${widget.account.color.replaceAll("#", "")}';
    final cardColor = Color(int.tryParse(hex) ?? 0xFFE53935);

    return Scaffold(
      backgroundColor: bg,
      appBar: AppBar(
        title: Text(widget.account.name),
        backgroundColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(tooltip: 'Back', 
          icon: Icon(Icons.arrow_back, color: textColor),
          onPressed: () => context.pop(),
        ),
      ),
      body: Column(
        children: [

          // Header Card showing Account Balance info
          Padding(
            padding: const EdgeInsets.all(16.0),
            child: GlassmorphismCard(
              color: isDark ? cardColor.withValues(alpha: 0.12) : cardColor.withValues(alpha: 0.06),
              borderColor: cardColor.withValues(alpha: 0.2),
              padding: const EdgeInsets.all(20.0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        widget.account.type.toUpperCase(),
                        style: const TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                          color: Colors.grey,
                          letterSpacing: 1.0,
                        ),
                      ),
                      const Icon(
                        Icons.people_outline,
                        color: Colors.grey,
                        size: 16,
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    CurrencyFormatter.format(widget.account.balance, syncState.partnerCurrency),
                    style: TextStyle(
                      fontSize: 28,
                      fontWeight: FontWeight.bold,
                      color: widget.account.balance >= 0 
                          ? textColor
                          : AppColors.expense,
                      ),
                  ),
                  if (widget.account.type == 'Credit Card') ...[
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Icon(
                          Icons.warning_amber_rounded,
                          color: widget.account.pendingPayment > 0 ? AppColors.expense : Colors.green,
                          size: 16,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          'Pending Payment: ${CurrencyFormatter.format(widget.account.pendingPayment < 0 ? 0.0 : widget.account.pendingPayment, syncState.partnerCurrency)}',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: widget.account.pendingPayment > 0
                                ? AppColors.expense
                                : Colors.green,
                          ),
                        ),
                      ],
                    ),
                  ],
                  // Sync Freshness Indicator
                  if (syncState.lastSyncTime != null) ...[
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Icon(
                          Icons.sync,
                          color: syncState.isSyncing ? Colors.amber : Colors.green,
                          size: 14,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          'Last Synced: ${DateFormat('yyyy-MM-dd HH:mm').format(syncState.lastSyncTime!.toLocal())}',
                          style: const TextStyle(fontSize: 11, color: Colors.grey),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),

          const Divider(height: 1, thickness: 0.5),

          // Search bar
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: TextField(
              controller: _searchController,
              onChanged: (val) {
                setState(() {
                  _searchQuery = val;
                });
              },
              decoration: InputDecoration(
                hintText: 'Search account transactions...',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_searchQuery.isNotEmpty)
                      IconButton(tooltip: 'Clear',
                        icon: const Icon(Icons.clear),
                        onPressed: () {
                          _searchController.clear();
                          setState(() {
                            _searchQuery = '';
                          });
                        },
                      ),
                    PartnerFilterButton(
                      filter: filter,
                      rows: accountTxs,
                      onChanged: (chosen) => setState(() => _filter = chosen),
                    ),
                  ],
                ),
                contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              ),
              style: TextStyle(color: textColor, fontSize: 13),
            ),
          ),

          // Transactions List
          Expanded(
            child: filteredTxs.isEmpty
                ? Center(
                    child: Text(
                      accountTxs.isEmpty
                          ? 'No transactions logged for this account.'
                          : 'No matching transactions found.',
                      style: TextStyle(color: subTextColor),
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    itemCount: filteredTxs.length,
                    itemBuilder: (context, index) {
                      final tx = filteredTxs[index];
                      
                      // Map to standard transaction object
                      final modelTx = Transaction(
                        title: tx.title,
                        amount: tx.amount,
                        type: tx.type,
                        date: tx.date,
                        note: tx.note,
                        recurrence: tx.recurrence,
                        isPrivate: false,
                        accountId: 0,
                        categoryId: 0,
                        createdAt: tx.date,
                      );

                      return Padding(
                        padding: const EdgeInsets.only(bottom: 10.0),
                        child: TransactionListItem(
                          transaction: modelTx,
                          categoryName: tx.categoryName,
                          categoryColorHex: tx.categoryColor,
                          categoryIconKey: tx.categoryIcon,
                          accountName: tx.accountName,
                          currency: syncState.partnerCurrency,
                          onTap: () => _showTransactionDetails(tx, syncState.partnerCurrency),
                          onLongPress: () => _showTransactionDetails(tx, syncState.partnerCurrency),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
