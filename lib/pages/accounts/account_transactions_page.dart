import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../models/account.dart';
import '../../models/transaction.dart';
import '../../providers/transactions_provider.dart' hide DateTimeRange;
import '../../providers/categories_provider.dart';
import '../../providers/auth_provider.dart';
import '../../widgets/common/empty_state.dart';
import '../../widgets/common/page_hero.dart';
import '../../widgets/common/segment_track.dart';
import '../../widgets/common/status_pill.dart';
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
import '../../widgets/common/picker_theme.dart';
import '../../widgets/common/glass_sheet.dart';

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
    showGlassSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (context) => AccountForm(account: account),
    );
  }

  void _openTransactionForm(BuildContext context, [Transaction? tx]) {
    showGlassSheet<void>(
      context: context,
      isScrollControlled: true,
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
    final text = Theme.of(context).textTheme;
    final palette = AppPalette.of(context);
    final isCreditCard = account.type == 'Credit Card';
    final lead = isCreditCard ? account.availableCredit : account.balance;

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
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        flexibleSpace: const GlassBar(),
        title: Text(account.name),
        leading: IconButton(tooltip: 'Back', 
          icon: const Icon(Icons.arrow_back),
          onPressed: () => Navigator.pop(context),
        ),
        actions: [
          IconButton(
            icon: Icon(
              Icons.date_range,
              color: _selectedDateRange != null ? palette.gold : null,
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
                builder: pickerTheme,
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
        clipBehavior: Clip.none, // so the hero is also painted behind the app bar
        slivers: [
          SliverToBoxAdapter(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            PageHero(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(isCreditCard ? 'AVAILABLE CREDIT' : 'CURRENT BALANCE', style: text.labelMedium),
                      ),
                      if (account.isArchived) ...const [
                        SizedBox(width: 8),
                        StatusPill('ARCHIVED', color: AppColors.gold),
                      ],
                    ],
                  ),
                  const SizedBox(height: 4),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      CurrencyFormatter.format(lead, currency),
                      style: text.displayMedium?.copyWith(color: lead < 0 ? palette.expense : null),
                    ),
                  ),
                  if (isCreditCard) ...[
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 16,
                      runSpacing: 4,
                      children: [
                        Text(
                          'Total outstanding: ${CurrencyFormatter.format(account.pendingPayment, currency)}',
                          style: text.labelMedium?.copyWith(
                            color: account.pendingPayment > 0 ? palette.expense : palette.income,
                          ),
                        ),
                        Text(
                          'Limit: ${CurrencyFormatter.format(account.limitAmount ?? 0, currency)}',
                          style: text.bodySmall,
                        ),
                      ],
                    ),
                    if (account.minimumDue != null &&
                        account.minimumDue! > 0) ...[
                      const SizedBox(height: 4),
                      Text(
                        'Minimum Due: ${CurrencyFormatter.format(account.minimumDue!, currency)}',
                        style: text.labelMedium?.copyWith(color: palette.gold),
                      ),
                    ],
                  ],
                ],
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
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                child: SegmentTrack([
                  (
                    label: 'All Activity (${allAccountTxs.length})',
                    selected: _selectedViewTab == 0,
                    onTap: () => setState(() => _selectedViewTab = 0),
                    color: null,
                  ),
                  (
                    label: 'Payment History (${paymentTxs.length})',
                    selected: _selectedViewTab == 1,
                    onTap: () => setState(() => _selectedViewTab = 1),
                    color: null,
                  ),
                ]),
              ),

            if (_selectedDateRange != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 4, 8), // the button's label ends at 16
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Filtered: ${DateFormat('MMM dd, yyyy').format(_selectedDateRange!.start)} - ${DateFormat('MMM dd, yyyy').format(_selectedDateRange!.end)}',
                        style: text.bodySmall,
                      ),
                    ),
                    TextButton(
                      onPressed: () => setState(() => _selectedDateRange = null),
                      child: const Text('Clear Filter'),
                    ),
                  ],
                ),
              ),
          ])),
          if (txState.isLoading || displayedTxs.isEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: txState.isLoading
                    ? const Center(child: CircularProgressIndicator())
                    : EmptyState(
                        isCreditCard && _selectedViewTab == 1
                            ? 'No bill payments recorded yet for this card.'
                            : 'No transactions logged for this account.',
                        icon: Icons.receipt_long_outlined,
                      ),
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              sliver: SliverList.builder(
                itemCount: displayedTxs.length,
                itemBuilder: (context, index) {
                  final tx = displayedTxs[index];

                  // Resolve category details
                  final cat = categoryMap[tx.categoryId] ??
                      {'name': 'Other', 'color': '757575', 'icon': 'category'};

                  return Padding(
                    padding: const EdgeInsets.only(bottom: 8),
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
