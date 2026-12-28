import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../models/account.dart';
import '../../models/transaction.dart';
import '../../core/finance/partner_filter.dart';
import '../../providers/partner_sync_provider.dart';
import '../../widgets/common/empty_state.dart';
import '../../widgets/common/icon_tile.dart';
import '../../widgets/common/page_hero.dart';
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
    final palette = AppPalette.of(context);
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true, // a long note at large text
        title: Text(tx.title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildDetailRow(
              'Amount',
              '${tx.type == 'income' ? '+' : '-'}${CurrencyFormatter.format(tx.amount, currency)}',
              valueColor: tx.type == 'income' ? palette.income : palette.expense,
            ),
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
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            flex: 2,
            child: Text('$label: ', style: text.bodyMedium?.copyWith(color: AppPalette.of(context).muted)),
          ),
          Expanded(
            flex: 3,
            child: Text(
              value,
              style: valueColor == null ? text.bodyMedium : text.titleSmall?.copyWith(color: valueColor),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final syncState = ref.watch(partnerSyncProvider);
    final text = Theme.of(context).textTheme;
    final palette = AppPalette.of(context);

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
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        title: Text(widget.account.name),
        leading: IconButton(tooltip: 'Back', 
          icon: const Icon(Icons.arrow_back),
          onPressed: () => context.pop(),
        ),
      ),
      body: StandingHero(
        // The balance and the search stay in place while the entries scroll: together they are the hero.
        hero: PageHero(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(widget.account.type.toUpperCase(), style: text.labelMedium),
                        const SizedBox(height: 4),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Text(
                            CurrencyFormatter.format(widget.account.balance, syncState.partnerCurrency),
                            style: text.displayMedium
                                ?.copyWith(color: widget.account.balance >= 0 ? null : palette.expense),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 16),
                  IconTile(Icons.people_outline, color: cardColor),
                ],
              ),
              if (widget.account.type == 'Credit Card') ...[
                const SizedBox(height: 8),
                Text(
                  'Pending Payment: ${CurrencyFormatter.format(widget.account.pendingPayment < 0 ? 0.0 : widget.account.pendingPayment, syncState.partnerCurrency)}',
                  style: text.labelMedium?.copyWith(
                    color: widget.account.pendingPayment > 0 ? palette.expense : palette.income,
                  ),
                ),
              ],
              // Sync Freshness Indicator
              if (syncState.lastSyncTime != null) ...[
                const SizedBox(height: 8),
                Row(
                  children: [
                    Icon(Icons.sync, color: syncState.isSyncing ? palette.gold : palette.income, size: 16),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Last Synced: ${DateFormat('yyyy-MM-dd HH:mm').format(syncState.lastSyncTime!.toLocal())}',
                        style: text.bodySmall,
                      ),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 16),

              // Search bar
              TextField(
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
              ),
            ],
          ),
        ),
        child: Column(
          children: [
            const ScrollHairline(),

            // Transactions List
            Expanded(
              child: filteredTxs.isEmpty
                  ? EmptyState(
                      accountTxs.isEmpty
                          ? 'No transactions logged for this account.'
                          : 'No matching transactions found.',
                      icon: Icons.receipt_long_outlined,
                    )
                  : ListView.builder(
                      padding: EdgeInsets.fromLTRB(16, 8, 16, 16 + MediaQuery.paddingOf(context).bottom),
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
                          padding: const EdgeInsets.only(bottom: 8),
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
      ),
    );
  }
}
