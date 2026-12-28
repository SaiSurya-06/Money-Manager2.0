import 'dart:async';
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
    final isDark = Theme.of(context).brightness == Brightness.dark;

    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: isDark ? AppColors.dialogDark : Colors.white,
        title: const Text('Bulk Change Category', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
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
                leading: Icon(Icons.category, color: color),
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
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.expense, foregroundColor: Colors.white),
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

  Widget _buildTemplatesRow(BuildContext context, String currency, bool isDark) {
    final templatesState = ref.watch(transactionTemplatesProvider);
    if (templatesState.templates.isEmpty) return const SizedBox.shrink();

    final accounts = ref.watch(accountsProvider).accounts;
    final accountMap = {for (var a in accounts) a.id: a};

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 8.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Quick-Add Templates', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: isDark ? Colors.white70 : Colors.black87)),
          const SizedBox(height: 8),
          SizedBox(
            height: 94,
            child: ListView.builder(
              scrollDirection: Axis.horizontal,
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

                final Color typeColor;
                if (tmpl.type == 'income') {
                  typeColor = const Color(0xFF43A047);
                } else if (tmpl.type == 'transfer') {
                  typeColor = Colors.blueAccent;
                } else {
                  typeColor = AppColors.expense;
                }

                return GestureDetector(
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
                            style: ElevatedButton.styleFrom(backgroundColor: AppColors.expense, foregroundColor: Colors.white),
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
                  child: Container(
                    width: 220,
                    margin: const EdgeInsets.only(right: 12),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      color: color.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: isAccountMissing || isAccountArchived
                            ? Colors.amber.withValues(alpha: 0.7)
                            : color.withValues(alpha: 0.3),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        // Row 1: Type badge & Quick Log button
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            // Flexible: with large text or a wide font the badge shrinks instead of overflowing the card.
                            Flexible(
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: typeColor.withValues(alpha: 0.15),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Text(
                                  tmpl.type.toUpperCase(),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(color: typeColor, fontSize: 10, fontWeight: FontWeight.bold),
                                ),
                              ),
                            ),
                            InkWell(
                              onTap: () async {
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
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: AppColors.expense.withValues(alpha: 0.15),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: const Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.bolt, size: 10, color: AppColors.expense),
                                    SizedBox(width: 2),
                                    Text('Quick Log', style: TextStyle(color: AppColors.expense, fontSize: 10, fontWeight: FontWeight.bold)),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                        // Row 2: Title and Amount
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Text(
                                tmpl.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
                              ),
                            ),
                            const SizedBox(width: 4),
                            Text(
                              CurrencyFormatter.format(tmpl.amount, currency),
                              style: TextStyle(color: color, fontSize: 11, fontWeight: FontWeight.bold),
                            ),
                          ],
                        ),
                        // Row 3: Category and Account Name
                        Row(
                          children: [
                            Icon(Icons.category_outlined, size: 10, color: color),
                            const SizedBox(width: 3),
                            Flexible(
                              child: Text(
                                cat['name'] as String,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 10, color: isDark ? Colors.white60 : Colors.black54),
                              ),
                            ),
                            const SizedBox(width: 4),
                            const Text('•', style: TextStyle(fontSize: 10, color: Colors.grey)),
                            const SizedBox(width: 4),
                            Icon(
                              Icons.account_balance_wallet_outlined,
                              size: 10,
                              color: isAccountMissing || isAccountArchived ? Colors.amber : Colors.grey,
                            ),
                            const SizedBox(width: 3),
                            Flexible(
                              child: Text(
                                isAccountMissing
                                    ? 'Missing Account'
                                    : (isAccountArchived ? '$accountName (Archived)' : accountName),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 10,
                                  color: isAccountMissing || isAccountArchived ? Colors.amber : (isDark ? Colors.white60 : Colors.black54),
                                  fontWeight: isAccountMissing || isAccountArchived ? FontWeight.bold : FontWeight.normal,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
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
        final isDark = Theme.of(context).brightness == Brightness.dark;
        return AlertDialog(
          backgroundColor: isDark ? AppColors.dialogDark : Colors.white,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: const Text(
            'Select Export Date Range',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _buildRangeOption(context, 'Last 1 Month', () {
                final start = now.subtract(const Duration(days: 30));
                final range = tp.DateTimeRange(start: start, end: now);
                final str = 'Last 1 Month (${DateFormat('yyyy-MM-dd').format(start)} to ${DateFormat('yyyy-MM-dd').format(now)})';
                Navigator.of(context).pop({'range': range, 'label': str, 'start': start, 'end': now});
              }),
              const SizedBox(height: 10),
              _buildRangeOption(context, 'Last 3 Months', () {
                final start = now.subtract(const Duration(days: 90));
                final range = tp.DateTimeRange(start: start, end: now);
                final str = 'Last 3 Months (${DateFormat('yyyy-MM-dd').format(start)} to ${DateFormat('yyyy-MM-dd').format(now)})';
                Navigator.of(context).pop({'range': range, 'label': str, 'start': start, 'end': now});
              }),
              const SizedBox(height: 10),
              _buildRangeOption(context, 'Custom Date Range', () async {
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
              const SizedBox(height: 10),
              _buildRangeOption(context, 'All Transactions', () {
                Navigator.of(context).pop({'range': null, 'label': 'All Transactions', 'start': null, 'end': null});
              }),
            ],
          ),
        );
      },
    );
  }

  Widget _buildRangeOption(BuildContext context, String label, VoidCallback onTap) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return SizedBox(
      width: double.infinity,
      height: 48,
      child: ElevatedButton(
        style: ElevatedButton.styleFrom(
          backgroundColor: isDark ? AppColors.insetDark : Colors.black.withValues(alpha: 0.03),
          foregroundColor: isDark ? Colors.white : Colors.black87,
          elevation: 0,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
        onPressed: onTap,
        child: Text(
          label,
          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
        ),
      ),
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
        final isDark = Theme.of(context).brightness == Brightness.dark;
        return AlertDialog(
          backgroundColor: isDark ? AppColors.dialogDark : Colors.white,
          title: const Text('Choose PDF Report Style', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                title: const Text('Classic Red'),
                leading: const Icon(Icons.palette, color: Colors.red),
                onTap: () => Navigator.pop(context, 'classic'),
              ),
              ListTile(
                title: const Text('Modern Blue'),
                leading: const Icon(Icons.palette, color: Colors.indigo),
                onTap: () => Navigator.pop(context, 'modern_blue'),
              ),
              ListTile(
                title: const Text('Minimalist Gray'),
                leading: const Icon(Icons.palette, color: Colors.grey),
                onTap: () => Navigator.pop(context, 'minimalist'),
              ),
              ListTile(
                title: const Text('Premium Gold'),
                leading: const Icon(Icons.palette, color: Colors.orange),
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
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => TransactionForm(transaction: tx),
    );
  }

  void _openTransactionFormWithTemplate(BuildContext context, TransactionTemplate tmpl, bool isAccountUnavailable) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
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
    final isDark = Theme.of(context).brightness == Brightness.dark;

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

    return Scaffold(
      appBar: _isSelectionMode
          ? AppBar(
              leading: IconButton(tooltip: 'Close', 
                icon: const Icon(Icons.close),
                onPressed: () {
                  setState(() {
                    _isSelectionMode = false;
                    _selectedTxs.clear();
                  });
                },
              ),
              title: Text('${_selectedTxs.length} Selected'),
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
              title: Row(
                children: [
                  Image.asset('assets/logo.png', height: 26, width: 26),
                  const SizedBox(width: 8),
                  const Flexible(child: Text('Ledger', overflow: TextOverflow.ellipsis)),
                ],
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
        backgroundColor: AppColors.expense,
        foregroundColor: Colors.white,
        child: const Icon(Icons.add),
      ),
      body: TweenAnimationBuilder<double>(
        tween: Tween<double>(begin: 0.0, end: 1.0),
        duration: entranceDuration(context),
        curve: Curves.easeOutQuart,
        builder: (context, value, child) {
          return Transform.translate(
            offset: Offset(0, 30 * (1 - value)),
            child: Opacity(
              opacity: value,
              child: child,
            ),
          );
        },
        child: Column(
          children: [
            // Filtered Stats Header (Bento Grid)
            if (filteredTxs.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(left: 16.0, right: 16.0, top: 12.0),
                child: Row(
                  children: [
                    // Total Count Card
                    Expanded(
                      child: GlassmorphismCard(
                        padding: const EdgeInsets.symmetric(horizontal: 10.0, vertical: 12.0),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'LOGGED',
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 10,
                                color: isDark ? Colors.white38 : Colors.black38,
                                fontWeight: FontWeight.bold,
                                letterSpacing: 1.0,
                              ),
                            ),
                            const SizedBox(height: 4),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: Text(
                                '${filteredTxs.length}',
                                style: const TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.bold,
                                  ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),

                    // Income Card
                    Expanded(
                      flex: 2,
                      child: GlassmorphismCard(
                        padding: const EdgeInsets.symmetric(horizontal: 12.0, vertical: 12.0),
                        color: (isDark ? AppColors.income : AppColors.incomeLight).withValues(alpha: 0.08),
                        borderColor: (isDark ? AppColors.income : AppColors.incomeLight).withValues(alpha: 0.2),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'FILTERED INFLOW',
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 10,
                                color: isDark ? Colors.white38 : Colors.black38,
                                fontWeight: FontWeight.bold,
                                letterSpacing: 0.5,
                              ),
                            ),
                            const SizedBox(height: 4),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: Text(
                                '+${CurrencyFormatter.format(totalIncome, currency)}',
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.bold,
                                  color: isDark ? AppColors.income : AppColors.incomeLight,
                                  ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),

                    // Expense Card
                    Expanded(
                      flex: 2,
                      child: GlassmorphismCard(
                        padding: const EdgeInsets.symmetric(horizontal: 12.0, vertical: 12.0),
                        color: isDark 
                            ? AppColors.expense.withValues(alpha: 0.06) 
                            : AppColors.expense.withValues(alpha: 0.04),
                        borderColor: AppColors.expense.withValues(alpha: 0.15),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'FILTERED OUTFLOW',
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 10,
                                color: isDark ? Colors.white38 : Colors.black38,
                                fontWeight: FontWeight.bold,
                                letterSpacing: 0.5,
                              ),
                            ),
                            const SizedBox(height: 4),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: Text(
                                '-${CurrencyFormatter.format(totalExpense, currency)}',
                                style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.bold,
                                  color: AppColors.expense,
                                  ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            // Quick-Add Templates Row
            _buildTemplatesRow(context, currency, isDark),

            // Search & Filter Header
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 8.0),
              child: Column(
                children: [
                  // Search Bar
                  TextField(
                    controller: _searchController,
                    decoration: InputDecoration(
                      hintText: 'Search title or note...',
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
                  
                  const SizedBox(height: 12),
                  
                  // Horizontal Filter Chips Row
                  SizedBox(
                    height: 38,
                    child: Row(
                      children: [
                        Expanded(
                          child: ListView(
                            scrollDirection: Axis.horizontal,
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
                                const SizedBox(width: 12),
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
                        const SizedBox(width: 8),
                        // Advanced filters trigger button
                        IconButton(
                          style: IconButton.styleFrom(
                            backgroundColor: isDark ? Colors.white.withValues(alpha: 0.04) : Colors.black.withValues(alpha: 0.03),
                          ),
                          onPressed: () {
                            showModalBottomSheet<void>(
                              context: context,
                              isScrollControlled: true,
                              backgroundColor: Colors.transparent,
                              builder: (context) => const AdvancedFiltersSheet(),
                            );
                          },
                          icon: const Icon(Icons.tune, size: 18),
                          tooltip: 'Advanced Filters',
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            
            const Divider(height: 1, thickness: 0.5),

            // Ledger List
            Expanded(
              child: txState.isLoading && txState.transactions.isEmpty
                  ? const Center(child: CircularProgressIndicator(color: AppColors.expense))
                  : txState.loadFailed && txState.transactions.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Icon(Icons.error_outline, size: 56, color: AppColors.expense),
                          const SizedBox(height: 12),
                          const Text(
                            'Could not load your transactions.',
                            style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                          ),
                          const SizedBox(height: 12),
                          OutlinedButton.icon(
                            onPressed: () => ref.read(transactionsProvider.notifier).loadTransactions(postDue: true),
                            icon: const Icon(Icons.refresh),
                            label: const Text('Retry'),
                          ),
                        ],
                      ),
                    )
                  : filteredTxs.isEmpty
                      ? Center(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                Icons.receipt_long_outlined,
                                size: 64,
                                color: isDark ? Colors.white30 : Colors.black26,
                              ),
                              const SizedBox(height: 16),
                              const Text(
                                'No transactions found.',
                                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                              ),
                            ],
                          ),
                        )
                      : ListView.builder(
                          key: const PageStorageKey('ledger-list'),
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                          itemCount: filteredTxs.length + (upcomingTxs.isEmpty ? 0 : upcomingTxs.length + 1),
                          itemBuilder: (context, index) {
                            if (index == filteredTxs.length) {
                              return const Padding(
                                padding: EdgeInsets.fromLTRB(4, 12, 4, 10),
                                child: Text('UPCOMING (not counted in totals)',
                                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, letterSpacing: 1.0)),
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
                                    final isDark = Theme.of(context).brightness == Brightness.dark;
                                    return AlertDialog(
                                      backgroundColor: isDark ? AppColors.dialogDark : Colors.white,
                                      title: const Text('Delete Transaction', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                                      content: Text('Are you sure you want to delete "${tx.title}"? This will modify your account balance.'),
                                      actions: [
                                        TextButton(
                                          onPressed: () => Navigator.pop(context, false),
                                          child: const Text('Cancel'),
                                        ),
                                        ElevatedButton(
                                          style: ElevatedButton.styleFrom(
                                            backgroundColor: AppColors.expense,
                                            foregroundColor: Colors.white,
                                          ),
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
                                    backgroundColor: Colors.redAccent,
                                  ));
                                }
                                if (success) {
                                  messenger.clearSnackBars();
                                  messenger.showSnackBar(
                                    SnackBar(
                                      content: Text('Deleted "${tx.title}"'),
                                      backgroundColor: isDark ? AppColors.dialogDark : Colors.white,
                                      behavior: SnackBarBehavior.floating,
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(12),
                                        side: BorderSide(
                                          color: isDark ? Colors.white.withValues(alpha: 0.08) : Colors.black.withValues(alpha: 0.05),
                                        ),
                                      ),
                                      action: SnackBarAction(
                                        label: 'Undo',
                                        textColor: AppColors.expense,
                                        onPressed: () async {
                                          final restored = await notifier.restoreTransaction(tx);
                                          if (!restored) {
                                            messenger.showSnackBar(SnackBar(
                                              content: Text((mounted ? ref.read(transactionsProvider).errorMessage : null) ??
                                                  'Undo failed. "${tx.title}" was not restored.'),
                                              backgroundColor: Colors.redAccent,
                                            ));
                                          }
                                        },
                                      ),
                                    ),
                                  );
                                }
                              },
                            );
                            
                            return Padding(
                              padding: const EdgeInsets.only(bottom: 10.0),
                              child: _isSelectionMode && !(tx.id != null && tx.id! < 0)
                                  ? Row(
                                      children: [
                                        Checkbox(
                                          value: isSelected,
                                          activeColor: AppColors.expense,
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
                                        Expanded(child: listItem),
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
    );
  }

  Widget _buildFilterChip({
    required String label,
    required bool isSelected,
    required ValueChanged<bool> onSelected,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    
    return FilterChip(
      label: Text(label),
      selected: isSelected,
      onSelected: onSelected,
      checkmarkColor: Colors.white,
      selectedColor: AppColors.expense,
      labelStyle: TextStyle(
        color: isSelected 
            ? Colors.white 
            : (isDark ? Colors.white70 : Colors.black87),
        fontSize: 12,
        fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
        ),
      backgroundColor: isDark ? AppColors.dialogDark : Colors.black.withValues(alpha: 0.02),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(
          color: isSelected 
              ? AppColors.expense 
              : (isDark ? Colors.white.withValues(alpha: 0.04) : Colors.black.withValues(alpha: 0.04)),
        ),
      ),
    );
  }

  void _showMultiAccountFilterModal(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: isDark ? AppColors.insetDark : Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (context) {
        return Consumer(
          builder: (context, ref, child) {
            final txState = ref.watch(transactionsProvider);
            final accounts = ref.watch(accountsProvider).activeAccounts;
            final selectedIds = txState.filterAccountIds;
            final isAllSelected = selectedIds.isEmpty;

            return Container(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'Filter by Accounts',
                        style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                      ),
                      TextButton(
                        onPressed: () {
                          ref.read(transactionsProvider.notifier).setFilterAccounts([]);
                        },
                        child: const Text('Reset All', style: TextStyle(color: AppColors.expense)),
                      ),
                    ],
                  ),
                  const Divider(),
                  ListTile(
                    leading: Icon(
                      isAllSelected ? Icons.check_circle : Icons.radio_button_unchecked,
                      color: isAllSelected ? AppColors.expense : Colors.grey,
                    ),
                    title: const Text('All Accounts', style: TextStyle(fontWeight: FontWeight.bold)),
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
                          activeColor: AppColors.expense,
                          secondary: CircleAvatar(
                            radius: 14,
                            backgroundColor: color.withValues(alpha: 0.2),
                            child: Icon(Icons.account_balance_wallet, size: 14, color: color),
                          ),
                          title: Text(acc.name, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500)),
                          subtitle: Text(acc.type, style: const TextStyle(fontSize: 11, color: Colors.grey)),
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
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.expense,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                      ),
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Apply Filter', style: TextStyle(fontWeight: FontWeight.bold)),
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
    final isDark = Theme.of(context).brightness == Brightness.dark;
    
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

    return InkWell(
      onTap: () => _showMultiAccountFilterModal(context),
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: isSelected 
              ? AppColors.expense 
              : (isDark ? AppColors.dialogDark : Colors.black.withValues(alpha: 0.02)),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: isSelected 
                ? AppColors.expense 
                : (isDark ? Colors.white.withValues(alpha: 0.04) : Colors.black.withValues(alpha: 0.04)),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.account_balance_wallet_outlined,
              size: 14,
              color: isSelected ? Colors.white : Colors.grey,
            ),
            const SizedBox(width: 6),
            Text(
              labelText,
              style: TextStyle(
                color: isSelected ? Colors.white : (isDark ? Colors.white70 : Colors.black87),
                fontSize: 12,
                fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                ),
            ),
            const SizedBox(width: 4),
            Icon(
              Icons.arrow_drop_down,
              size: 14,
              color: isSelected ? Colors.white : Colors.grey,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCategorySelectorChip(List<Category> categories) {
    final txState = ref.watch(transactionsProvider);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    // A filter on a category that no longer exists is shown as no filter while it is cleared.
    final selectedParent = categories.where((c) => c.id == txState.filterCategoryId).firstOrNull;
    final hasParent = selectedParent != null;
    final hasSub = hasParent && categories.any((c) => c.id == txState.filterSubcategoryId);

    String label = 'All Categories';
    Color chipColor = isDark ? AppColors.dialogDark : Colors.black.withValues(alpha: 0.02);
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
      chipColor = _categoryColor(parent.color, AppColors.expense).withValues(alpha: 0.15);
    }

    return GestureDetector(
      onTap: () => _showCategoryFilterSheet(context, categories),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: isSelected ? chipColor : (isDark ? AppColors.dialogDark : Colors.black.withValues(alpha: 0.02)),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: isSelected
                ? _categoryColor(selectedParent?.color, AppColors.expense).withValues(alpha: 0.5)
                : (isDark ? Colors.white.withValues(alpha: 0.04) : Colors.black.withValues(alpha: 0.04)),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (selectedParent != null) ...[
              Icon(
                CategoryIconHelper.getIcon(selectedParent.icon),
                size: 13,
                color: isDark ? Colors.white : Colors.black87,
              ),
              const SizedBox(width: 6),
            ],
            Text(
              label,
              style: TextStyle(
                color: isSelected ? (isDark ? Colors.white : Colors.black87) : (isDark ? Colors.white70 : Colors.black87),
                fontSize: 12,
                fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                ),
            ),
            const SizedBox(width: 4),
            Icon(
              Icons.arrow_drop_down,
              size: 14,
              color: isSelected ? (isDark ? Colors.white70 : Colors.black54) : Colors.grey,
            ),
          ],
        ),
      ),
    );
  }

  void _showCategoryFilterSheet(BuildContext context, List<Category> categories) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final parentCategories = categories.where((c) => c.parentId == null).toList();

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) {
        return Consumer(
          builder: (context, ref, child) {
            final txState = ref.watch(transactionsProvider);
            return Container(
              decoration: BoxDecoration(
                color: isDark ? AppColors.dialogDark : Colors.white,
                borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
              ),
              padding: const EdgeInsets.only(top: 16, left: 16, right: 16, bottom: 24),
              constraints: BoxConstraints(
                maxHeight: MediaQuery.of(context).size.height * 0.75,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: Colors.grey.withValues(alpha: 0.3),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'Filter by Category',
                        style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                      ),
                      TextButton(
                        onPressed: () {
                          ref.read(transactionsProvider.notifier).setFilterCategory(null);
                          Navigator.pop(context);
                        },
                        child: const Text('Clear Filter', style: TextStyle(color: AppColors.expense, fontSize: 13)),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: ListView.builder(
                      itemCount: parentCategories.length,
                      itemBuilder: (context, index) {
                        final parent = parentCategories[index];
                        final sublist = categories.where((c) => c.parentId == parent.id).toList();
                        final isParentSelected = txState.filterCategoryId == parent.id && txState.filterSubcategoryId == null;

                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            ListTile(
                              contentPadding: EdgeInsets.zero,
                              leading: Container(
                                width: 36,
                                height: 36,
                                decoration: BoxDecoration(
                                  color: _categoryColor(parent.color, Colors.grey).withValues(alpha: 0.1),
                                  shape: BoxShape.circle,
                                ),
                                child: Icon(
                                  CategoryIconHelper.getIcon(parent.icon),
                                  color: _categoryColor(parent.color, Colors.grey),
                                  size: 18,
                                ),
                              ),
                              title: Text(
                                parent.name,
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: txState.filterCategoryId == parent.id ? FontWeight.bold : FontWeight.normal,
                                  ),
                              ),
                              trailing: isParentSelected
                                  ? const Icon(Icons.check_circle, color: AppColors.expense, size: 20)
                                  : null,
                              onTap: () {
                                ref.read(transactionsProvider.notifier).setFilterCategory(parent.id);
                                Navigator.pop(context);
                              },
                            ),
                            if (sublist.isNotEmpty) ...[
                              Padding(
                                padding: const EdgeInsets.only(left: 48, bottom: 8),
                                child: Wrap(
                                  spacing: 8,
                                  runSpacing: 4,
                                  children: sublist.map((sub) {
                                    final isSubSelected = txState.filterSubcategoryId == sub.id;
                                    return ChoiceChip(
                                      label: Text(sub.name, style: const TextStyle(fontSize: 11)),
                                      selected: isSubSelected,
                                      labelStyle: TextStyle(
                                        color: isSubSelected ? Colors.white : (isDark ? Colors.white70 : Colors.black87),
                                        fontWeight: isSubSelected ? FontWeight.bold : FontWeight.normal,
                                      ),
                                      selectedColor: AppColors.expense,
                                      backgroundColor: isDark ? AppColors.insetDark : Colors.black.withValues(alpha: 0.02),
                                      checkmarkColor: Colors.white,
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(8),
                                        side: BorderSide(
                                          color: isSubSelected
                                              ? AppColors.expense
                                              : (isDark ? Colors.white.withValues(alpha: 0.05) : Colors.black.withValues(alpha: 0.05)),
                                        ),
                                      ),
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
                            const Divider(height: 1),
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
    final isDark = Theme.of(context).brightness == Brightness.dark;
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

    return Theme(
      data: Theme.of(context).copyWith(canvasColor: isDark ? AppColors.insetDark : Colors.white),
      child: PopupMenuButton<String>(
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
              child: Text('All-Time', style: TextStyle(fontSize: 13)),
            ),
            PopupMenuItem<String>(
              value: 'this_month',
              child: Text('This Month', style: TextStyle(fontSize: 13)),
            ),
            PopupMenuItem<String>(
              value: '7_days',
              child: Text('Last 7 Days', style: TextStyle(fontSize: 13)),
            ),
            PopupMenuItem<String>(
              value: '30_days',
              child: Text('Last 30 Days', style: TextStyle(fontSize: 13)),
            ),
            PopupMenuItem<String>(
              value: 'select_month',
              child: Text('Select Month...', style: TextStyle(fontSize: 13)),
            ),
            PopupMenuDivider(),
            PopupMenuItem<String>(
              value: 'custom',
              child: Text('Custom Range...', style: TextStyle(fontSize: 13)),
            ),
          ];
        },
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: isSelected
                ? AppColors.expense
                : (isDark ? AppColors.dialogDark : Colors.black.withValues(alpha: 0.02)),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: isSelected
                  ? AppColors.expense
                  : (isDark ? Colors.white.withValues(alpha: 0.04) : Colors.black.withValues(alpha: 0.04)),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.calendar_today_outlined,
                size: 11,
                color: isSelected ? Colors.white : Colors.grey,
              ),
              const SizedBox(width: 6),
              Text(
                dateLabel,
                style: TextStyle(
                  color: isSelected ? Colors.white : (isDark ? Colors.white70 : Colors.black87),
                  fontSize: 12,
                  fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                  ),
              ),
              const SizedBox(width: 4),
              Icon(
                Icons.arrow_drop_down,
                size: 14,
                color: isSelected ? Colors.white : Colors.grey,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<tp.DateTimeRange?> _showMonthYearPickerDialog(BuildContext context) async {
    final now = DateTime.now();
    int selectedYear = now.year;
    int selectedMonth = now.month;
    final isDark = Theme.of(context).brightness == Brightness.dark;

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
              backgroundColor: isDark ? AppColors.dialogDark : Colors.white,
              title: const Text('Select Month', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      IconButton(tooltip: 'Previous', 
                        icon: const Icon(Icons.chevron_left),
                        onPressed: () {
                          setDialogState(() {
                            selectedYear--;
                          });
                        },
                      ),
                      Text(
                        '$selectedYear',
                        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                      ),
                      IconButton(tooltip: 'Next', 
                        icon: const Icon(Icons.chevron_right),
                        onPressed: () {
                          setDialogState(() {
                            selectedYear++;
                          });
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  GridView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 3,
                      mainAxisSpacing: 8,
                      crossAxisSpacing: 8,
                      childAspectRatio: 1.5,
                    ),
                    itemCount: 12,
                    itemBuilder: (context, index) {
                      final monthNum = index + 1;
                      final isSelected = selectedMonth == monthNum;
                      return GestureDetector(
                        onTap: () {
                          setDialogState(() {
                            selectedMonth = monthNum;
                          });
                        },
                        child: Container(
                          decoration: BoxDecoration(
                            color: isSelected ? AppColors.expense : (isDark ? Colors.white.withValues(alpha: 0.05) : Colors.black.withValues(alpha: 0.02)),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: isSelected ? AppColors.expense : Colors.transparent,
                            ),
                          ),
                          alignment: Alignment.center,
                          child: Text(
                            months[index],
                            style: TextStyle(
                              color: isSelected ? Colors.white : (isDark ? Colors.white70 : Colors.black87),
                              fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                              fontSize: 13,
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Cancel', style: TextStyle(color: Colors.grey)),
                ),
                TextButton(
                  onPressed: () {
                    final start = DateTime(selectedYear, selectedMonth, 1);
                    final end = DateTime(selectedYear, selectedMonth + 1, 0, 23, 59, 59);
                    Navigator.pop(context, tp.DateTimeRange(start: start, end: end));
                  },
                  child: const Text('Select', style: TextStyle(color: AppColors.expense, fontWeight: FontWeight.bold)),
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
    final isDark = Theme.of(context).brightness == Brightness.dark;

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

    return Container(
      decoration: BoxDecoration(
        color: isDark ? AppColors.insetDark : Colors.white,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
      ),
      padding: EdgeInsets.only(
        left: 24,
        right: 24,
        top: 24,
        bottom: MediaQuery.of(context).viewInsets.bottom + 24,
      ),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.grey.withValues(alpha: 0.3),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 16),
            const Text(
              'Advanced Filters',
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 20),

            const Text('Amount Range', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(CurrencyFormatter.format(currentMin, currency), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                Text(CurrencyFormatter.format(currentMax, currency), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
              ],
            ),
            RangeSlider(
              values: RangeValues(currentMin, currentMax),
              min: 0.0,
              max: maxTransactionAmount,
              divisions: maxTransactionAmount > 0 ? maxTransactionAmount.round().clamp(1, 100) : 1,
              activeColor: AppColors.expense,
              inactiveColor: Colors.grey.withValues(alpha: 0.3),
              labels: RangeLabels(
                CurrencyFormatter.format(currentMin, currency),
                CurrencyFormatter.format(currentMax, currency),
              ),
              onChanged: (RangeValues values) {
                ref.read(transactionsProvider.notifier).setMinAmount(values.start == 0.0 ? null : values.start);
                ref.read(transactionsProvider.notifier).setMaxAmount(values.end == maxTransactionAmount ? null : values.end);
              },
            ),
            const SizedBox(height: 20),

            const Text('Filter by Account', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
            const SizedBox(height: 8),
            Consumer(
              builder: (context, ref, child) {
                final accounts = ref.watch(accountsProvider).activeAccounts;
                final selectedIds = ref.watch(transactionsProvider).filterAccountIds;
                if (accounts.isEmpty) return const SizedBox.shrink();

                return Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    FilterChip(
                      label: const Text('All Accounts'),
                      selected: selectedIds.isEmpty,
                      checkmarkColor: Colors.white,
                      selectedColor: AppColors.expense,
                      labelStyle: TextStyle(
                        color: selectedIds.isEmpty ? Colors.white : (isDark ? Colors.white70 : Colors.black87),
                        fontSize: 11,
                        fontWeight: selectedIds.isEmpty ? FontWeight.bold : FontWeight.normal,
                      ),
                      onSelected: (_) {
                        ref.read(transactionsProvider.notifier).setFilterAccounts([]);
                      },
                    ),
                    ...accounts.map((acc) {
                      final isSelected = selectedIds.contains(acc.id);
                      return FilterChip(
                        label: Text(acc.name),
                        selected: isSelected,
                        checkmarkColor: Colors.white,
                        selectedColor: AppColors.expense,
                        labelStyle: TextStyle(
                          color: isSelected ? Colors.white : (isDark ? Colors.white70 : Colors.black87),
                          fontSize: 11,
                          fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                        ),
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
            const SizedBox(height: 20),

            if (allTags.isNotEmpty) ...[
              const Text('Filter by Tag', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: allTags.map((tag) {
                  final isSelected = txState.selectedTags.contains(tag);
                  return FilterChip(
                    label: Text('#$tag'),
                    selected: isSelected,
                    checkmarkColor: Colors.white,
                    selectedColor: AppColors.expense,
                    labelStyle: TextStyle(color: isSelected ? Colors.white : (isDark ? Colors.white70 : Colors.black87), fontSize: 11),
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
              const SizedBox(height: 20),
            ],

            const Text('Filter Presets', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
            const SizedBox(height: 8),
            if (txState.presets.isEmpty)
              const Text('No saved filter presets yet.', style: TextStyle(fontSize: 12, color: Colors.grey))
            else
              ListView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: txState.presets.length,
                itemBuilder: (context, idx) {
                  final preset = txState.presets[idx];
                  return ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(preset['name'] as String, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          icon: const Icon(Icons.check_circle_outline, color: Colors.green, size: 20),
                          onPressed: () {
                            final filters = jsonDecode(preset['filters_json'] as String) as Map<String, dynamic>;
                            ref.read(transactionsProvider.notifier).applyPreset(filters);
                            ToastNotification.show(context, 'Preset "${preset['name']}" applied.');
                            Navigator.pop(context);
                          },
                        ),
                        IconButton(tooltip: 'Delete', 
                          icon: const Icon(Icons.delete_outline, color: Colors.red, size: 20),
                          onPressed: () async {
                            final confirmed = await showDialog<bool>(
                              context: context,
                              builder: (context) => AlertDialog(
                                backgroundColor: Theme.of(context).brightness == Brightness.dark ? AppColors.dialogDark : Colors.white,
                                title: const Text('Delete Filter Preset', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                                content: Text('Are you sure you want to delete preset "${preset['name']}"?'),
                                actions: [
                                  TextButton(
                                    onPressed: () => Navigator.pop(context, false),
                                    child: const Text('Cancel'),
                                  ),
                                  ElevatedButton(
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: AppColors.expense,
                                      foregroundColor: Colors.white,
                                    ),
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
                      contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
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
            const SizedBox(height: 16),
          ],
        ),
      ),
    );
  }
}

