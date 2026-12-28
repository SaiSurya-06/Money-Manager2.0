import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../../../core/utils/currency_formatter.dart';
import '../../../widgets/common/glassmorphism_card.dart';
import '../../../widgets/common/animated_counter.dart';
import '../../../providers/partner_sync_provider.dart';
import '../../../models/transaction.dart';
import '../../transactions/transaction_list_item.dart';
import '../../../theme/app_theme.dart';
import '../../../widgets/common/empty_state.dart';
import '../../../widgets/common/glass_sheet.dart';
import '../../../widgets/common/icon_tile.dart';
import '../../../widgets/common/month_row.dart';

class PartnerCreditCardUsageCard extends StatelessWidget {
  final PartnerSyncState syncState;

  const PartnerCreditCardUsageCard({
    super.key,
    required this.syncState,
  });

  void _openCombinedSheet(BuildContext context) {
    showGlassSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (context) => _PartnerCombinedCreditCardSheet(syncState: syncState),
    );
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final palette = AppPalette.of(context);
    final currency = syncState.partnerCurrency;
    final partnerName = (syncState.partnerName == "Connecting..." || syncState.partnerName == "Waiting...")
        ? "Partner"
        : syncState.partnerName;

    final creditCardAccounts = syncState.partnerAccounts.where(
      (a) => a.type == 'Credit Card' || a.type.toLowerCase().contains('credit card')
    ).toList();

    if (creditCardAccounts.isEmpty) {
      return const SizedBox.shrink();
    }

    final ccAccountNames = creditCardAccounts.map((a) => a.name.toLowerCase()).toSet();
    final now = DateTime.now();

    final currentMonthCcTxs = syncState.partnerTransactions.where((tx) {
      if (tx.date.year != now.year || tx.date.month != now.month) return false;
      final accMatch = ccAccountNames.contains(tx.accountName.toLowerCase());
      return accMatch && tx.type == 'expense';
    }).toList();

    final ccSpendThisMonth = currentMonthCcTxs.fold(0.0, (sum, tx) => sum + tx.amount);

    final totalMonthlyExpenses = syncState.partnerTransactions.where((tx) {
      return tx.date.year == now.year && tx.date.month == now.month && tx.type == 'expense';
    }).fold(0.0, (sum, tx) => sum + tx.amount);

    final pctOfExpenses = totalMonthlyExpenses > 0 ? (ccSpendThisMonth / totalMonthlyExpenses) * 100.0 : 0.0;

    return GlassmorphismCard(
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
                      "$partnerName's Credit Card Usage".toUpperCase(),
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
                        Text(
                          '${creditCardAccounts.length} Card${creditCardAccounts.length > 1 ? 's' : ''}',
                          style: text.labelMedium?.copyWith(color: palette.gold),
                        ),
                        Icon(Icons.chevron_right, size: 16, color: palette.gold),
                      ],
                    ),
                    Text('${pctOfExpenses.toStringAsFixed(0)}% of total', style: text.bodySmall),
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

class _PartnerCombinedCreditCardSheet extends StatefulWidget {
  final PartnerSyncState syncState;

  const _PartnerCombinedCreditCardSheet({required this.syncState});

  @override
  State<_PartnerCombinedCreditCardSheet> createState() => _PartnerCombinedCreditCardSheetState();
}

class _PartnerCombinedCreditCardSheetState extends State<_PartnerCombinedCreditCardSheet> {
  late DateTime _selectedMonth;
  String _searchQuery = '';
  String? _filterAccountName;
  final TextEditingController _searchController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _selectedMonth = DateTime.now();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _changeMonth(int offset) {
    setState(() {
      _selectedMonth = DateTime(_selectedMonth.year, _selectedMonth.month + offset, 1);
    });
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final currency = widget.syncState.partnerCurrency;
    final partnerName = (widget.syncState.partnerName == "Connecting..." || widget.syncState.partnerName == "Waiting...")
        ? "Partner"
        : widget.syncState.partnerName;

    final creditCardAccounts = widget.syncState.partnerAccounts.where(
      (a) => a.type == 'Credit Card' || a.type.toLowerCase().contains('credit card')
    ).toList();

    final ccAccountNames = creditCardAccounts.map((a) => a.name.toLowerCase()).toSet();

    final matchingTxs = widget.syncState.partnerTransactions.where((tx) {
      if (tx.date.year != _selectedMonth.year || tx.date.month != _selectedMonth.month) return false;
      if (!ccAccountNames.contains(tx.accountName.toLowerCase())) return false;
      if (_filterAccountName != null && tx.accountName.toLowerCase() != _filterAccountName!.toLowerCase()) return false;
      if (_searchQuery.isNotEmpty) {
        final q = _searchQuery.toLowerCase();
        final matchTitle = tx.title.toLowerCase().contains(q);
        final matchNote = tx.note?.toLowerCase().contains(q) ?? false;
        final matchCategory = tx.categoryName.toLowerCase().contains(q);
        if (!matchTitle && !matchNote && !matchCategory) return false;
      }
      return true;
    }).toList();

    final totalExpense = matchingTxs
        .where((tx) => tx.type == 'expense')
        .fold(0.0, (sum, tx) => sum + tx.amount);

    return Container(
      height: MediaQuery.of(context).size.height * 0.85,
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Header with Title & Close
                Row(
                  children: [
                    const IconTile(Icons.credit_card),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text("$partnerName's Credit Card Usage", style: text.titleMedium),
                          Text(
                            'Combined activity across ${creditCardAccounts.length} credit card account${creditCardAccounts.length > 1 ? 's' : ''}',
                            style: text.bodySmall,
                          ),
                        ],
                      ),
                    ),
                    IconButton(tooltip: 'Close',
                      icon: const Icon(Icons.close),
                      onPressed: () => Navigator.pop(context),
                    ),
                  ],
                ),
                const SizedBox(height: 8),

                MonthRow(
                  DateFormat('MMMM yyyy').format(_selectedMonth),
                  onPrevious: () => _changeMonth(-1),
                  onNext: () => _changeMonth(1),
                ),
                const SizedBox(height: 8),

                // The month's total, for the chosen card and search
                GlassmorphismCard(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('TOTAL SPEND IN ${DateFormat('MMMM yyyy').format(_selectedMonth).toUpperCase()}', style: text.labelMedium),
                            const SizedBox(height: 4),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(CurrencyFormatter.format(totalExpense, currency), style: text.displaySmall),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 16),
                      Text(
                        '${matchingTxs.length} transaction${matchingTxs.length == 1 ? '' : 's'}',
                        style: text.titleSmall,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),

          // Card Selector Pills (if multiple cards exist)
          if (creditCardAccounts.length > 1) ...[
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  FilterChip(
                    showCheckmark: false,
                    selected: _filterAccountName == null,
                    label: const Text('All Partner Cards'),
                    onSelected: (_) => setState(() => _filterAccountName = null),
                  ),
                  const SizedBox(width: 8),
                  ...creditCardAccounts.map((acc) {
                    final isSel = _filterAccountName?.toLowerCase() == acc.name.toLowerCase();
                    return Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: FilterChip(
                        showCheckmark: false,
                        selected: isSel,
                        label: Text(acc.name),
                        onSelected: (_) {
                          setState(() {
                            _filterAccountName = isSel ? null : acc.name;
                          });
                        },
                      ),
                    );
                  }),
                ],
              ),
            ),
            const SizedBox(height: 8),
          ],

          // Search Box
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: TextField(
              controller: _searchController,
              onChanged: (val) => setState(() => _searchQuery = val),
              decoration: InputDecoration(
                hintText: 'Search credit card transactions...',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: _searchQuery.isNotEmpty
                    ? IconButton(tooltip: 'Clear', 
                        icon: const Icon(Icons.clear),
                        onPressed: () {
                          _searchController.clear();
                          setState(() => _searchQuery = '');
                        },
                      )
                    : null,
                contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              ),
            ),
          ),
          const SizedBox(height: 8),

          // Transaction list
          Expanded(
            child: matchingTxs.isEmpty
                ? const Center(
                    child: SingleChildScrollView(
                      child: EmptyState(
                        'No credit card transactions logged for this period.',
                        icon: Icons.credit_card_off,
                      ),
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                    itemCount: matchingTxs.length,
                    itemBuilder: (context, index) {
                      final pTx = matchingTxs[index];
                      final modelTx = Transaction(
                        title: pTx.title,
                        amount: pTx.amount,
                        type: pTx.type,
                        date: pTx.date,
                        note: pTx.note,
                        recurrence: pTx.recurrence,
                        isPrivate: false,
                        accountId: 0,
                        categoryId: 0,
                        createdAt: pTx.date,
                      );

                      return Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: TransactionListItem(
                          transaction: modelTx,
                          categoryName: pTx.categoryName,
                          categoryColorHex: pTx.categoryColor,
                          categoryIconKey: pTx.categoryIcon,
                          accountName: pTx.accountName,
                          currency: currency,
                          onTap: () {},
                          onLongPress: () {},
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
