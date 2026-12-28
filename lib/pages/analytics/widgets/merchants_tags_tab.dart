import 'dart:math' as math;
import '../../../core/finance/ledger_rules.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../../models/transaction.dart';
import '../../../core/utils/currency_formatter.dart';
import '../../../widgets/common/empty_state.dart';
import '../../../widgets/common/glassmorphism_card.dart';
import '../../../widgets/common/page_hero.dart';
import '../../../providers/auth_provider.dart';
import '../trend_analytics_page.dart';
import '../../../theme/app_theme.dart';

@visibleForTesting
String normalizeMerchantTitle(String title) {
  String t = title.toLowerCase().trim();
  if (t.contains('swiggy')) return 'swiggy';
  if (t.contains('zomato')) return 'zomato';
  if (t.contains('uber')) return 'uber';
  if (t.contains('netflix')) return 'netflix';
  if (t.contains('amazon')) return 'amazon';
  if (t.contains('spotify')) return 'spotify';
  if (t.contains('walmart')) return 'walmart';
  
  // Strip trailing order numbers or details after the name, but never the name itself:
  // "1mg" and "7-Eleven" start with a digit and stay as they are (Audit v2 #106).
  final stripped = t.replaceFirst(RegExp(r'\s+\d+.*$'), '');
  return stripped.isEmpty ? t : stripped;
}

class MerchantsTagsTab extends ConsumerStatefulWidget {
  const MerchantsTagsTab({super.key});

  @override
  ConsumerState<MerchantsTagsTab> createState() => _MerchantsTagsTabState();
}

class _MerchantsTagsTabState extends ConsumerState<MerchantsTagsTab> {
  bool _showAllMerchants = false;
  bool _showAllTags = false;

  String _normalizeMerchant(String title) => normalizeMerchantTitle(title);

  String _capitalize(String text) {
    if (text.isEmpty) return text;
    return text[0].toUpperCase() + text.substring(1);
  }

  void _showMerchantTransactionsDialog(BuildContext context, String merchantKey, List<Transaction> allTransactions, String currency) {
    final merchantTxs = allTransactions.where((tx) => _normalizeMerchant(tx.title) == merchantKey && tx.type == 'expense').toList()
      ..sort((a, b) => b.date.compareTo(a.date));

    final text = Theme.of(context).textTheme;
    final palette = AppPalette.of(context);
    showDialog<void>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: Text('Transactions: ${_capitalize(merchantKey)}'),
          content: SizedBox(
            width: double.maxFinite,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 350),
              child: merchantTxs.isEmpty
                  ? Center(
                      heightFactor: 1,
                      child: Text(
                        'No transactions found.',
                        style: text.bodyMedium?.copyWith(color: palette.muted),
                      ),
                    )
                  : ListView.builder(
                      shrinkWrap: true,
                      padding: EdgeInsets.zero,
                      itemCount: merchantTxs.length,
                      itemBuilder: (context, index) {
                        final tx = merchantTxs[index];
                        return ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(tx.title, style: text.titleSmall),
                          subtitle: Text(DateFormat('MMM dd, yyyy').format(tx.date)),
                          trailing: Text(
                            '-${CurrencyFormatter.format(tx.amount, currency)}',
                            style: text.titleMedium?.copyWith(color: palette.expense),
                          ),
                        );
                      },
                    ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Close'),
            ),
          ],
        );
      },
    );
  }

  void _showTagTransactionsDialog(BuildContext context, String tagKey, List<Transaction> allTransactions, String currency) {
    final tagTxs = allTransactions.where((tx) {
      if (tx.type != 'expense' || tx.tags.isEmpty) return false;
      return tx.tags.split(RegExp(r'[;,]')).map((t) => t.trim().toLowerCase()).contains(tagKey);
    }).toList()..sort((a, b) => b.date.compareTo(a.date));

    final text = Theme.of(context).textTheme;
    final palette = AppPalette.of(context);
    showDialog<void>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: Text('Transactions: #$tagKey'),
          content: SizedBox(
            width: double.maxFinite,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 350),
              child: tagTxs.isEmpty
                  ? Center(
                      heightFactor: 1,
                      child: Text(
                        'No transactions found.',
                        style: text.bodyMedium?.copyWith(color: palette.muted),
                      ),
                    )
                  : ListView.builder(
                      shrinkWrap: true,
                      padding: EdgeInsets.zero,
                      itemCount: tagTxs.length,
                      itemBuilder: (context, index) {
                        final tx = tagTxs[index];
                        return ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(tx.title, style: text.titleSmall),
                          subtitle: Text(DateFormat('MMM dd, yyyy').format(tx.date)),
                          trailing: Text(
                            '-${CurrencyFormatter.format(tx.amount, currency)}',
                            style: text.titleMedium?.copyWith(color: palette.expense),
                          ),
                        );
                      },
                    ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Close'),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final derivedValues = ref.watch(derivedAnalyticsProvider);
    final authState = ref.watch(authProvider);

    final text = Theme.of(context).textTheme;
    final palette = AppPalette.of(context);
    final currency = authState.profile?.preferredCurrency ?? 'USD';
    final transactions = LedgerRules.totalTransactions(derivedValues.filteredTransactions);

    // 1. Fuzzy group merchants
    final Map<String, double> merchantSpends = {};
    for (var tx in transactions) {
      if (tx.type == 'expense') {
        final norm = _normalizeMerchant(tx.title);
        merchantSpends[norm] = (merchantSpends[norm] ?? 0.0) + tx.amount;
      }
    }
    final sortedMerchants = merchantSpends.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    // 2. Group tags spent with robust parsing
    final Map<String, double> tagSpends = {};
    for (var tx in transactions) {
      if (tx.type == 'expense' && tx.tags.isNotEmpty) {
        final parts = tx.tags.split(RegExp(r'[;,]'));
        for (var part in parts) {
          final t = part.trim().toLowerCase();
          if (t.isNotEmpty) {
            tagSpends[t] = (tagSpends[t] ?? 0.0) + tx.amount;
          }
        }
      }
    }
    final sortedTags = tagSpends.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    final merchantLimit = _showAllMerchants ? sortedMerchants.length : 5;
    final tagLimit = _showAllTags ? sortedTags.length : 5;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Top Merchants Analysis: the first one leads, the others follow in the card
        PageHero(
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 16), // the tappable lead brings the other 8 of the margin
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Text('Top Merchants / Payees', style: text.labelMedium),
              ),
              if (sortedMerchants.isEmpty)
                const EmptyState('No merchant records found.', icon: Icons.storefront_outlined)
              else
                Material(
                  type: MaterialType.transparency,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () =>
                        _showMerchantTransactionsDialog(context, sortedMerchants.first.key, transactions, currency),
                    child: Padding(
                      padding: const EdgeInsets.all(8),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(_capitalize(sortedMerchants.first.key), style: text.titleLarge),
                                const SizedBox(height: 4),
                                FittedBox(
                                  fit: BoxFit.scaleDown,
                                  alignment: Alignment.centerLeft,
                                  child: Text(
                                    CurrencyFormatter.format(sortedMerchants.first.value, currency),
                                    style: text.displayMedium,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Icon(Icons.chevron_right, color: palette.muted),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (sortedMerchants.length > 1) ...[
                GlassmorphismCard(
                  padding: EdgeInsets.zero,
                  child: Column(
                    children: [
                      ListView.separated(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        padding: EdgeInsets.zero,
                        itemCount: math.min(sortedMerchants.length, merchantLimit) - 1,
                        separatorBuilder: (context, index) => const Divider(indent: 56),
                        itemBuilder: (context, index) {
                          final item = sortedMerchants[index + 1];
                          return ListTile(
                            leading: Icon(Icons.storefront_outlined, size: 20, color: palette.muted),
                            title: Text(
                              _capitalize(item.key),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: text.titleSmall,
                            ),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(CurrencyFormatter.format(item.value, currency), style: text.titleMedium),
                                const SizedBox(width: 4),
                                Icon(Icons.chevron_right, size: 16, color: palette.muted),
                              ],
                            ),
                            onTap: () => _showMerchantTransactionsDialog(context, item.key, transactions, currency),
                          );
                        },
                      ),
                      if (sortedMerchants.length > 5) ...[
                        const Divider(),
                        Padding(
                          padding: const EdgeInsets.all(4),
                          child: TextButton.icon(
                            onPressed: () => setState(() => _showAllMerchants = !_showAllMerchants),
                            icon: Icon(
                              _showAllMerchants ? Icons.expand_less : Icons.expand_more,
                              size: 16,
                              color: palette.gold,
                            ),
                            label: Text(_showAllMerchants ? 'Show Less' : 'Show More'),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 24),
              ],

              // Tag Volume
              Text('Spending by Tags', style: text.titleMedium),
              const SizedBox(height: 8),
              if (sortedTags.isEmpty)
                const GlassmorphismCard(
                  child: EmptyState('No tagged transactions found.', icon: Icons.label_outline),
                )
              else
                GlassmorphismCard(
                  padding: EdgeInsets.zero,
                  child: Column(
                    children: [
                      ListView.separated(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        padding: EdgeInsets.zero,
                        itemCount: math.min(sortedTags.length, tagLimit),
                        separatorBuilder: (context, index) => const Divider(indent: 56),
                        itemBuilder: (context, index) {
                          final item = sortedTags[index];
                          return ListTile(
                            leading: Icon(Icons.label_outline, size: 20, color: palette.muted),
                            title: Text(
                              '#${item.key}',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: text.titleSmall,
                            ),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(CurrencyFormatter.format(item.value, currency), style: text.titleMedium),
                                const SizedBox(width: 4),
                                Icon(Icons.chevron_right, size: 16, color: palette.muted),
                              ],
                            ),
                            onTap: () => _showTagTransactionsDialog(context, item.key, transactions, currency),
                          );
                        },
                      ),
                      if (sortedTags.length > 5) ...[
                        const Divider(),
                        Padding(
                          padding: const EdgeInsets.all(4),
                          child: TextButton.icon(
                            onPressed: () => setState(() => _showAllTags = !_showAllTags),
                            icon: Icon(
                              _showAllTags ? Icons.expand_less : Icons.expand_more,
                              size: 16,
                              color: palette.gold,
                            ),
                            label: Text(_showAllTags ? 'Show Less' : 'Show More'),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
