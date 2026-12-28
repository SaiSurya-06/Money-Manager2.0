import 'dart:async';
import 'dart:math' as math;
import '../../core/database/category_rules.dart';
import '../../core/finance/input_rules.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../providers/transactions_provider.dart' hide DateTimeRange;
import '../../providers/transactions_provider.dart' as tp;
import '../../providers/accounts_provider.dart';
import '../../providers/auth_provider.dart';
import '../../providers/categories_provider.dart';
import '../../providers/transaction_templates_provider.dart';
import '../../models/category.dart';
import '../../models/transaction.dart';
import '../../models/account.dart';
import '../../models/transaction_template.dart';
import 'transaction_list_item.dart';
import 'transaction_form.dart';
import 'bulk_transaction_screen.dart';
import '../../widgets/common/toast_notification.dart';
import '../../widgets/common/glassmorphism_card.dart';
import '../../core/utils/app_logger.dart';
import '../../core/utils/currency_formatter.dart';
import '../../core/utils/pdf_report_helper.dart';
import '../../core/utils/category_icon_helper.dart';
import 'package:intl/intl.dart';
import 'dart:convert';
import '../../core/utils/motion.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common/picker_theme.dart';
import '../../widgets/common/glass_sheet.dart';
import '../../widgets/common/empty_state.dart';
import '../../widgets/common/icon_tile.dart';
import '../../widgets/common/month_row.dart';
import '../../widgets/common/page_hero.dart';
import '../../widgets/common/status_pill.dart';

/// The button that confirms a delete.
final _deleteStyle =
    ElevatedButton.styleFrom(backgroundColor: AppColors.expenseDark, foregroundColor: Colors.white);

class TransactionsPage extends ConsumerStatefulWidget {
  const TransactionsPage({super.key});

  @override
  ConsumerState<TransactionsPage> createState() => _TransactionsPageState();
}

class _TransactionsPageState extends ConsumerState<TransactionsPage> {
  // The page is rebuilt on every tab visit, so the box starts from the stored search (#94).
  late final TextEditingController _searchController =
      TextEditingController(text: ref.read(transactionsProvider).searchQuery);
  final Set<Transaction> _selectedTxs = {};
  bool _isSelectionMode = false;
  Timer? _searchDebounce;
  // Swiped-away rows leave the tree at once; the reload follows the delete.
  final Set<int> _dismissedIds = {};
  final _periodMenu = GlobalKey<PopupMenuButtonState<String>>();


  void _showBulkEditCategoryDialog(BuildContext context) {
    // Only active categories that fit every selected entry (#49).
    final selectedTypes = {
      for (final tx in _selectedTxs) if (tx.type != 'transfer') tx.type
    };
    final categories = ref.read(categoriesProvider).categories.where((c) =>
        !c.isArchived &&
        c.type != 'transfer' &&
        !CategoryRules.isCardPayment(c) &&
        (c.type == 'both' || c.type == 'person' || selectedTypes.every((t) => t == c.type))).toList();
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Bulk Change Category'),
        content: SizedBox(
          width: double.maxFinite,
          height: 300,
          child: ListView.builder(
            itemCount: categories.length,
            itemBuilder: (context, idx) {
              final cat = categories[idx];
              final hex = '0xFF${cat.color.replaceAll("#", "")}';
              final color = Color(int.tryParse(hex) ?? 0xFF757575);
              return ListTile(
                contentPadding: EdgeInsets.zero,
                leading: IconTile(CategoryIconHelper.getIcon(cat.icon), color: color),
                title: Text(cat.name),
                onTap: () async {
                  final success = await ref.read(transactionsProvider.notifier).bulkEditCategory(
                    _selectedTxs.toList(),
                    cat.id!,
                  );
                  if (success && mounted && context.mounted) {
                    ToastNotification.show(context, 'Updated category for ${_selectedTxs.length} transactions.');
                    setState(() {
                      _isSelectionMode = false;
                      _selectedTxs.clear();
                    });
                  } else if (!success && mounted && context.mounted) {
                    ToastNotification.show(context,
                        ref.read(transactionsProvider).errorMessage ?? 'Category change failed.',
                        isError: true);
                  }
                  if (!context.mounted) return;
                  Navigator.pop(context);
                },
              );
            },
          ),
        ),
      ),
    );
  }

  void _showBulkDeleteConfirm(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete Selected Transactions'),
        content: Text('Are you sure you want to delete ${_selectedTxs.length} transactions? This will revert account balances.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: _deleteStyle,
            onPressed: () async {
              final success = await ref.read(transactionsProvider.notifier).bulkDeleteTransactions(_selectedTxs.toList());
              if (!success && mounted && context.mounted) {
                ToastNotification.show(context, ref.read(transactionsProvider).errorMessage ?? 'The transactions could not be deleted.', isError: true);
              }
              if (success && mounted && context.mounted) {
                ToastNotification.show(context, 'Deleted ${_selectedTxs.length} transactions.');
                setState(() {
                  _isSelectionMode = false;
                  _selectedTxs.clear();
                });
              }
              if (!context.mounted) return;
              Navigator.pop(context);
            },
            child: const Text('Delete'),
          ),
        ],
      ),
    );
  }

  /// The height of a row of chips or text buttons: 48, or more when the user's text is larger.
  double _rowHeight(BuildContext context) => math.max(48, MediaQuery.textScalerOf(context).scale(20) + 16);

  Widget _buildTemplatesRow(BuildContext context, String currency) {
    final templatesState = ref.watch(transactionTemplatesProvider);
    if (templatesState.templates.isEmpty) return const SizedBox.shrink();

    final accounts = ref.watch(accountsProvider).accounts;
    final accountMap = {for (var a in accounts) a.id: a};
    final text = Theme.of(context).textTheme;
    final palette = AppPalette.of(context);

    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text('Quick-Add Templates', style: text.labelMedium),
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 8 + MediaQuery.textScalerOf(context).scale(36) + _rowHeight(context),
            child: ListView.builder(
              clipBehavior: Clip.none, // or the strip cuts the cards' shadow
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.only(left: 16, right: 8),
              itemCount: templatesState.templates.length,
              itemBuilder: (context, idx) {
                final tmpl = templatesState.templates[idx];
                final cat = (tmpl.categoryId == null ? null : _categoryMap[tmpl.categoryId]) ?? {
                  'name': tmpl.type == 'transfer' ? 'Transfer' : 'Uncategorized',
                  'color': '757575',
                  'icon': 'category'
                };
                final hex = '0xFF${(cat['color'] as String).replaceAll("#", "")}';
                final color = Color(int.tryParse(hex) ?? 0xFF757575);

                final acc = accountMap[tmpl.accountId];
                final isAccountMissing = acc == null;
                final isAccountArchived = acc?.isArchived ?? false;
                final accountName = acc?.name ?? 'Missing Account';

                // Gold warns that the template's account is gone.
                final warning = isAccountMissing || isAccountArchived ? palette.gold : null;

                final Color typeColor;
                if (tmpl.type == 'income') {
                  typeColor = palette.income;
                } else if (tmpl.type == 'transfer') {
                  typeColor = palette.gold;
                } else {
                  typeColor = palette.expense;
                }

                return Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: GlassmorphismCard(
                    width: 240,
                    padding: EdgeInsets.zero,
                    borderColor: warning,
                    child: InkWell(
                      onTap: () {
                        if (isAccountMissing || isAccountArchived) {
                          ToastNotification.show(
                            context,
                            'Account no longer available — please select an account',
                            isWarning: true,
                          );
                        }
                        _openTransactionFormWithTemplate(context, tmpl, isAccountMissing || isAccountArchived);
                      },
                      onLongPress: () {
                        showDialog<void>(
                          context: context,
                          builder: (context) => AlertDialog(
                            title: const Text('Delete Template'),
                            content: Text('Do you want to delete the template "${tmpl.title}"?'),
                            actions: [
                              TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
                              ElevatedButton(
                                style: _deleteStyle,
                                onPressed: () async {
                                  await ref.read(transactionTemplatesProvider.notifier).deleteTemplate(tmpl.id!);
                                  if (context.mounted) Navigator.pop(context);
                                },
                                child: const Text('Delete'),
                              ),
                            ],
                          ),
                        );
                      },
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 8, 4, 0),
                        child: Column(
                          children: [
                            // Row 1: Title and Amount
                            Padding(
                              padding: const EdgeInsets.only(right: 12),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      tmpl.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: text.titleSmall,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  ConstrainedBox(
                                    constraints: const BoxConstraints(maxWidth: 136),
                                    child: FittedBox(
                                      fit: BoxFit.scaleDown,
                                      child: Text(
                                        CurrencyFormatter.format(tmpl.amount, currency),
                                        style: text.titleSmall,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            // Row 2: Category and Account Name
                            Padding(
                              padding: const EdgeInsets.only(right: 12),
                              child: Row(
                                children: [
                                  Icon(
                                    CategoryIconHelper.getIcon(cat['icon'] as String),
                                    size: 12,
                                    color: palette.legible(color),
                                  ),
                                  const SizedBox(width: 4),
                                  // The rest of the line belongs to the account, whose name may carry the warning.
                                  ConstrainedBox(
                                    constraints: const BoxConstraints(maxWidth: 88),
                                    child: Text(
                                      cat['name'] as String,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: text.bodySmall,
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                  Text('•', style: text.bodySmall),
                                  const SizedBox(width: 4),
                                  Icon(
                                    Icons.account_balance_wallet_outlined,
                                    size: 12,
                                    color: warning ?? palette.muted,
                                  ),
                                  const SizedBox(width: 4),
                                  Flexible(
                                    child: Text(
                                      isAccountMissing
                                          ? 'Missing Account'
                                          : (isAccountArchived ? '$accountName (Archived)' : accountName),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: text.bodySmall?.copyWith(color: warning),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            // Row 3: Type badge & Quick Log button
                            Expanded(
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  // Flexible: with large text or a wide font the badge shrinks instead of overflowing the card.
                                  Flexible(child: StatusPill(tmpl.type.toUpperCase(), color: typeColor)),
                                  TextButton.icon(
                                    onPressed: () async {
                                      if (isAccountMissing || isAccountArchived) {
                                        ToastNotification.show(
                                          context,
                                          'Account no longer available — please select an account',
                                          isWarning: true,
                                        );
                                        _openTransactionFormWithTemplate(context, tmpl, true);
                                        return;
                                      }
                                      // A transfer or card payment needs its destination, so
                                      // Quick Log opens the pre-filled form instead (#2).
                                      final isCardPayment = ref.read(categoriesProvider).categories.any((c) =>
                                          c.id == tmpl.categoryId && CategoryRules.isCardPayment(c));
                                      if (tmpl.type == 'transfer' || isCardPayment || tmpl.categoryId == null) {
                                        ToastNotification.show(
                                          context,
                                          'Choose the destination account before saving.',
                                          isWarning: true,
                                        );
                                        _openTransactionFormWithTemplate(context, tmpl, false);
                                        return;
                                      }
                                      final success = await ref.read(transactionsProvider.notifier).addTransaction(
                                        accountId: tmpl.accountId,
                                        categoryId: tmpl.categoryId!,
                                        title: tmpl.title,
                                        amount: tmpl.amount,
                                        type: tmpl.type,
                                        date: DateTime.now(),
                                        recurrence: 'none',
                                        isPrivate: false,
                                      );
                                      if (success && mounted && context.mounted) {
                                        ToastNotification.show(
                                          context,
                                          'Quick Logged: ${tmpl.title} (${CurrencyFormatter.format(tmpl.amount, currency)}) to $accountName',
                                        );
                                      } else if (!success && mounted && context.mounted) {
                                        ToastNotification.show(
                                          context,
                                          ref.read(transactionsProvider).errorMessage ?? 'Quick Log could not save this entry.',
                                          isError: true,
                                        );
                                      }
                                    },
                                    icon: Icon(Icons.bolt, size: 16, color: palette.gold),
                                    label: const Text('Quick Log'),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Future<Map<String, dynamic>?> _showExportDateRangeSelector(BuildContext context) async {
    final DateTime now = DateTime.now();
    return showDialog<Map<String, dynamic>>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Select Export Date Range'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _buildRangeOption('Last 1 Month', () {
                final start = now.subtract(const Duration(days: 30));
                final range = tp.DateTimeRange(start: start, end: now);
                final str = 'Last 1 Month (${DateFormat('yyyy-MM-dd').format(start)} to ${DateFormat('yyyy-MM-dd').format(now)})';
                Navigator.of(context).pop({'range': range, 'label': str, 'start': start, 'end': now});
              }),
              const SizedBox(height: 8),
              _buildRangeOption('Last 3 Months', () {
                final start = now.subtract(const Duration(days: 90));
                final range = tp.DateTimeRange(start: start, end: now);
                final str = 'Last 3 Months (${DateFormat('yyyy-MM-dd').format(start)} to ${DateFormat('yyyy-MM-dd').format(now)})';
                Navigator.of(context).pop({'range': range, 'label': str, 'start': start, 'end': now});
              }),
              const SizedBox(height: 8),
              _buildRangeOption('Custom Date Range', () async {
                final picked = await showDateRangePicker(
                  context: context,
                  firstDate: InputRules.dateLimits(null).first,
                  lastDate: InputRules.dateLimits(null).last,
                  initialDateRange: DateTimeRange(start: now.subtract(const Duration(days: 7)), end: now),
                  builder: pickerTheme,
                );
                if (picked != null) {
                  final range = tp.DateTimeRange(start: picked.start, end: picked.end);
                  final str = '${DateFormat('yyyy-MM-dd').format(picked.start)} to ${DateFormat('yyyy-MM-dd').format(picked.end)}';
                  if (context.mounted) {
                    Navigator.of(context).pop({'range': range, 'label': str, 'start': picked.start, 'end': picked.end});
                  }
                }
              }),
              const SizedBox(height: 8),
              _buildRangeOption('All Transactions', () {
                Navigator.of(context).pop({'range': null, 'label': 'All Transactions', 'start': null, 'end': null});
              }),
            ],
          ),
        );
      },
    );
  }

  Widget _buildRangeOption(String label, VoidCallback onTap) {
    return SizedBox(
      width: double.infinity,
      child: OutlinedButton(onPressed: onTap, child: Text(label)),
    );
  }
  // Built from categoriesProvider (which build() watches) so new and renamed
  // categories show immediately (#101).
  Map<int, Map<String, dynamic>> get _categoryMap => {
        for (final c in ref.read(categoriesProvider).categories)
          if (c.id != null) c.id!: {'name': c.name, 'color': c.color, 'icon': c.icon},
      };

  @override
  void dispose() {
    _searchController.dispose();
    _searchDebounce?.cancel();
    super.dispose();
  }

  Future<void> _exportPdfReport(
    BuildContext context,
    List<Transaction> filteredTxs,
    String currency,
    Map<int, String> accountMap,
  ) async {
    final selection = await _showExportDateRangeSelector(context);
    if (selection == null) return; // User cancelled

    if (!context.mounted) return;
    final themeName = await showDialog<String>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Choose PDF Report Style'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                title: const Text('Classic Red'),
                contentPadding: EdgeInsets.zero,
                leading: const IconTile(Icons.palette, color: Colors.red),
                onTap: () => Navigator.pop(context, 'classic'),
              ),
              ListTile(
                title: const Text('Modern Blue'),
                contentPadding: EdgeInsets.zero,
                leading: const IconTile(Icons.palette, color: Colors.indigo),
                onTap: () => Navigator.pop(context, 'modern_blue'),
              ),
              ListTile(
                title: const Text('Minimalist Gray'),
                contentPadding: EdgeInsets.zero,
                leading: const IconTile(Icons.palette, color: Colors.grey),
                onTap: () => Navigator.pop(context, 'minimalist'),
              ),
              ListTile(
                title: const Text('Premium Gold'),
                contentPadding: EdgeInsets.zero,
                leading: const IconTile(Icons.palette, color: Colors.orange),
                onTap: () => Navigator.pop(context, 'premium_gold'),
              ),
            ],
          ),
        );
      },
    ) ?? 'classic';

    final Map<int, String> categoryNames = {};
    _categoryMap.forEach((id, cat) {
      categoryNames[id] = cat['name'] as String;
    });
    
    // Filter transactions to export based on selected range
    List<Transaction> exportTxs = filteredTxs;
    final start = selection['start'] as DateTime?;
    final end = selection['end'] as DateTime?;
    if (start != null && end != null) {
      final startOfDay = DateTime(start.year, start.month, start.day);
      final endOfDay = DateTime(end.year, end.month, end.day, 23, 59, 59, 999);
      exportTxs = filteredTxs.where((tx) {
        return (tx.date.isAfter(startOfDay) || tx.date.isAtSameMomentAs(startOfDay)) &&
               (tx.date.isBefore(endOfDay) || tx.date.isAtSameMomentAs(endOfDay));
      }).toList();
    }
    // The list holds split parents only; their parts give the category table its split categories.
    exportTxs = PdfReportHelper.withParts(exportTxs, ref.read(transactionsProvider).transactions);

    try {
      await PdfReportHelper.generateAndShareReport(
        transactions: exportTxs,
        categoryNames: categoryNames,
        accountNames: accountMap,
        currency: currency,
        dateRangeStr: selection['label'] as String,
        themeName: themeName,
      );
    } catch (e, st) {
      AppLogger.log('Exporting the Financial Summary PDF failed', level: LogLevel.error, error: e, stackTrace: st, tag: 'Transactions');
      if (context.mounted) {
        ToastNotification.show(context, 'Could not export the PDF. Please try again.', isError: true);
      }
    }
  }

  void _openTransactionForm(BuildContext context, [Transaction? tx]) {
    showGlassSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (context) => TransactionForm(transaction: tx),
    );
  }

  void _openTransactionFormWithTemplate(BuildContext context, TransactionTemplate tmpl, bool isAccountUnavailable) {
    showGlassSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (context) => TransactionForm(
        initialTitle: tmpl.title,
        initialAmount: tmpl.amount,
        initialType: tmpl.type,
        initialAccountId: isAccountUnavailable ? null : tmpl.accountId,
        initialCategoryId: tmpl.categoryId,
        initialTargetAccountId: tmpl.destinationAccountId,
        initialDate: DateTime.now(),
      ),
    );
  }



  /// A filter on a category that was deleted or merged (or came from an old
  /// preset) matches nothing; it is cleared once the categories have loaded.
  void _clearStaleCategoryFilter(TransactionsState txState, CategoriesState categoriesState) {
    if (categoriesState.isLoading || categoriesState.errorMessage != null ||
        categoriesState.categories.isEmpty) {
      return;
    }
    bool known(int? id) => categoriesState.categories.any((c) => c.id == id);
    final categoryGone = txState.filterCategoryId != null && !known(txState.filterCategoryId);
    final subcategoryGone = txState.filterSubcategoryId != null && !known(txState.filterSubcategoryId);
    if (!categoryGone && !subcategoryGone) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final notifier = ref.read(transactionsProvider.notifier);
      if (categoryGone) {
        notifier.setFilterCategory(null);
      } else {
        notifier.setFilterSubcategory(null);
      }
    });
  }

  static Color _categoryColor(String? hex, Color fallback) {
    final value = int.tryParse('0xFF${(hex ?? '').replaceAll('#', '')}');
    return value == null ? fallback : Color(value);
  }

  @override
  Widget build(BuildContext context) {
    final txState = ref.watch(transactionsProvider);
    final authState = ref.watch(authProvider);
    final accounts = ref.watch(accountsProvider).accounts;
    final categoriesState = ref.watch(categoriesProvider);
    final categories = categoriesState.categories;
    _clearStaleCategoryFilter(txState, categoriesState);

    final currency = authState.profile?.preferredCurrency ?? 'USD';
    final text = Theme.of(context).textTheme;
    final palette = AppPalette.of(context);

    // Totals, count, selection and export use recorded entries only; projected
    // recurring entries (negative ids) are listed separately as upcoming (#5).
    final allRows = ref.watch(transactionsProvider.notifier).getFilteredTransactions(includeProjected: true)
        .where((tx) => !_dismissedIds.contains(tx.id)).toList();
    final filteredTxs = allRows.where((tx) => tx.id == null || tx.id! >= 0).toList();
    final upcomingTxs = allRows.where((tx) => tx.id != null && tx.id! < 0).toList();

    double totalIncome = 0.0;
    double totalExpense = 0.0;
    final filterAccId = txState.filterAccountId;

    for (var tx in filteredTxs) {
      if (tx.parentId != null) continue;
      final destId = tx.effectiveDestinationAccountId;
      if (tx.type == 'income' && !tx.isGoalMove) {
        totalIncome += tx.amount;
      } else if (tx.isGoalMove) {
        // A goal move only counts from an account's point of view, like a transfer.
        if (filterAccId != null && tx.accountId == filterAccId) {
          if (tx.type == 'income') {
            totalIncome += tx.amount;
          } else {
            totalExpense += tx.amount;
          }
        }
      } else if (tx.isInternal) {
        // Transfers and card payments only count from an account's point of view.
        if (filterAccId != null) {
          if (destId == filterAccId) {
            totalIncome += tx.amount;
          } else if (tx.accountId == filterAccId) {
            totalExpense += tx.amount;
          }
        }
      } else if (tx.type == 'expense') {
        totalExpense += tx.amount;
      }
    }

    // Map account IDs to names
    final Map<int, String> accountMap = {};
    for (var acc in accounts) {
      accountMap[acc.id!] = acc.name;
    }

    // Both app bars are clear, as nothing passes under them; where the hero does scroll, it brings the glass.
    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: _isSelectionMode
          ? AppBar(
              titleSpacing: 0,
              leading: IconButton(tooltip: 'Close', 
                icon: const Icon(Icons.close),
                onPressed: () {
                  setState(() {
                    _isSelectionMode = false;
                    _selectedTxs.clear();
                  });
                },
              ),
              title: FittedBox(fit: BoxFit.scaleDown, child: Text('${_selectedTxs.length} Selected')),
              actions: [
                IconButton(
                  icon: const Icon(Icons.select_all),
                  onPressed: () {
                    setState(() {
                      _selectedTxs.addAll(filteredTxs);
                    });
                  },
                  tooltip: 'Select All',
                ),
                IconButton(
                  icon: const Icon(Icons.edit_note),
                  tooltip: 'Bulk Edit Details',
                  onPressed: () async {
                    final refresh = await Navigator.push<bool>(
                      context,
                      MaterialPageRoute(
                        builder: (context) => BulkTransactionScreen(
                          mode: BulkMode.edit,
                          initialTransactions: _selectedTxs.toList(),
                        ),
                      ),
                    );
                    if (refresh == true) {
                      setState(() {
                        _isSelectionMode = false;
                        _selectedTxs.clear();
                      });
                      ref.read(transactionsProvider.notifier).loadTransactions();
                    }
                  },
                ),
                IconButton(
                  icon: const Icon(Icons.edit_outlined),
                  onPressed: () => _showBulkEditCategoryDialog(context),
                  tooltip: 'Bulk Edit Category',
                ),
                IconButton(
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () => _showBulkDeleteConfirm(context),
                  tooltip: 'Bulk Delete',
                ),
              ],
            )
          : AppBar(
              titleSpacing: 0,
              title: Padding(
                padding: const EdgeInsets.only(left: 16),
                child: LayoutBuilder(
                  builder: (context, room) => Row(
                    children: [
                      // Beside the five actions the narrowest phones have room for the name only.
                      if (room.maxWidth >= 96) ...const [LogoTile(), SizedBox(width: 8)],
                      const Flexible(child: FittedBox(fit: BoxFit.scaleDown, child: Text('Ledger'))),
                    ],
                  ),
                ),
              ),
              actions: [
                IconButton(
                  icon: const Icon(Icons.playlist_add),
                  tooltip: 'Bulk Add Transactions',
                  onPressed: () async {
                    final refresh = await Navigator.push<bool>(
                      context,
                      MaterialPageRoute(
                        builder: (context) => const BulkTransactionScreen(mode: BulkMode.add),
                      ),
                    );
                    if (refresh == true) {
                      ref.read(transactionsProvider.notifier).loadTransactions();
                    }
                  },
                ),
                IconButton(
                  onPressed: () {
                    ref.read(transactionsProvider.notifier).toggleSortOrder();
                  },
                  icon: Icon(txState.sortAscending ? Icons.arrow_upward : Icons.arrow_downward),
                  tooltip: txState.sortAscending ? 'Sort Oldest First' : 'Sort Newest First',
                ),
                IconButton(
                  onPressed: () {
                    ref.read(transactionsProvider.notifier).resetFilters();
                    _searchController.clear();
                  },
                  icon: const Icon(Icons.filter_alt_off),
                  tooltip: 'Reset Filters',
                ),
                IconButton(
                  onPressed: () => _exportPdfReport(context, filteredTxs, currency, accountMap),
                  icon: const Icon(Icons.picture_as_pdf),
                  tooltip: 'Export PDF Report',
                ),
                PopupMenuButton<String>(
                  icon: const Icon(Icons.more_vert),
                  onSelected: (value) async {
                    if (value == 'import') {
                      ref.read(transactionsProvider.notifier).importTransactionsFromCsv(context);
                    } else if (value == 'export') {
                      final selection = await _showExportDateRangeSelector(context);
                      if (selection == null) return; // User cancelled
                      if (context.mounted) {
                        await ref.read(transactionsProvider.notifier).exportTransactionsToCsv(
                          context,
                          dateRange: selection['range'] as tp.DateTimeRange?,
                          dateRangeStr: selection['label'] as String?,
                        );
                      }
                    } else if (value == 'json') {
                      final selection = await _showExportDateRangeSelector(context);
                      if (selection == null) return; // User cancelled
                      if (context.mounted) {
                        await ref.read(transactionsProvider.notifier).exportTransactionsToJson(
                          context,
                          dateRange: selection['range'] as tp.DateTimeRange?,
                          dateRangeStr: selection['label'] as String?,
                        );
                      }
                    } else if (value == 'pdf') {
                      await _exportPdfReport(context, filteredTxs, currency, accountMap);
                    }
                  },
                  itemBuilder: (context) => [
                    const PopupMenuItem(
                      value: 'import',
                      child: Row(
                        children: [
                          Icon(Icons.file_upload, size: 20),
                          SizedBox(width: 8),
                          Text('Import CSV'),
                        ],
                      ),
                    ),
                    const PopupMenuItem(
                      value: 'export',
                      child: Row(
                        children: [
                          Icon(Icons.file_download, size: 20),
                          SizedBox(width: 8),
                          Text('Export CSV'),
                        ],
                      ),
                    ),
                    const PopupMenuItem(
                      value: 'json',
                      child: Row(
                        children: [
                          Icon(Icons.code, size: 20),
                          SizedBox(width: 8),
                          Text('Export JSON'),
                        ],
                      ),
                    ),
                    const PopupMenuItem(
                      value: 'pdf',
                      child: Row(
                        children: [
                          Icon(Icons.picture_as_pdf, size: 20),
                          SizedBox(width: 8),
                          Text('Export PDF Report'),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
      floatingActionButton: FloatingActionButton(
        tooltip: 'Add transaction',
        onPressed: () => _openTransactionForm(context),
        child: const Icon(Icons.add),
      ),
      body: TweenAnimationBuilder<double>(
        tween: Tween<double>(begin: 0.0, end: 1.0),
        duration: entranceDuration(context),
        curve: Curves.easeOutQuart,
        builder: (context, value, child) => Opacity(opacity: value, child: child),
        child: StandingHero(
          // Totals, templates, search and filters stay in place while the list scrolls: together they are the hero.
          hero: PageHero(
            padding: const EdgeInsets.only(top: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (filteredTxs.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: _buildTotal(
                            'FILTERED OUTFLOW',
                            '-${CurrencyFormatter.format(totalExpense, currency)}',
                            text.displayMedium,
                            gap: 4,
                          ),
                        ),
                        const SizedBox(width: 16),
                        ConstrainedBox(
                          // Large text may not take the lead figure's room.
                          constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.4),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              _buildTotal(
                                'FILTERED INFLOW',
                                '+${CurrencyFormatter.format(totalIncome, currency)}',
                                text.titleSmall?.copyWith(color: palette.income),
                              ),
                              const SizedBox(height: 4),
                              _buildTotal('LOGGED', '${filteredTxs.length}', text.titleSmall),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                _buildTemplatesRow(context, currency),

                // Search Bar and the advanced filters
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _searchController,
                          decoration: InputDecoration(
                            hintText: 'Search title or note...',
                            contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                            prefixIcon: const Icon(Icons.search),
                            suffixIcon: _searchController.text.isNotEmpty
                                ? IconButton(tooltip: 'Clear',
                                    onPressed: () {
                                      _searchController.clear();
                                      _searchDebounce?.cancel();
                                      ref.read(transactionsProvider.notifier).setSearchQuery('');
                                    },
                                    icon: const Icon(Icons.clear),
                                  )
                                : null,
                          ),
                          onChanged: (val) {
                            _searchDebounce?.cancel();
                            _searchDebounce = Timer(const Duration(milliseconds: 300), () {
                              ref.read(transactionsProvider.notifier).setSearchQuery(val);
                            });
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      // Advanced filters trigger button
                      IconButton(
                        style: IconButton.styleFrom(
                          fixedSize: const Size.square(48),
                          backgroundColor: palette.field,
                          side: BorderSide(color: palette.line),
                        ),
                        onPressed: () {
                          showGlassSheet<void>(
                            context: context,
                            isScrollControlled: true,
                            builder: (context) => const AdvancedFiltersSheet(),
                          );
                        },
                        icon: const Icon(Icons.tune, size: 20),
                        tooltip: 'Advanced Filters',
                      ),
                    ],
                  ),
                ),

                // Horizontal Filter Chips Row
                SizedBox(
                  height: math.max(48.0, MediaQuery.textScalerOf(context).scale(20) + 28),
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    children: [
                      // Type filter: Expense
                      _buildFilterChip(
                        label: 'Expenses',
                        isSelected: txState.filterType == 'expense',
                        onSelected: (selected) {
                          ref.read(transactionsProvider.notifier).setFilterType(selected ? 'expense' : null);
                        },
                      ),
                      const SizedBox(width: 8),

                      // Type filter: Income
                      _buildFilterChip(
                        label: 'Incomes',
                        isSelected: txState.filterType == 'income',
                        onSelected: (selected) {
                          ref.read(transactionsProvider.notifier).setFilterType(selected ? 'income' : null);
                        },
                      ),
                      const SizedBox(width: 8),

                      // Type filter: Transfer
                      _buildFilterChip(
                        label: 'Transfers',
                        isSelected: txState.filterType == 'transfer',
                        onSelected: (selected) {
                          ref.read(transactionsProvider.notifier).setFilterType(selected ? 'transfer' : null);
                        },
                      ),

                      if (accounts.isNotEmpty) ...[
                        const SizedBox(width: 16),
                        // Account selector chip
                        _buildAccountSelectorChip(accounts),
                      ],
                      if (categories.isNotEmpty) ...[
                        const SizedBox(width: 8),
                        _buildCategorySelectorChip(categories),
                      ],
                      const SizedBox(width: 8),
                      _buildDateRangeSelectorChip(context),
                    ],
                  ),
                ),
              ],
            ),
          ),
          child: Column(
            children: [
              const ScrollHairline(),

              // Ledger List
              Expanded(
                child: txState.isLoading && txState.transactions.isEmpty
                    ? const Center(child: CircularProgressIndicator())
                    : txState.loadFailed && txState.transactions.isEmpty
                    ? Center(
                        child: SingleChildScrollView(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              IconTile(Icons.error_outline, color: palette.expense, size: 56),
                              const SizedBox(height: 16),
                              Text(
                                'Could not load your transactions.',
                                textAlign: TextAlign.center,
                                style: text.bodyMedium?.copyWith(color: palette.muted),
                              ),
                              const SizedBox(height: 16),
                              OutlinedButton.icon(
                                onPressed: () => ref.read(transactionsProvider.notifier).loadTransactions(postDue: true),
                                icon: const Icon(Icons.refresh),
                                label: const Text('Retry'),
                              ),
                            ],
                          ),
                        ),
                      )
                    : filteredTxs.isEmpty
                        ? const EmptyState('No transactions found.', icon: Icons.receipt_long_outlined)
                        : ListView.builder(
                            key: const PageStorageKey('ledger-list'),
                            padding: const EdgeInsets.only(top: 8, bottom: 88), // the add button floats over the last 88
                            itemCount: filteredTxs.length + (upcomingTxs.isEmpty ? 0 : upcomingTxs.length + 1),
                            itemBuilder: (context, index) {
                              if (index == filteredTxs.length) {
                                return Padding(
                                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                                  child: Text('UPCOMING (not counted in totals)', style: text.labelMedium),
                                );
                              }
                              final tx = index < filteredTxs.length
                                  ? filteredTxs[index]
                                  : upcomingTxs[index - filteredTxs.length - 1];
                            
                              // Look up category metadata
                              final cat = _categoryMap[tx.categoryId] ?? {
                                'name': 'Other',
                                'color': '757575',
                                'icon': 'category'
                              };

                              final sourceAccName = accountMap[tx.accountId] ?? 'Account';
                              final destId = tx.effectiveDestinationAccountId;
                              final destAccName = destId != null ? accountMap[destId] : null;
                              final accName = (tx.type == 'transfer' && destAccName != null)
                                  ? '$sourceAccName ➔ $destAccName'
                                  : sourceAccName;
                              final isSelected = _selectedTxs.contains(tx);

                              final listItem = TransactionListItem(
                                transaction: tx,
                                categoryName: cat['name'] as String,
                                categoryColorHex: cat['color'] as String,
                                categoryIconKey: cat['icon'] as String,
                                accountName: accName,
                                currency: currency,
                                filterAccountId: txState.filterAccountId,
                                onTap: () {
                                  if (_isSelectionMode) {
                                    if (tx.id != null && tx.id! < 0) return; // upcoming rows cannot be selected
                                    setState(() {
                                      if (isSelected) {
                                        _selectedTxs.remove(tx);
                                        if (_selectedTxs.isEmpty) {
                                          _isSelectionMode = false;
                                        }
                                      } else {
                                        _selectedTxs.add(tx);
                                      }
                                    });
                                  } else {
                                    // Prevent editing virtual projections directly
                                    if (tx.id != null && tx.id! < 0) {
                                      ToastNotification.show(
                                        context,
                                        'This is a projected future transaction. Edit the original transaction to modify it.',
                                        isWarning: true
                                      );
                                      return;
                                    }
                                    _openTransactionForm(context, tx);
                                  }
                                },
                                onLongPress: () {
                                  if (tx.id != null && tx.id! < 0) return;
                                  if (!_isSelectionMode) {
                                    setState(() {
                                      _isSelectionMode = true;
                                      _selectedTxs.add(tx);
                                    });
                                  }
                                },
                                confirmDismiss: (direction) async {
                                  if (tx.id != null && tx.id! < 0) return false;
                                  final confirmed = await showDialog<bool>(
                                    context: context,
                                    builder: (context) {
                                      return AlertDialog(
                                        title: const Text('Delete Transaction'),
                                        content: Text('Are you sure you want to delete "${tx.title}"? This will modify your account balance.'),
                                        actions: [
                                          TextButton(
                                            onPressed: () => Navigator.pop(context, false),
                                            child: const Text('Cancel'),
                                          ),
                                          ElevatedButton(
                                            style: _deleteStyle,
                                            onPressed: () => Navigator.pop(context, true),
                                            child: const Text('Delete'),
                                          ),
                                        ],
                                      );
                                    },
                                  );
                                  return confirmed == true;
                                },
                                onDismissed: (direction) async {
                                  // Capture before awaiting: the list is rebuilt while the delete reloads (#18).
                                  final messenger = ScaffoldMessenger.of(context);
                                  final notifier = ref.read(transactionsProvider.notifier);
                                  if (tx.id != null) setState(() => _dismissedIds.add(tx.id!));
                                  final success = await notifier.deleteTransaction(tx);
                                  if (tx.id != null && mounted) setState(() => _dismissedIds.remove(tx.id!));
                                  if (!success && mounted) {
                                    messenger.showSnackBar(SnackBar(
                                      content: Text(ref.read(transactionsProvider).errorMessage ?? 'The transaction could not be deleted.'),
                                      backgroundColor: AppColors.expenseDark,
                                    ));
                                  }
                                  if (success) {
                                    messenger.clearSnackBars();
                                    messenger.showSnackBar(
                                      SnackBar(
                                        padding: const EdgeInsets.fromLTRB(16, 4, 0, 4), // as high as a toast
                                        content: Text('Deleted "${tx.title}"'),
                                        action: SnackBarAction(
                                          label: 'Undo',
                                          onPressed: () async {
                                            final restored = await notifier.restoreTransaction(tx);
                                            if (!restored) {
                                              messenger.showSnackBar(SnackBar(
                                                content: Text((mounted ? ref.read(transactionsProvider).errorMessage : null) ??
                                                    'Undo failed. "${tx.title}" was not restored.'),
                                                backgroundColor: AppColors.expenseDark,
                                              ));
                                            }
                                          },
                                        ),
                                      ),
                                    );
                                  }
                                },
                              );
                            
                              final selecting = _isSelectionMode && !(tx.id != null && tx.id! < 0);
                              return Padding(
                                // A tick has its own margin inside its 48 px, so it still stands on the page margin.
                                padding: EdgeInsets.fromLTRB(selecting ? 0 : 16, 0, 16, 8),
                                child: selecting
                                    ? Row(
                                        children: [
                                          Checkbox(
                                            value: isSelected,
                                            onChanged: (val) {
                                              setState(() {
                                                if (val == true) {
                                                  _selectedTxs.add(tx);
                                                } else {
                                                  _selectedTxs.remove(tx);
                                                  if (_selectedTxs.isEmpty) {
                                                    _isSelectionMode = false;
                                                  }
                                                }
                                              });
                                            },
                                          ),
                                          Expanded(
                                            child: DecoratedBox(
                                              position: DecorationPosition.foreground,
                                              decoration: BoxDecoration(
                                                borderRadius: BorderRadius.circular(16),
                                                border: isSelected ? Border.all(color: AppColors.gold) : null,
                                              ),
                                              child: listItem,
                                            ),
                                          ),
                                        ],
                                      )
                                    : listItem,
                              );
                            },
                          ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// A total with its label above. A long amount shrinks to fit.
  Widget _buildTotal(String label, String value, TextStyle? style, {double gap = 0}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.labelMedium),
        SizedBox(height: gap),
        FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(value, style: style)),
      ],
    );
  }

  Widget _buildFilterChip({
    required String label,
    required bool isSelected,
    required ValueChanged<bool> onSelected,
  }) {
    return ChoiceChip(label: Text(label), selected: isSelected, showCheckmark: false, onSelected: onSelected);
  }

  /// A filter that opens a picker: its current choice and a drop-down arrow.
  Widget _buildPickerChip({
    IconData? icon,
    required String label,
    required bool isSelected,
    required VoidCallback onTap,
  }) {
    final palette = AppPalette.of(context);
    final color = isSelected ? palette.gold : palette.muted;
    return RawChip(
      avatar: icon == null ? null : Icon(icon, color: color),
      label: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label),
          const SizedBox(width: 4),
          Icon(Icons.arrow_drop_down, size: 16, color: color),
        ],
      ),
      labelStyle: isSelected ? ChipTheme.of(context).secondaryLabelStyle : null,
      selected: isSelected,
      showCheckmark: false,
      onPressed: onTap,
    );
  }

  void _showMultiAccountFilterModal(BuildContext context) {
    showGlassSheet<void>(
      context: context,
      builder: (context) {
        return Consumer(
          builder: (context, ref, child) {
            final txState = ref.watch(transactionsProvider);
            final accounts = ref.watch(accountsProvider).activeAccounts;
            final selectedIds = txState.filterAccountIds;
            final isAllSelected = selectedIds.isEmpty;

            final text = Theme.of(context).textTheme;
            final palette = AppPalette.of(context);
            return Padding(
              padding: const EdgeInsets.only(top: 8, bottom: 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(left: 16, right: 4),
                    child: Row(
                      children: [
                        Expanded(child: Text('Filter by Accounts', style: text.titleLarge)),
                        TextButton(
                          onPressed: () {
                            ref.read(transactionsProvider.notifier).setFilterAccounts([]);
                          },
                          child: const Text('Reset All'),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                    leading: IconTile(
                      isAllSelected ? Icons.check_circle : Icons.radio_button_unchecked,
                      color: isAllSelected ? palette.gold : palette.muted,
                    ),
                    title: const Text('All Accounts'),
                    onTap: () {
                      ref.read(transactionsProvider.notifier).setFilterAccounts([]);
                    },
                  ),
                  Flexible(
                    child: ListView.builder(
                      shrinkWrap: true,
                      itemCount: accounts.length,
                      itemBuilder: (context, index) {
                        final acc = accounts[index];
                        final isSelected = selectedIds.contains(acc.id);
                        final hex = '0xFF${acc.color.replaceAll("#", "")}';
                        final color = Color(int.tryParse(hex) ?? 0xFFE53935);

                        return CheckboxListTile(
                          // The tick has a margin of its own, so it still stands on the page margin.
                          contentPadding: const EdgeInsets.only(left: 16, right: 4),
                          secondary: IconTile(Icons.account_balance_wallet, color: color),
                          title: Text(acc.name),
                          subtitle: Text(acc.type),
                          value: isSelected,
                          onChanged: (val) {
                            if (acc.id != null) {
                              ref.read(transactionsProvider.notifier).toggleFilterAccount(acc.id!);
                            }
                          },
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 16),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: SizedBox(
                      width: double.infinity,
                      child: ElevatedButton(
                        onPressed: () => Navigator.pop(context),
                        child: const Text('Apply Filter'),
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildAccountSelectorChip(List<Account> accounts) {
    final txState = ref.watch(transactionsProvider);
    final selectedIds = txState.filterAccountIds;
    final isSelected = selectedIds.isNotEmpty;

    String labelText = 'All Accounts';
    if (selectedIds.length == 1) {
      final acc = accounts.firstWhere(
        (a) => a.id == selectedIds.first, 
        orElse: () => Account(name: 'Account', type: 'Bank', balance: 0, icon: '', color: '', isShared: false, createdAt: DateTime.now()),
      );
      labelText = acc.name;
    } else if (selectedIds.length > 1) {
      labelText = '${selectedIds.length} Accounts';
    }

    return _buildPickerChip(
      icon: Icons.account_balance_wallet_outlined,
      label: labelText,
      isSelected: isSelected,
      onTap: () => _showMultiAccountFilterModal(context),
    );
  }

  Widget _buildCategorySelectorChip(List<Category> categories) {
    final txState = ref.watch(transactionsProvider);

    // A filter on a category that no longer exists is shown as no filter while it is cleared.
    final selectedParent = categories.where((c) => c.id == txState.filterCategoryId).firstOrNull;
    final hasParent = selectedParent != null;
    final hasSub = hasParent && categories.any((c) => c.id == txState.filterSubcategoryId);

    String label = 'All Categories';
    bool isSelected = false;

    if (hasParent) {
      isSelected = true;
      final parent = selectedParent;
      if (hasSub) {
        final sub = categories.firstWhere((c) => c.id == txState.filterSubcategoryId);
        label = '${parent.name} > ${sub.name}';
      } else {
        label = parent.name;
      }
    }

    return _buildPickerChip(
      icon: selectedParent == null ? null : CategoryIconHelper.getIcon(selectedParent.icon),
      label: label,
      isSelected: isSelected,
      onTap: () => _showCategoryFilterSheet(context, categories),
    );
  }

  void _showCategoryFilterSheet(BuildContext context, List<Category> categories) {
    final parentCategories = categories.where((c) => c.parentId == null).toList();

    showGlassSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (context) {
        return Consumer(
          builder: (context, ref, child) {
            final txState = ref.watch(transactionsProvider);
            final text = Theme.of(context).textTheme;
            final palette = AppPalette.of(context);
            return Container(
              padding: const EdgeInsets.only(top: 8),
              constraints: BoxConstraints(
                maxHeight: MediaQuery.of(context).size.height * 0.75,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(left: 16, right: 4),
                    child: Row(
                      children: [
                        Expanded(child: Text('Filter by Category', style: text.titleLarge)),
                        TextButton(
                          onPressed: () {
                            ref.read(transactionsProvider.notifier).setFilterCategory(null);
                            Navigator.pop(context);
                          },
                          child: const Text('Clear Filter'),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: ListView.builder(
                      padding: const EdgeInsets.only(bottom: 24),
                      itemCount: parentCategories.length,
                      itemBuilder: (context, index) {
                        final parent = parentCategories[index];
                        final sublist = categories.where((c) => c.parentId == parent.id).toList();
                        final isParentSelected = txState.filterCategoryId == parent.id && txState.filterSubcategoryId == null;

                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            ListTile(
                              leading: IconTile(
                                CategoryIconHelper.getIcon(parent.icon),
                                color: _categoryColor(parent.color, palette.muted),
                              ),
                              title: Text(
                                parent.name,
                                style: txState.filterCategoryId == parent.id
                                    ? text.titleSmall?.copyWith(color: palette.gold)
                                    : null,
                              ),
                              trailing: isParentSelected
                                  ? Icon(Icons.check_circle, color: palette.gold, size: 20)
                                  : null,
                              onTap: () {
                                ref.read(transactionsProvider.notifier).setFilterCategory(parent.id);
                                Navigator.pop(context);
                              },
                            ),
                            if (sublist.isNotEmpty) ...[
                              Padding(
                                padding: const EdgeInsets.fromLTRB(72, 0, 16, 8),
                                child: Wrap(
                                  spacing: 8,
                                  children: sublist.map((sub) {
                                    final isSubSelected = txState.filterSubcategoryId == sub.id;
                                    return ChoiceChip(
                                      label: Text(sub.name),
                                      selected: isSubSelected,
                                      showCheckmark: false,
                                      onSelected: (selected) {
                                        if (selected) {
                                          ref.read(transactionsProvider.notifier).setFilterCategory(parent.id);
                                          ref.read(transactionsProvider.notifier).setFilterSubcategory(sub.id);
                                        } else {
                                          ref.read(transactionsProvider.notifier).setFilterCategory(parent.id);
                                        }
                                        Navigator.pop(context);
                                      },
                                    );
                                  }).toList(),
                                ),
                              ),
                            ],
                          ],
                        );
                      },
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }


  Widget _buildDateRangeSelectorChip(BuildContext context) {
    final txState = ref.watch(transactionsProvider);
    final isSelected = txState.filterDateRange != null;

    String dateLabel = 'All-Time';
    if (txState.filterDateRange != null) {
      final start = txState.filterDateRange!.start;
      final end = txState.filterDateRange!.end;
      final now = DateTime.now();
      final thisMonthStart = DateTime(now.year, now.month, 1);
      final thisMonthEnd = DateTime(now.year, now.month + 1, 0);
      final sevenDaysAgo = DateTime(now.year, now.month, now.day).subtract(const Duration(days: 7));
      final thirtyDaysAgo = DateTime(now.year, now.month, now.day).subtract(const Duration(days: 30));

      final startDay = DateTime(start.year, start.month, start.day);
      final endDay = DateTime(end.year, end.month, end.day);
      final todayMidnight = DateTime(now.year, now.month, now.day);

      if (start.day == 1 && endDay == DateTime(start.year, start.month + 1, 0)) {
        dateLabel = DateFormat('MMMM yyyy').format(start);
      } else if (startDay == DateTime(thisMonthStart.year, thisMonthStart.month, thisMonthStart.day) &&
          endDay == DateTime(thisMonthEnd.year, thisMonthEnd.month, thisMonthEnd.day)) {
        dateLabel = 'This Month';
      } else if (startDay == DateTime(sevenDaysAgo.year, sevenDaysAgo.month, sevenDaysAgo.day) &&
          endDay == todayMidnight) {
        dateLabel = 'Last 7 Days';
      } else if (startDay == DateTime(thirtyDaysAgo.year, thirtyDaysAgo.month, thirtyDaysAgo.day) &&
          endDay == todayMidnight) {
        dateLabel = 'Last 30 Days';
      } else {
        final df = DateFormat(start.year == end.year && end.year == now.year ? 'MMM dd' : 'MMM dd, yyyy');
        dateLabel = '${df.format(start)} - ${df.format(end)}';
      }
    }

    return MergeSemantics(
      child: PopupMenuButton<String>(
        key: _periodMenu,
        enabled: false, // the chip opens the menu itself, so its touch highlight has the shape of the chip
        initialValue: isSelected ? 'custom' : 'all',
        onSelected: (val) async {
          final now = DateTime.now();
          final todayMidnight = DateTime(now.year, now.month, now.day);
          if (val == 'all') {
            ref.read(transactionsProvider.notifier).setFilterDateRange(null);
          } else if (val == 'this_month') {
            final start = DateTime(now.year, now.month, 1);
            final end = DateTime(now.year, now.month + 1, 0);
            ref.read(transactionsProvider.notifier).setFilterDateRange(
              tp.DateTimeRange(start: start, end: end),
            );
          } else if (val == '7_days') {
            final start = todayMidnight.subtract(const Duration(days: 7));
            ref.read(transactionsProvider.notifier).setFilterDateRange(
              tp.DateTimeRange(start: start, end: todayMidnight),
            );
          } else if (val == '30_days') {
            final start = todayMidnight.subtract(const Duration(days: 30));
            ref.read(transactionsProvider.notifier).setFilterDateRange(
              tp.DateTimeRange(start: start, end: todayMidnight),
            );
          } else if (val == 'select_month') {
            final picked = await _showMonthYearPickerDialog(context);
            if (picked != null) {
              ref.read(transactionsProvider.notifier).setFilterDateRange(picked);
            }
          } else if (val == 'custom') {
            final picked = await showDateRangePicker(
              context: context,
              firstDate: InputRules.dateLimits(txState.filterDateRange?.start).first,
              lastDate: InputRules.dateLimits(txState.filterDateRange?.end).last,
              initialDateRange: txState.filterDateRange != null
                  ? DateTimeRange(
                      start: txState.filterDateRange!.start,
                      end: txState.filterDateRange!.end,
                    )
                  : null,
              builder: pickerTheme,
            );
            if (picked != null) {
              ref.read(transactionsProvider.notifier).setFilterDateRange(
                tp.DateTimeRange(start: picked.start, end: picked.end),
              );
            }
          }
        },
        itemBuilder: (context) {
          return const [
            PopupMenuItem<String>(
              value: 'all',
              child: Text('All-Time'),
            ),
            PopupMenuItem<String>(
              value: 'this_month',
              child: Text('This Month'),
            ),
            PopupMenuItem<String>(
              value: '7_days',
              child: Text('Last 7 Days'),
            ),
            PopupMenuItem<String>(
              value: '30_days',
              child: Text('Last 30 Days'),
            ),
            PopupMenuItem<String>(
              value: 'select_month',
              child: Text('Select Month...'),
            ),
            PopupMenuDivider(),
            PopupMenuItem<String>(
              value: 'custom',
              child: Text('Custom Range...'),
            ),
          ];
        },
        child: _buildPickerChip(
          icon: Icons.calendar_today_outlined,
          label: dateLabel,
          isSelected: isSelected,
          onTap: () => _periodMenu.currentState!.showButtonMenu(),
        ),
      ),
    );
  }

  Future<tp.DateTimeRange?> _showMonthYearPickerDialog(BuildContext context) async {
    final now = DateTime.now();
    int selectedYear = now.year;
    int selectedMonth = now.month;
    final months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'
    ];

    return showDialog<tp.DateTimeRange>(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              title: const Text('Select Month'),
              content: SizedBox(
                width: double.maxFinite, // the grid cannot tell the dialog its own width
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    MonthRow(
                      '$selectedYear',
                      onPrevious: () {
                        setDialogState(() {
                          selectedYear--;
                        });
                      },
                      onNext: () {
                        setDialogState(() {
                          selectedYear++;
                        });
                      },
                    ),
                    const SizedBox(height: 8),
                    GridView.builder(
                      shrinkWrap: true,
                      padding: EdgeInsets.zero,
                      physics: const NeverScrollableScrollPhysics(),
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: 3,
                        crossAxisSpacing: 8,
                        mainAxisExtent: _rowHeight(context),
                      ),
                      itemCount: 12,
                      itemBuilder: (context, index) {
                        final monthNum = index + 1;
                        final isSelected = selectedMonth == monthNum;
                        return ChoiceChip(
                          label: Align(heightFactor: 1, child: Text(months[index])), // as wide as its cell
                          selected: isSelected,
                          showCheckmark: false,
                          onSelected: (_) {
                            setDialogState(() {
                              selectedMonth = monthNum;
                            });
                          },
                        );
                      },
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Cancel'),
                ),
                ElevatedButton(
                  onPressed: () {
                    final start = DateTime(selectedYear, selectedMonth, 1);
                    final end = DateTime(selectedYear, selectedMonth + 1, 0, 23, 59, 59);
                    Navigator.pop(context, tp.DateTimeRange(start: start, end: end));
                  },
                  child: const Text('Select'),
                ),
              ],
            );
          },
        );
      },
    );
  }
}

class AdvancedFiltersSheet extends ConsumerStatefulWidget {
  const AdvancedFiltersSheet({super.key});

  @override
  ConsumerState<AdvancedFiltersSheet> createState() => _AdvancedFiltersSheetState();
}

class _AdvancedFiltersSheetState extends ConsumerState<AdvancedFiltersSheet> {
  final TextEditingController _presetNameController = TextEditingController();

  @override
  void dispose() {
    _presetNameController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final txState = ref.watch(transactionsProvider);
    final text = Theme.of(context).textTheme;
    final palette = AppPalette.of(context);

    final maxTransactionAmount = txState.transactions.isEmpty
        ? 1000.0
        : txState.transactions.map((t) => t.amount).fold<double>(0.0, (m, val) => val > m ? val : m);

    final Set<String> allTags = {};
    for (var tx in txState.transactions) {
      allTags.addAll(transactionTags(tx));
    }

    // The largest entry can be gone since the range was chosen.
    final double currentMin = (txState.minAmount ?? 0.0).clamp(0.0, maxTransactionAmount);
    final double currentMax = (txState.maxAmount ?? maxTransactionAmount).clamp(currentMin, maxTransactionAmount);

    final authState = ref.watch(authProvider);
    final currency = authState.profile?.preferredCurrency ?? 'USD';

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Advanced Filters', style: text.titleLarge),
            const SizedBox(height: 24),

            Text('Amount Range', style: text.titleSmall),
            const SizedBox(height: 4),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(CurrencyFormatter.format(currentMin, currency), style: text.bodyMedium),
                Text(CurrencyFormatter.format(currentMax, currency), style: text.bodyMedium),
              ],
            ),
            RangeSlider(
              values: RangeValues(currentMin, currentMax),
              min: 0.0,
              max: maxTransactionAmount,
              divisions: maxTransactionAmount > 0 ? maxTransactionAmount.round().clamp(1, 100) : 1,
              labels: RangeLabels(
                CurrencyFormatter.format(currentMin, currency),
                CurrencyFormatter.format(currentMax, currency),
              ),
              onChanged: (RangeValues values) {
                ref.read(transactionsProvider.notifier).setMinAmount(values.start == 0.0 ? null : values.start);
                ref.read(transactionsProvider.notifier).setMaxAmount(values.end == maxTransactionAmount ? null : values.end);
              },
            ),
            const SizedBox(height: 8),

            Text('Filter by Account', style: text.titleSmall),
            Consumer(
              builder: (context, ref, child) {
                final accounts = ref.watch(accountsProvider).activeAccounts;
                final selectedIds = ref.watch(transactionsProvider).filterAccountIds;
                if (accounts.isEmpty) return const SizedBox.shrink();

                return Wrap(
                  spacing: 8,
                  children: [
                    ChoiceChip(
                      label: const Text('All Accounts'),
                      selected: selectedIds.isEmpty,
                      showCheckmark: false,
                      onSelected: (_) {
                        ref.read(transactionsProvider.notifier).setFilterAccounts([]);
                      },
                    ),
                    ...accounts.map((acc) {
                      final isSelected = selectedIds.contains(acc.id);
                      return ChoiceChip(
                        label: Text(acc.name),
                        selected: isSelected,
                        onSelected: (_) {
                          if (acc.id != null) {
                            ref.read(transactionsProvider.notifier).toggleFilterAccount(acc.id!);
                          }
                        },
                      );
                    }),
                  ],
                );
              },
            ),
            const SizedBox(height: 16),

            if (allTags.isNotEmpty) ...[
              Text('Filter by Tag', style: text.titleSmall),
              Wrap(
                spacing: 8,
                children: allTags.map((tag) {
                  final isSelected = txState.selectedTags.contains(tag);
                  return ChoiceChip(
                    label: Text('#$tag'),
                    selected: isSelected,
                    onSelected: (selected) {
                      final updated = List<String>.from(txState.selectedTags);
                      if (selected) {
                        updated.add(tag);
                      } else {
                        updated.remove(tag);
                      }
                      ref.read(transactionsProvider.notifier).setSelectedTags(updated);
                    },
                  );
                }).toList(),
              ),
              const SizedBox(height: 16),
            ],

            Text('Filter Presets', style: text.titleSmall),
            const SizedBox(height: 4),
            if (txState.presets.isEmpty)
              Text('No saved filter presets yet.', style: text.bodySmall)
            else
              ListView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: txState.presets.length,
                itemBuilder: (context, idx) {
                  final preset = txState.presets[idx];
                  return ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(preset['name'] as String),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: 'Apply',
                          icon: Icon(Icons.check_circle_outline, color: palette.gold, size: 20),
                          onPressed: () {
                            final filters = jsonDecode(preset['filters_json'] as String) as Map<String, dynamic>;
                            ref.read(transactionsProvider.notifier).applyPreset(filters);
                            ToastNotification.show(context, 'Preset "${preset['name']}" applied.');
                            Navigator.pop(context);
                          },
                        ),
                        IconButton(tooltip: 'Delete', 
                          icon: Icon(Icons.delete_outline, color: palette.expense, size: 20),
                          onPressed: () async {
                            final confirmed = await showDialog<bool>(
                              context: context,
                              builder: (context) => AlertDialog(
                                title: const Text('Delete Filter Preset'),
                                content: Text('Are you sure you want to delete preset "${preset['name']}"?'),
                                actions: [
                                  TextButton(
                                    onPressed: () => Navigator.pop(context, false),
                                    child: const Text('Cancel'),
                                  ),
                                  ElevatedButton(
                                    style: _deleteStyle,
                                    onPressed: () => Navigator.pop(context, true),
                                    child: const Text('Delete'),
                                  ),
                                ],
                              ),
                            );
                            if (confirmed == true) {
                              await ref.read(transactionsProvider.notifier).deletePreset(preset['id'] as int);
                              if (!context.mounted) return;
                              ToastNotification.show(context, 'Preset deleted.');
                            }
                          },
                        ),
                      ],
                    ),
                  );
                },
              ),
            const SizedBox(height: 16),

            Row(
              children: [
                Expanded(
                  child: TextFormField(
                    controller: _presetNameController,
                    decoration: const InputDecoration(
                      labelText: 'Preset Name',
                      contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                ElevatedButton(
                  onPressed: () async {
                    final name = _presetNameController.text.trim();
                    if (name.isEmpty) {
                      ToastNotification.show(context, 'Please enter a name for the preset', isError: true);
                      return;
                    }
                    final saved = await ref.read(transactionsProvider.notifier).savePreset(name);
                    if (!mounted || !context.mounted) return;
                    if (saved) {
                      _presetNameController.clear();
                      ToastNotification.show(context, 'Preset "$name" saved.');
                    } else {
                      ToastNotification.show(
                          context,
                          ref.read(transactionsProvider).errorMessage ?? 'The filter could not be saved.',
                          isError: true);
                    }
                  },
                  child: const Text('Save Preset'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

