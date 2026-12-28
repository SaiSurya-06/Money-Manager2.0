import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../../models/account.dart';
import '../../../models/transaction.dart';
import '../../../providers/accounts_provider.dart';
import '../../../providers/transactions_provider.dart';
import '../../../providers/categories_provider.dart';
import '../../../providers/auth_provider.dart';
import '../../../core/finance/ledger_rules.dart';
import '../../../core/utils/currency_formatter.dart';
import '../../../widgets/common/glassmorphism_card.dart';
import '../../transactions/transaction_list_item.dart';
import '../../transactions/transaction_form.dart';
import '../../../widgets/common/glass_sheet.dart';
import '../../../widgets/common/empty_state.dart';
import '../../../widgets/common/icon_tile.dart';
import '../../../widgets/common/month_row.dart';

/// A selected card shows what it paid and what it received, such as a payment
/// transferred into it from a bank account (#51).
@visibleForTesting
bool cardSheetShowsTransaction(Transaction tx, int? selectedCardId) =>
    selectedCardId == null ||
    tx.accountId == selectedCardId ||
    tx.effectiveDestinationAccountId == selectedCardId;

/// The card sheet's rows for a month: purchases on the cards, and payments into
/// them. A payment is saved as an expense with the card as destination (or as a
/// transfer), so it is matched on the destination, not on the row type.
@visibleForTesting
List<Transaction> cardSheetMonthRows(
  List<Transaction> all,
  Set<int> cardIds,
  DateTime month,
  int? selectedCardId,
) =>
    all.where((tx) {
      if (tx.parentId != null) return false;
      if (tx.date.year != month.year || tx.date.month != month.month) return false;
      final destination = tx.effectiveDestinationAccountId;
      final touchesCard = cardIds.contains(tx.accountId) ||
          (destination != null && cardIds.contains(destination));
      return touchesCard && cardSheetShowsTransaction(tx, selectedCardId);
    }).toList()
      ..sort((a, b) => b.date.compareTo(a.date));

class CombinedCreditCardSheet extends ConsumerStatefulWidget {
  const CombinedCreditCardSheet({super.key});

  @override
  ConsumerState<CombinedCreditCardSheet> createState() => _CombinedCreditCardSheetState();
}

class _CombinedCreditCardSheetState extends ConsumerState<CombinedCreditCardSheet> {
  late DateTime _selectedMonth;
  String _searchQuery = '';
  int? _selectedAccountId; // null = all credit cards

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _selectedMonth = DateTime(now.year, now.month, 1);
  }

  void _previousMonth() {
    setState(() {
      _selectedMonth = DateTime(_selectedMonth.year, _selectedMonth.month - 1, 1);
    });
  }

  void _nextMonth() {
    setState(() {
      _selectedMonth = DateTime(_selectedMonth.year, _selectedMonth.month + 1, 1);
    });
  }

  List<Object?>? _baseKey;
  List<Transaction> _baseTxs = const [];

  List<Transaction> _monthCardTransactions(List<Transaction> all, Set<int> cardIds) {
    final ids = (cardIds.toList()..sort()).join(',');
    final key = _baseKey;
    if (key != null && identical(key[0], all) && key[1] == _selectedMonth &&
        key[2] == _selectedAccountId && key[3] == ids) {
      return _baseTxs;
    }
    final rows = cardSheetMonthRows(all, cardIds, _selectedMonth, _selectedAccountId);
    _baseKey = [all, _selectedMonth, _selectedAccountId, ids];
    return _baseTxs = rows;
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final currency = ref.watch(authProvider).profile?.preferredCurrency ?? 'USD';
    final accounts = ref.watch(accountsProvider).accounts;
    final allTransactions = ref.watch(transactionsProvider.select((s) => s.transactions));
    final categoriesState = ref.watch(categoriesProvider);

    final Map<int, Map<String, String>> categoryMap = {};
    for (var cat in categoriesState.categories) {
      if (cat.id != null) {
        categoryMap[cat.id!] = {
          'name': cat.name,
          'color': cat.color,
          'icon': cat.icon,
        };
      }
    }

    // Identify all credit card accounts
    final creditCardAccounts = accounts.where(
      (a) => a.type == 'Credit Card' || a.type.toLowerCase().contains('credit card')
    ).toList();

    final creditCardIds = creditCardAccounts.map((a) => a.id).whereType<int>().toSet();

    final Map<int, Account> creditCardMap = {
      for (var a in creditCardAccounts) if (a.id != null) a.id!: a
    };

    // The month's card rows are found and sorted once; typing in the search box
    // only filters that smaller list (#116).
    final base = _monthCardTransactions(allTransactions, creditCardIds);
    final monthTxs = _searchQuery.isEmpty ? base : base.where((tx) {
      final q = _searchQuery.toLowerCase();
      return tx.title.toLowerCase().contains(q) ||
          (tx.note?.toLowerCase().contains(q) ?? false) ||
          tx.amount.toString().contains(q);
    }).toList();

    // Calculate total credit card spending for month
    // Payments into a card are listed but are not card usage.
    final totalExpense = monthTxs
        .where((tx) => tx.type == 'expense' && !LedgerRules.isInternal(tx.type, tx.transferToAccountId, tx.note))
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
                // Header Row
                Row(
                  children: [
                    const IconTile(Icons.credit_card),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Combined Credit Card Usage', style: text.titleMedium),
                          Text('${creditCardAccounts.length} Credit Card Accounts Combined', style: text.bodySmall),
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

                // Month Switcher Bar
                MonthRow(DateFormat('MMMM yyyy').format(_selectedMonth), onPrevious: _previousMonth, onNext: _nextMonth),
                const SizedBox(height: 8),

                // Monthly Total Summary Banner
                GlassmorphismCard(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('TOTAL USAGE IN ${DateFormat('MMMM yyyy').format(_selectedMonth).toUpperCase()}', style: text.labelMedium),
                            const SizedBox(height: 4),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(CurrencyFormatter.format(totalExpense, currency), style: text.displaySmall),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 16),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text('${monthTxs.length} Transactions', style: text.titleSmall),
                          Text('Across ${creditCardAccounts.length} Cards', style: text.bodySmall),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),

          // Specific Credit Card Filter Pills
          if (creditCardAccounts.isNotEmpty)
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  ChoiceChip(
                    label: const Text('All Credit Cards'),
                    showCheckmark: false,
                    selected: _selectedAccountId == null,
                    onSelected: (_) {
                      setState(() {
                        _selectedAccountId = null;
                      });
                    },
                  ),
                  const SizedBox(width: 8),
                  ...creditCardAccounts.map((acc) {
                    final isSel = _selectedAccountId == acc.id;
                    return Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: Text(acc.name),
                        showCheckmark: false,
                        selected: isSel,
                        onSelected: (_) {
                          setState(() {
                            _selectedAccountId = acc.id;
                          });
                        },
                      ),
                    );
                  }),
                ],
              ),
            ),
          const SizedBox(height: 8),

          // Search Field
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: TextField(
              onChanged: (val) {
                setState(() {
                  _searchQuery = val;
                });
              },
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: 'Search credit card transactions...',
                contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              ),
            ),
          ),
          const SizedBox(height: 8),

          // Transactions List
          Expanded(
            child: monthTxs.isEmpty
                ? const EmptyState('No credit card transactions found for this month.', icon: Icons.credit_card_off)
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                    itemCount: monthTxs.length,
                    separatorBuilder: (context, index) => const SizedBox(height: 8),
                    itemBuilder: (context, index) {
                      final tx = monthTxs[index];
                      final acc = creditCardMap[tx.accountId] ?? creditCardMap[tx.effectiveDestinationAccountId];
                      final accName = acc?.name ?? 'Credit Card';
                      final catInfo = categoryMap[tx.categoryId] ?? {
                        'name': 'Other',
                        'color': '757575',
                        'icon': 'category'
                      };

                      return TransactionListItem(
                        transaction: tx,
                        categoryName: catInfo['name'] ?? 'Other',
                        categoryColorHex: catInfo['color'] ?? '757575',
                        categoryIconKey: catInfo['icon'] ?? 'category',
                        currency: currency,
                        accountName: accName,
                        onTap: () {
                          showGlassSheet<void>(
                            context: context,
                            isScrollControlled: true,
                            builder: (context) => TransactionForm(transaction: tx),
                          );
                        },
                        onLongPress: () {},
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
