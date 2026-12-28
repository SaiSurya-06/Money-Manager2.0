import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../providers/accounts_provider.dart';
import '../../providers/card_billing_provider.dart';
import '../../providers/auth_provider.dart';
import '../../models/account.dart';
import '../../core/utils/currency_formatter.dart';
import '../../widgets/common/empty_state.dart';
import '../../widgets/common/glassmorphism_card.dart';
import '../../widgets/common/icon_tile.dart';
import '../../widgets/common/notice.dart';
import '../../widgets/common/page_hero.dart';
import '../../widgets/common/segment_track.dart';
import '../../widgets/common/toast_notification.dart';
import 'account_card.dart';
import 'account_form.dart';
import 'account_transactions_page.dart';
import '../../core/utils/motion.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common/glass_sheet.dart';

/// What the delete confirmation says. An account with no entries can still
/// hold an opening balance, and deleting it takes that out of net worth.
@visibleForTesting
String deleteAccountMessage(Account account, String currency) {
  if (account.balanceMinorUnits == 0) return 'Delete empty account "${account.name}"?';
  return 'Delete account "${account.name}"? It has no transactions, but its balance of '
      '${CurrencyFormatter.format(account.balance, currency)} will be removed from your net worth.';
}

class AccountsPage extends ConsumerStatefulWidget {
  const AccountsPage({super.key});

  @override
  ConsumerState<AccountsPage> createState() => _AccountsPageState();
}

class _AccountsPageState extends ConsumerState<AccountsPage> {
  bool _showArchived = false;

  void _openAccountForm(BuildContext context, [Account? account]) {
    showGlassSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (context) => AccountForm(account: account),
    );
  }

  void _showAccountFailure(BuildContext context, String fallback) {
    // The provider's own sentence is shown when it is a plain rule ("archive it instead"), not a raw exception.
    final message = ref.read(accountsProvider).errorMessage;
    ToastNotification.show(
        context, message != null && !message.startsWith('Failed to') ? message : fallback,
        isError: true);
  }

  Future<void> _reorderAccounts(List<Account> accounts) async {
    final draft = [...accounts];
    final order = await showGlassSheet<List<int>>(
      context: context,
      isScrollControlled: true,
      enableDrag: false,
      builder: (sheetContext) => FractionallySizedBox(
        heightFactor: 0.8,
        child: SafeArea(
          top: false,
          child: StatefulBuilder(
            builder: (context, update) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ListTile(
                  contentPadding: const EdgeInsets.fromLTRB(16, 0, 4, 8),
                  title: Text('Reorder accounts', style: Theme.of(context).textTheme.titleLarge),
                  subtitle: const Text('Drag the handles to arrange your active accounts.'),
                  trailing: IconButton(
                    tooltip: 'Cancel reorder',
                    onPressed: () => Navigator.pop(sheetContext),
                    icon: const Icon(Icons.close),
                  ),
                ),
                Expanded(
                  child: ReorderableListView.builder(
                    buildDefaultDragHandles: false,
                    itemCount: draft.length,
                    onReorder: (oldIndex, newIndex) {
                      update(() {
                        if (newIndex > oldIndex) newIndex--;
                        draft.insert(newIndex, draft.removeAt(oldIndex));
                      });
                    },
                    itemBuilder: (context, index) {
                      final account = draft[index];
                      return ListTile(
                        key: ValueKey(account.id),
                        contentPadding: const EdgeInsets.fromLTRB(16, 0, 4, 0),
                        leading: accountIconTile(account),
                        title: Text(account.name, style: Theme.of(context).textTheme.titleSmall),
                        subtitle: Text(account.type),
                        trailing: ReorderableDragStartListener(
                          index: index,
                          child: const ColoredBox(
                            color: Colors.transparent,
                            child: SizedBox(
                              width: 48,
                              height: 48,
                              child: Icon(Icons.drag_handle, semanticLabel: 'Drag to reorder'),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                  child: FilledButton(
                    onPressed: () => Navigator.pop(
                      sheetContext,
                      draft.map((account) => account.id!).toList(),
                    ),
                    child: const Text('Save order'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (order == null || !mounted) return;
    try {
      await ref.read(accountsProvider.notifier).saveActiveAccountOrder(order);
    } catch (_) {
      if (mounted) {
        ToastNotification.show(
          context,
          'Could not save the order. Reopen Reorder and try again.',
          isError: true,
        );
      }
    }
  }

  /// How much of all card limits is used. Nothing without a card that has a limit.
  Widget _creditUtilization(List<Account> activeAccounts, String currency) {
    final ccAccounts = activeAccounts.where((a) => a.type == 'Credit Card').toList();
    if (ccAccounts.isEmpty) return const SizedBox.shrink();

    double totalLimit = 0.0;
    double totalUsed = 0.0;
    for (var cc in ccAccounts) {
      totalLimit += cc.limitAmount ?? 0.0;
      totalUsed += cc.pendingPayment;
    }

    if (totalLimit <= 0.0) return const SizedBox.shrink();

    final utilization = (totalUsed / totalLimit) * 100.0;
    final isOverLimit = utilization > 100.0;
    final isHighUtilization = utilization >= 30.0;

    final text = Theme.of(context).textTheme;
    final palette = AppPalette.of(context);
    final (tone, fill) = isOverLimit
        ? (palette.expense, palette.expense)
        : (isHighUtilization ? (palette.gold, AppColors.gold) : (palette.income, palette.income));

    return Padding(
      padding: const EdgeInsets.only(top: 24),
      child: GlassmorphismCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(child: Text('Credit utilization', style: text.titleSmall)),
                const SizedBox(width: 8),
                Text(
                  '${utilization.toStringAsFixed(1)}%',
                  style: text.titleLarge?.copyWith(color: tone),
                ),
              ],
            ),
            const SizedBox(height: 8),
            LinearProgressIndicator(
              value: (utilization / 100.0).clamp(0.0, 1.0),
              color: fill,
              borderRadius: BorderRadius.circular(4),
            ),
            const SizedBox(height: 8),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text('Used: ${CurrencyFormatter.format(totalUsed, currency)}', style: text.bodySmall),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'Limit: ${CurrencyFormatter.format(totalLimit, currency)}',
                    textAlign: TextAlign.end,
                    style: text.bodySmall,
                  ),
                ),
              ],
            ),
            if (isHighUtilization) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  Icon(
                    isOverLimit ? Icons.error_outline : Icons.warning_amber_outlined,
                    color: tone,
                    size: 16,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      isOverLimit
                          ? 'Over limit! Pay back immediately.'
                          : 'High utilization (>30%). May affect credit score.',
                      style: text.bodySmall?.copyWith(color: tone),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final accountsState = ref.watch(accountsProvider);
    final authState = ref.watch(authProvider);

    final currency = authState.profile?.preferredCurrency ?? 'USD';
    final text = Theme.of(context).textTheme;
    final palette = AppPalette.of(context);

    final displayedAccounts = _showArchived 
        ? accountsState.archivedAccounts 
        : accountsState.orderedActiveAccounts;
    final billingEnabled = displayedAccounts.map(isCardBillingEnabled).toList();
    final billingDay = billingEnabled.contains(true)
        ? ref.watch(billingTodayProvider)
        : null;
    final canReorder = !_showArchived &&
        displayedAccounts.length > 1 &&
        displayedAccounts.every((account) => account.id != null);

    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        flexibleSpace: const GlassBar(),
        title: const Row(
          children: [
            LogoTile(),
            SizedBox(width: 8),
            Flexible(
              child: Text('Accounts', maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
          ],
        ),
        actions: [
          IconButton(
            onPressed: () => _openAccountForm(context),
            icon: const Icon(Icons.add_card),
            tooltip: 'Add Account',
          ),
        ],
      ),
      body: accountsState.isLoading
          ? const Center(child: CircularProgressIndicator())
          : accountsState.accounts.isEmpty && accountsState.errorMessage != null
          ? Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  IconTile(Icons.error_outline, color: palette.expense, size: 56),
                  const SizedBox(height: 16),
                  Text('Could not load your accounts.', textAlign: TextAlign.center, style: text.titleMedium),
                  const SizedBox(height: 16),
                  OutlinedButton.icon(
                    onPressed: () => ref.read(accountsProvider.notifier).loadAccounts(),
                    icon: const Icon(Icons.refresh),
                    label: const Text('Retry'),
                  ),
                ],
              ),
            )
          : TweenAnimationBuilder<double>(
              tween: Tween<double>(begin: 0.0, end: 1.0),
              duration: entranceDuration(context),
              curve: Curves.easeOutQuart,
              builder: (context, value, child) => Opacity(opacity: value, child: child),
              child: CustomScrollView(
                key: const PageStorageKey('accounts-list'),
                clipBehavior: Clip.none, // so the hero is also painted behind the app bar
                slivers: [
                  SliverToBoxAdapter(
                    child: PageHero(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Net worth', style: text.labelMedium),
                          const SizedBox(height: 4),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Text(
                              CurrencyFormatter.format(
                                ref.watch(activeNetWorthMinorProvider) / 100,
                                currency,
                              ),
                              style: text.displayMedium,
                            ),
                          ),
                          if (ref.watch(activeCardBalanceMinorProvider) < 0)
                            Text(
                              'After card dues: ${CurrencyFormatter.format((ref.watch(activeNetWorthMinorProvider) + ref.watch(activeCardBalanceMinorProvider)) / 100, currency)}',
                              style: text.bodySmall,
                            ),
                          const SizedBox(height: 4),
                          Text(
                            '${accountsState.activeAccounts.length} Active Accounts${accountsState.archivedAccounts.isNotEmpty ? ' (${accountsState.archivedAccounts.length} archived)' : ''}',
                            style: text.bodySmall,
                          ),
                          _creditUtilization(accountsState.activeAccounts, currency),
                        ],
                      ),
                    ),
                  ),

                  // Filter Row: Active Accounts vs Archived Accounts
                  SliverPadding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    sliver: SliverToBoxAdapter(
                      child: SegmentTrack([
                        (
                          label: 'Active Accounts (${accountsState.activeAccounts.length})',
                          selected: !_showArchived,
                          onTap: () => setState(() => _showArchived = false),
                          color: null,
                        ),
                        (
                          label: 'Archived (${accountsState.archivedAccounts.length})',
                          selected: _showArchived,
                          onTap: () => setState(() => _showArchived = true),
                          color: null,
                        ),
                      ]),
                    ),
                  ),

                  if (_showArchived)
                    const SliverPadding(
                      padding: EdgeInsets.fromLTRB(16, 16, 16, 0),
                      sliver: SliverToBoxAdapter(
                        child: Notice(
                          icon: Icons.info_outline,
                          child: Text(
                            'Archived accounts preserve all history & balances. Long-press to edit or restore.',
                          ),
                        ),
                      ),
                    ),

                  if (canReorder)
                    SliverPadding(
                      padding: const EdgeInsets.only(right: 4), // the label itself ends at 16
                      sliver: SliverToBoxAdapter(
                        child: Align(
                          alignment: AlignmentDirectional.centerEnd,
                          child: TextButton.icon(
                            onPressed: () => _reorderAccounts(displayedAccounts),
                            icon: const Icon(Icons.reorder),
                            label: const Text('Reorder'),
                          ),
                        ),
                      ),
                    ),

                  // Account list
                  if (displayedAccounts.isEmpty)
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                      sliver: SliverToBoxAdapter(
                        child: EmptyState(
                          _showArchived ? 'No archived accounts.' : 'No active financial accounts created yet.',
                          icon: Icons.account_balance_wallet_outlined,
                        ),
                      ),
                    )
                  else
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(16, canReorder ? 0 : 16, 16, 0),
                      sliver: SliverAccountBoxes(
                        itemCount: displayedAccounts.length,
                        fullWidth: (index) => billingEnabled[index],
                        itemBuilder: (context, index, compact) {
                          final account = displayedAccounts[index];
                          final cardItem = AccountCard(
                            account: account,
                            compact: compact,
                            billingDay: billingEnabled[index] ? billingDay : null,
                            currency: currency,
                            onTap: () {
                              Navigator.push(
                                context,
                                MaterialPageRoute<void>(
                                  builder: (context) => AccountTransactionsPage(account: account),
                                ),
                              );
                            },
                            onLongPress: () => _openAccountForm(context, account),
                          );

                          return Dismissible(
                            key: ValueKey(account.id ?? account.createdAt.millisecondsSinceEpoch),
                            direction: DismissDirection.endToStart,
                            background: Container(
                              alignment: Alignment.centerRight,
                              padding: const EdgeInsets.only(right: 24),
                              decoration: BoxDecoration(
                                color: account.isArchived ? AppColors.gold : AppColors.expenseDark,
                                borderRadius: BorderRadius.circular(16),
                              ),
                              child: Icon(
                                account.isArchived ? Icons.unarchive : Icons.archive,
                                color: account.isArchived ? AppColors.darkBackground : Colors.white,
                              ),
                            ),
                            confirmDismiss: (direction) async {
                              if (account.isArchived) {
                                // Restore account
                                final restored = await ref.read(accountsProvider.notifier).restoreAccount(account.id!);
                                if (!context.mounted) return false;
                                if (restored) {
                                  ToastNotification.show(context, 'Account "${account.name}" restored.');
                                } else {
                                  _showAccountFailure(context, 'The account could not be restored.');
                                }
                                return false;
                              }

                              final txCount = await ref.read(accountsProvider.notifier).getTransactionCount(account.id!);
                              if (txCount > 0) {
                                // Offer archive instead of deletion
                                if (!context.mounted) return false;
                                final shouldArchive = await showDialog<bool>(
                                  context: context,
                                  builder: (context) => AlertDialog(
                                    title: const Text('Account Has Transactions'),
                                    content: Text('Account "${account.name}" has $txCount transactions. To safeguard your financial history, it cannot be permanently deleted.\n\nArchive it instead?'),
                                    actions: [
                                      TextButton(
                                        onPressed: () => Navigator.pop(context, false),
                                        child: const Text('Cancel'),
                                      ),
                                      ElevatedButton(
                                        onPressed: () => Navigator.pop(context, true),
                                        child: const Text('Archive'),
                                      ),
                                    ],
                                  ),
                                );

                                if (shouldArchive == true) {
                                  final archived = await ref.read(accountsProvider.notifier).archiveAccount(account.id!);
                                  if (context.mounted) {
                                    if (archived) {
                                      ToastNotification.show(context, 'Archived "${account.name}".');
                                    } else {
                                      _showAccountFailure(context, 'The account could not be archived.');
                                    }
                                  }
                                }
                                return false;
                              }

                              // 0 transactions: allow delete confirmation
                              if (!context.mounted) return false;
                              final confirmedDelete = await showDialog<bool>(
                                context: context,
                                builder: (context) => AlertDialog(
                                  title: const Text('Delete Account'),
                                  content: Text(deleteAccountMessage(account, currency)),
                                  actions: [
                                    TextButton(
                                      onPressed: () => Navigator.pop(context, false),
                                      child: const Text('Cancel'),
                                    ),
                                    ElevatedButton(
                                      style: ElevatedButton.styleFrom(
                                        backgroundColor: AppColors.expenseDark,
                                        foregroundColor: Colors.white,
                                      ),
                                      onPressed: () => Navigator.pop(context, true),
                                      child: const Text('Delete'),
                                    ),
                                  ],
                                ),
                              );
                              if (confirmedDelete != true) return false;
                              // Deleting here, not after the swipe finishes, so a failed delete leaves the row in place.
                              final deleted = await ref.read(accountsProvider.notifier).deleteAccount(account.id!);
                              if (!deleted && context.mounted) {
                                _showAccountFailure(context, 'The account could not be deleted.');
                              }
                              return false;
                            },
                            child: compact ? SizedBox.expand(child: cardItem) : cardItem,
                          );
                        },
                      ),
                    ),

                  const SliverToBoxAdapter(
                    child: SizedBox(height: 24),
                  ),
                ],
              ),
            ),
    );
  }
}
