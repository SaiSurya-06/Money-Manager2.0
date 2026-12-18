import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../models/account.dart';
import '../../models/transaction.dart';
import '../../providers/transactions_provider.dart' hide DateTimeRange;
import '../../providers/categories_provider.dart';
import '../../providers/auth_provider.dart';
import '../../widgets/common/glassmorphism_card.dart';
import '../../core/finance/input_rules.dart';
import '../../core/utils/currency_formatter.dart';
import '../../core/utils/date_helpers.dart';
import '../transactions/transaction_list_item.dart';
import '../transactions/transaction_form.dart';
import '../../providers/card_billing_provider.dart';
import 'account_billing_card.dart';
import 'account_form.dart';
import 'package:intl/intl.dart';
import '../../theme/app_theme.dart';

/// The rows an account's history lists: its own entries and payments or
/// transfers into it, each split once (parts are not rows of their own), and
/// every calendar day from [start] to [end] inclusive.
@visibleForTesting
List<Transaction> accountHistoryRows(
  List<Transaction> all,
  int? accountId,
  DateTime? start,
  DateTime? end,
) =>
    all.where((tx) {
      if (tx.parentId != null) return false;
      if (tx.accountId != accountId && tx.effectiveDestinationAccountId != accountId) {
        return false;
      }
      return start == null || end == null || DateHelpers.isWithinDays(tx.date, start, end);
    }).toList();

class AccountTransactionsPage extends ConsumerStatefulWidget {
  final Account account;

  const AccountTransactionsPage({super.key, required this.account});

  @override
  ConsumerState<AccountTransactionsPage> createState() =>
      _AccountTransactionsPageState();
}

class _AccountTransactionsPageState
    extends ConsumerState<AccountTransactionsPage> {
  DateTimeRange? _selectedDateRange;
  int _selectedViewTab = 0; // 0: All, 1: Payments (for CC)

  void _editCard(Account account) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => AccountForm(account: account),
    );
  }

  void _openTransactionForm(BuildContext context, [Transaction? tx]) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => TransactionForm(
        transaction: tx,
        initialType: tx == null && widget.account.type == 'Credit Card'
            ? 'transfer'
            : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final account =
        ref.watch(currentAccountProvider(widget.account.id)) ?? widget.account;
    final txState = ref.watch(transactionsProvider);
    final categoriesState = ref.watch(categoriesProvider);
    final authState = ref.watch(authProvider);

    final currency = authState.profile?.preferredCurrency ?? 'USD';
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isCreditCard = account.type == 'Credit Card';

    // Filter transactions that affect this account
    final List<Transaction> allAccountTxs = accountHistoryRows(
      txState.transactions,
      account.id,
      _selectedDateRange?.start,
      _selectedDateRange?.end,
    );

    // Specific payment transactions into this credit card
    final List<Transaction> paymentTxs = allAccountTxs.where((tx) {
      return tx.effectiveDestinationAccountId == account.id;
    }).toList();

    final displayedTxs =
        (isCreditCard && _selectedViewTab == 1) ? paymentTxs : allAccountTxs;

    // Map categories for quick lookup
    final Map<int, Map<String, dynamic>> categoryMap = {};
    for (var cat in categoriesState.categories) {
      categoryMap[cat.id!] = {
        'name': cat.name,
        'color': cat.color,
        'icon': cat.icon,
      };
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(account.name),
        leading: IconButton(tooltip: 'Back', 
          icon: const Icon(Icons.arrow_back),
          onPressed: () => Navigator.pop(context),
        ),
        actions: [
          IconButton(
            icon: Icon(
              Icons.date_range,
              color:
                  _selectedDateRange != null ? AppColors.expense : null,
            ),
            tooltip: 'Filter by Date Range',
            onPressed: () async {
              final now = DateTime.now();
              final picked = await showDateRangePicker(
                context: context,
                firstDate: InputRules.dateLimits(_selectedDateRange?.start).first,
                lastDate: InputRules.dateLimits(_selectedDateRange?.end).last,
                initialDateRange: _selectedDateRange ??
                    DateTimeRange(
                      start: DateTime(now.year, now.month, 1),
                      end: DateTime(now.year, now.month, now.day),
                    ),
                builder: (context, child) {
                  return Theme(
                    data: Theme.of(context).copyWith(
                      colorScheme: ColorScheme.dark(
                        primary: AppColors.expense,
                        onPrimary: Colors.white,
                        surface:
                            isDark ? AppColors.dialogDark : Colors.white,
                      ),
                    ),
                    child: child!,
                  );
                },
              );
              if (picked != null) {
                setState(() {
                  _selectedDateRange = picked;
                });
              }
            },
          ),
          if (isCreditCard)
            IconButton(
              icon: const Icon(Icons.edit_outlined),
              tooltip: 'Edit credit card',
              onPressed: () => _editCard(account),
            ),
          if (isCreditCard)
            IconButton(
              icon: const Icon(Icons.payment),
              tooltip: 'Make CC Payment',
              onPressed: () => _openTransactionForm(context),
            ),
        ],
      ),
      body: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(
              child: Column(children: [
            // Account Summary Card
            Padding(
              padding:
                  const EdgeInsets.symmetric(horizontal: 16.0, vertical: 8.0),
              child: GlassmorphismCard(
                padding: const EdgeInsets.all(18.0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          isCreditCard ? 'AVAILABLE CREDIT' : 'CURRENT BALANCE',
                          style: const TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                            color: Colors.grey,
                            letterSpacing: 1.0,
                            ),
                        ),
                        if (account.isArchived)
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: AppColors.gold
                                  .withValues(alpha: 0.2),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: const Text(
                              'ARCHIVED',
                              style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold,
                                  color: AppColors.gold),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      isCreditCard
                          ? CurrencyFormatter.format(
                              account.availableCredit, currency)
                          : CurrencyFormatter.format(account.balance, currency),
                      style: TextStyle(
                        fontSize: 26,
                        fontWeight: FontWeight.bold,
                        color: isCreditCard
                            ? (account.availableCredit >= 0
                                ? (isDark
                                    ? Colors.white
                                    : AppColors.inkDark)
                                : AppColors.expense)
                            : (account.balance >= 0
                                ? (isDark
                                    ? Colors.white
                                    : AppColors.inkDark)
                                : AppColors.expense),
                        ),
                    ),
                    if (isCreditCard) ...[
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 16,
                        runSpacing: 4,
                        children: [
                          Text(
                            'Total outstanding: ${CurrencyFormatter.format(account.pendingPayment, currency)}',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: account.pendingPayment > 0
                                  ? AppColors.expense
                                  : Colors.green,
                            ),
                          ),
                          Text(
                            'Limit: ${CurrencyFormatter.format(account.limitAmount ?? 0, currency)}',
                            style: const TextStyle(
                                fontSize: 12, color: Colors.grey),
                          ),
                        ],
                      ),
                      if (account.minimumDue != null &&
                          account.minimumDue! > 0) ...[
                        const SizedBox(height: 4),
                        Text(
                          'Minimum Due: ${CurrencyFormatter.format(account.minimumDue!, currency)}',
                          style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: AppColors.gold),
                        ),
                      ],
                    ],
                  ],
                ),
              ),
            ),

            if (isCreditCard)
              AccountBillingCard(
                account: account,
                date: isCardBillingEnabled(account)
                    ? ref.watch(billingTodayProvider)
                    : DateTime.now(),
                currency: currency,
                configure: () => _editCard(account),
              ),

            if (isCreditCard)
              Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16.0, vertical: 4.0),
                child: Row(
                  children: [
                    Expanded(
                      child: ChoiceChip(
                        label: Center(
                          child: Text('All Activity (${allAccountTxs.length})',
                              style: const TextStyle(
                                  fontSize: 11, fontWeight: FontWeight.bold)),
                        ),
                        selected: _selectedViewTab == 0,
                        onSelected: (val) {
                          if (val) setState(() => _selectedViewTab = 0);
                        },
                        selectedColor:
                            AppColors.expense.withValues(alpha: 0.15),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: ChoiceChip(
                        label: Center(
                          child: Text('Payment History (${paymentTxs.length})',
                              style: const TextStyle(
                                  fontSize: 11, fontWeight: FontWeight.bold)),
                        ),
                        selected: _selectedViewTab == 1,
                        onSelected: (val) {
                          if (val) setState(() => _selectedViewTab = 1);
                        },
                        selectedColor: Colors.green.withValues(alpha: 0.15),
                        labelStyle: TextStyle(
                            color: _selectedViewTab == 1 ? Colors.green : null),
                      ),
                    ),
                  ],
                ),
              ),

            if (_selectedDateRange != null)
              Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16.0, vertical: 4.0),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Filtered: ${DateFormat('MMM dd, yyyy').format(_selectedDateRange!.start)} - ${DateFormat('MMM dd, yyyy').format(_selectedDateRange!.end)}',
                      style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: Colors.grey),
                    ),
                    TextButton(
                      onPressed: () =>
                          setState(() => _selectedDateRange = null),
                      child: const Text('Clear Filter',
                          style: TextStyle(
                              color: AppColors.expense,
                              fontSize: 11)),
                    ),
                  ],
                ),
              ),
          ])),
          if (txState.isLoading || displayedTxs.isEmpty)
            SliverToBoxAdapter(
                child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: txState.isLoading
                        ? const Center(
                            child: CircularProgressIndicator(
                                color: AppColors.expense))
                        : Center(
                            child: Text(
                              isCreditCard && _selectedViewTab == 1
                                  ? 'No bill payments recorded yet for this card.'
                                  : 'No transactions logged for this account.',
                              style: TextStyle(
                                  color:
                                      isDark ? Colors.white30 : Colors.black38),
                            ),
                          )))
          else
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              sliver: SliverList.builder(
                itemCount: displayedTxs.length,
                itemBuilder: (context, index) {
                  final tx = displayedTxs[index];

                  // Resolve category details
                  final cat = categoryMap[tx.categoryId] ??
                      {'name': 'Other', 'color': '757575', 'icon': 'category'};

                  return Padding(
                    padding: const EdgeInsets.only(bottom: 10.0),
                    child: TransactionListItem(
                      transaction: tx,
                      categoryName: cat['name'] as String,
                      categoryColorHex: cat['color'] as String,
                      categoryIconKey: cat['icon'] as String,
                      accountName: account.name,
                      currency: currency,
                      filterAccountId: account.id,
                      onTap: () {
                        _openTransactionForm(context, tx);
                      },
                      onLongPress: () {
                        _openTransactionForm(context, tx);
                      },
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
