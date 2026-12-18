import '../../core/utils/currency_formatter.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../models/transaction.dart';
import '../../models/category.dart';
import '../../models/account.dart';
import '../../providers/transactions_provider.dart';
import '../../providers/accounts_provider.dart';
import '../../providers/categories_provider.dart';
import '../../widgets/common/glassmorphism_card.dart';
import '../../widgets/common/toast_notification.dart';
import 'package:intl/intl.dart';
import '../../core/database/category_rules.dart';
import '../../core/finance/input_rules.dart';
import '../../theme/app_theme.dart';

enum BulkMode { add, edit }

/// Turns one bulk row into a transaction. An edit starts from the saved entry
/// and changes only what the screen edits, so tags, subcategory, budget flag,
/// recurrence end and a card payment's link survive (#3).
@visibleForTesting
Transaction bulkRowTransaction(
  Transaction? saved, {
  required int accountId,
  required int categoryId,
  required String title,
  required double amount,
  required String type,
  required DateTime date,
  required String? note,
  required String recurrence,
  required bool isPrivate,
  required int? transferToAccountId,
}) {
  if (saved == null) {
    return Transaction(
      accountId: accountId, categoryId: categoryId, title: title, amount: amount,
      type: type, date: date, note: note, recurrence: recurrence, isPrivate: isPrivate,
      transferToAccountId: type == 'transfer' ? transferToAccountId : null,
      createdAt: DateTime.now(),
    );
  }
  final keepsCardLink = type == 'expense' && saved.type == 'expense';
  // The generated "Transfer to ..." or "Credit Card Payment to ..." note names a destination that
  // only fits the entry it was written for; left on another type it would link the row to that
  // account again (an expense with a destination is a card payment).
  final destinationChanged = type == 'transfer' && transferToAccountId != saved.transferToAccountId;
  final cleanNote = type != saved.type || destinationChanged;
  final keptNote = cleanNote ? InputRules.userNote(note) : note;
  return saved.copyWith(
    accountId: accountId, categoryId: categoryId, title: title, amount: amount,
    type: type, date: date, note: keptNote == null || keptNote.isEmpty ? null : keptNote,
    recurrence: recurrence, isPrivate: isPrivate,
    // The subcategory belonged to the old category.
    subcategoryId: categoryId == saved.categoryId ? saved.subcategoryId : null,
    transferToAccountId: type == 'transfer'
        ? transferToAccountId
        : (keepsCardLink ? saved.transferToAccountId : null),
  );
}

/// An income or expense row uses a category made for its type (or for both).
@visibleForTesting
bool categoryFitsRowType(Category category, String rowType) =>
    rowType == 'transfer' ||
    category.type == 'both' ||
    category.type == 'person' ||
    category.type == rowType;

class BulkTransactionScreen extends ConsumerStatefulWidget {
  final BulkMode mode;
  final List<Transaction>? initialTransactions; // Selected transactions for edit mode

  const BulkTransactionScreen({
    super.key,
    required this.mode,
    this.initialTransactions,
  });

  @override
  ConsumerState<BulkTransactionScreen> createState() => _BulkTransactionScreenState();
}

class _EditableTxRow {
  final int? id; // Null for new, present for existing edits
  String type; // 'expense', 'income', 'transfer'
  DateTime date;
  final TextEditingController titleController;
  final TextEditingController amountController;
  int categoryId;
  int accountId;
  int? transferToAccountId;
  String note;
  String recurrence;
  bool isPrivate;

  _EditableTxRow({
    this.id,
    required this.type,
    required this.date,
    required String title,
    required double amount,
    required this.categoryId,
    required this.accountId,
    this.transferToAccountId,
    this.note = '',
    this.recurrence = 'none',
    this.isPrivate = false,
  })  : titleController = TextEditingController(text: title),
        amountController = TextEditingController(
          text: amount > 0 ? amount.toStringAsFixed(2).replaceAll(RegExp(r'\.00$'), '') : '',
        );

  void dispose() {
    titleController.dispose();
    amountController.dispose();
  }
}

class _BulkTransactionScreenState extends ConsumerState<BulkTransactionScreen> {
  final List<_EditableTxRow> _rows = [];
  bool _setupDone = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _setupInitialRows();
    });
  }

  /// Starts the rows once the accounts and categories are there. It runs again
  /// when they finish loading or after Retry.
  void _setupInitialRows() {
    if (!mounted || _setupDone) return;
    final accountState = ref.read(accountsProvider);
    final categoryState = ref.read(categoriesProvider);
    if (accountState.isLoading || categoryState.isLoading) return;
    final accounts = accountState.activeAccounts;
    final categories = categoryState.selectableCategories;

    if (categories.isEmpty || (widget.mode == BulkMode.add && accounts.isEmpty)) return;
    _setupDone = true;

    final defaultAccount = accounts.firstOrNull?.id;
    final defaultCategory = _defaultExpenseCategory(categories);

    setState(() {
      if (widget.mode == BulkMode.edit) {
        for (var tx in widget.initialTransactions ?? const <Transaction>[]) {
          _rows.add(_EditableTxRow(
            id: tx.id,
            type: tx.type,
            date: tx.date,
            title: tx.title,
            amount: tx.amount,
            categoryId: tx.categoryId,
            accountId: tx.accountId,
            transferToAccountId: tx.transferToAccountId,
            note: tx.note ?? '',
            recurrence: tx.recurrence,
            isPrivate: tx.isPrivate,
          ));
        }
      } else {
        // Start with 2 empty rows in Add Mode
        _addNewRow(defaultAccount!, defaultCategory);
        _addNewRow(defaultAccount, defaultCategory);
      }
    });
  }

  /// New rows start as expenses, so they start with a category an expense can use.
  int _defaultExpenseCategory(List<Category> categories) => categories
      .firstWhere((c) => !CategoryRules.isCardPayment(c) && categoryFitsRowType(c, 'expense'),
          orElse: () => categories.first)
      .id!;

  void _addNewRow(int defaultAccount, int defaultCategory) {
    _rows.add(_EditableTxRow(
      type: 'expense',
      date: DateTime.now(),
      title: '',
      amount: 0,
      categoryId: defaultCategory,
      accountId: defaultAccount,
    ));
  }

  @override
  void dispose() {
    for (var r in _rows) {
      r.dispose();
    }
    super.dispose();
  }

  Future<void> _selectDate(BuildContext context, _EditableTxRow row) async {
    final picked = await showDatePicker(
      context: context,
      initialDate: row.date,
      firstDate: InputRules.dateLimits(row.date).first,
      lastDate: InputRules.dateLimits(row.date).last,
    );
    if (picked != null) {
      setState(() {
        row.date = picked;
      });
    }
  }

  Future<void> _saveAll() async {
    // 1. Validation
    if (_rows.isEmpty) {
      ToastNotification.show(context, 'Please add at least one transaction row.', isError: true);
      return;
    }

    final List<Transaction> validatedList = [];
    final List<Transaction> originalListForEdit = [];

    for (int i = 0; i < _rows.length; i++) {
      final row = _rows[i];
      final title = row.titleController.text.trim();
      final amountStr = row.amountController.text.trim();
      final amountError = InputRules.amountError(amountStr);
      final amount = (InputRules.minorUnits(amountStr) ?? 0) / 100.0;

      if (title.isEmpty) {
        ToastNotification.show(context, 'Row #${i + 1}: Title cannot be empty.', isError: true);
        return;
      }
      if (amountError != null) {
        ToastNotification.show(context, 'Row #${i + 1}: $amountError.', isError: true);
        return;
      }
      final savedRow = widget.mode == BulkMode.edit
          ? widget.initialTransactions!.firstWhere((t) => t.id == row.id)
          : null;
      final categoryList = ref.read(categoriesProvider).categories;
      final isCardCategory = row.type == 'expense' &&
          categoryList.any((c) => c.id == row.categoryId && CategoryRules.isCardPayment(c));
      if (isCardCategory && savedRow?.effectiveDestinationAccountId == null) {
        ToastNotification.show(context,
            'Row #${i + 1}: A credit card payment needs a card. Use the transaction form for it.',
            isError: true);
        return;
      }
      final rowCategory = categoryList.where((c) => c.id == row.categoryId).firstOrNull;
      final categoryChanged = savedRow == null ||
          savedRow.categoryId != row.categoryId || savedRow.type != row.type;
      if (row.type != 'transfer' && categoryChanged &&
          (rowCategory == null || !categoryFitsRowType(rowCategory, row.type))) {
        ToastNotification.show(context,
            'Row #${i + 1}: Choose a ${row.type} category for this row.', isError: true);
        return;
      }
      if (row.type == 'transfer' && row.transferToAccountId == null) {
        ToastNotification.show(context, 'Row #${i + 1}: Please select destination account for transfer.', isError: true);
        return;
      }
      if (row.type == 'transfer' && row.accountId == row.transferToAccountId) {
        ToastNotification.show(context, 'Row #${i + 1}: Source and destination accounts must be different.', isError: true);
        return;
      }

      final tx = bulkRowTransaction(
        savedRow,
        accountId: row.accountId,
        categoryId: row.categoryId,
        title: title,
        amount: amount,
        type: row.type,
        date: row.date,
        note: row.note.isEmpty ? null : row.note,
        recurrence: row.recurrence,
        isPrivate: row.isPrivate,
        transferToAccountId: row.transferToAccountId,
      );

      validatedList.add(tx);

      if (widget.mode == BulkMode.edit) {
        final original = widget.initialTransactions!.firstWhere((t) => t.id == row.id);
        originalListForEdit.add(original);
      }
    }

    // 2. Execution
    bool success = false;
    if (widget.mode == BulkMode.add) {
      success = await ref.read(transactionsProvider.notifier).bulkAddTransactions(validatedList);
    } else {
      success = await ref.read(transactionsProvider.notifier).bulkUpdateTransactions(
        originalListForEdit,
        validatedList,
      );
    }

    if (mounted) {
      if (success) {
        ToastNotification.show(
          context,
          widget.mode == BulkMode.add
              ? 'Successfully added ${validatedList.length} transactions.'
              : 'Successfully updated ${validatedList.length} transactions.',
        );
        Navigator.pop(context, true); // Return true to refresh list
      } else {
        final error = ref.read(transactionsProvider).errorMessage ?? 'An error occurred';
        ToastNotification.show(context, 'Save failed: $error', isError: true);
      }
    }
  }

  Future<void> _retryLoad() async {
    await ref.read(accountsProvider.notifier).loadAccounts();
    await ref.read(categoriesProvider.notifier).loadCategories();
    _setupInitialRows();
  }

  /// What shows while there are no rows: a spinner only while loading, otherwise
  /// the reason and a way to try again.
  Widget _emptyBody(AccountsState accountState, CategoriesState categoryState) {
    if (accountState.isLoading || categoryState.isLoading) {
      return const Center(child: CircularProgressIndicator(color: Colors.blueAccent));
    }
    String? message;
    if (accountState.errorMessage != null || categoryState.errorMessage != null) {
      message = 'Could not load your accounts and categories.';
    } else if (widget.mode == BulkMode.add && accountState.activeAccounts.isEmpty) {
      message = 'Add an account before adding transactions.';
    } else if (categoryState.selectableCategories.isEmpty) {
      message = 'There are no categories to choose from.';
    } else if (_setupDone && widget.mode == BulkMode.edit) {
      message = 'There is nothing selected to edit.';
    } else if (_setupDone) {
      message = 'No rows left. Use Add Another Transaction Row.';
    }
    if (message == null) {
      return const Center(child: CircularProgressIndicator(color: Colors.blueAccent));
    }
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(message, textAlign: TextAlign.center),
            if (!_setupDone) ...[
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: _retryLoad,
                icon: const Icon(Icons.refresh),
                label: const Text('Retry'),
              ),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(accountsProvider, (_, __) => _setupInitialRows());
    ref.listen(categoriesProvider, (_, __) => _setupInitialRows());
    final accountState = ref.watch(accountsProvider);
    final categoryState = ref.watch(categoriesProvider);
    final accounts = accountState.accounts;
    final activeAccounts = accountState.activeAccounts;
    // A card payment needs a card, so new bulk rows cannot use that category (#17).
    final categories = ref.watch(categoriesProvider).selectableCategories
        .where((c) => widget.mode == BulkMode.edit || !CategoryRules.isCardPayment(c))
        .toList();
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final bg = isDark ? const Color(0xFF0F0F11) : const Color(0xFFF3F4F6);
    final cardBg = isDark ? const Color(0xFF1C1C1E) : Colors.white;
    final textColor = isDark ? Colors.white : const Color(0xFF1F2937);

    return Scaffold(
      backgroundColor: bg,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(tooltip: 'Back', 
          icon: Icon(Icons.arrow_back_ios, color: textColor),
          onPressed: () => Navigator.pop(context),
        ),
        title: Text(
          widget.mode == BulkMode.add ? 'Bulk Add Transactions' : 'Bulk Edit Transactions',
          style: TextStyle(color: textColor, fontWeight: FontWeight.bold, fontSize: 18),
        ),
        actions: [
          TextButton(
            onPressed: _saveAll,
            child: const Text(
              'Save All',
              style: TextStyle(color: AppColors.expense, fontWeight: FontWeight.bold, fontSize: 16),
            ),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: _rows.isEmpty
                  ? _emptyBody(accountState, categoryState)
                  : ListView.builder(
                      padding: const EdgeInsets.all(16.0),
                      itemCount: _rows.length,
                      itemBuilder: (context, index) {
                        final row = _rows[index];
                        return _buildRowCard(index, row, accounts, categories, cardBg, textColor, isDark);
                      },
                    ),
            ),
            if (widget.mode == BulkMode.add && activeAccounts.isNotEmpty && categories.isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 12.0),
                child: Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => setState(() => _addNewRow(activeAccounts.first.id!, _defaultExpenseCategory(categories))),
                        icon: const Icon(Icons.add, size: 18),
                        label: const Text('Add Another Transaction Row', style: TextStyle(fontWeight: FontWeight.bold)),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.blueAccent,
                          side: const BorderSide(color: Colors.blueAccent),
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildRowCard(
    int index,
    _EditableTxRow row,
    List<Account> accounts,
    List<Category> categories,
    Color cardBg,
    Color textColor,
    bool isDark,
  ) {
    final original = widget.initialTransactions?.where((tx) => tx.id == row.id).firstOrNull;
    final sourceChoices = accounts.where((account) => !account.isArchived ||
        (account.id == original?.accountId && account.id == row.accountId)).toList();
    final destinations = accounts.where((account) => account.id != row.accountId &&
        (!account.isArchived || (original?.type == 'transfer' &&
         account.id == original?.effectiveDestinationAccountId &&
         account.id == row.transferToAccountId))).toList();
    final source = sourceChoices.any((a) => a.id == row.accountId) ? row.accountId : null;
    final destination = destinations.any((a) => a.id == row.transferToAccountId)
        ? row.transferToAccountId : null;
    return Container(
      margin: const EdgeInsets.only(bottom: 16.0),
      child: GlassmorphismCard(
        child: Padding(
          padding: const EdgeInsets.all(16.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Header index & Delete
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Transaction #${index + 1}',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: textColor.withValues(alpha: 0.6)),
                  ),
                  if (widget.mode == BulkMode.add)
                    IconButton(tooltip: 'Remove', 
                      icon: const Icon(Icons.remove_circle_outline, color: Colors.redAccent, size: 20),
                      onPressed: () {
                        setState(() {
                          final removed = _rows.removeAt(index);
                          removed.dispose();
                        });
                      },
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                    ),
                ],
              ),
              const SizedBox(height: 12),

              // 1. Sliding capsule Type selector
              Container(
                height: 40,
                decoration: BoxDecoration(
                  color: isDark ? Colors.white12 : Colors.black.withValues(alpha: 0.04),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  children: [
                    _buildTypeButton(row, 'expense', 'Expense', AppColors.expense),
                    _buildTypeButton(row, 'income', 'Income', isDark ? AppColors.income : AppColors.incomeLight),
                    _buildTypeButton(row, 'transfer', 'Transfer', isDark ? AppColors.goldHighlightDk : AppColors.gold),
                  ],
                ),
              ),
              const SizedBox(height: 16),

              // 2. Date Chip Picker
              Row(
                children: [
                  const Icon(Icons.calendar_today, size: 16, color: Colors.grey),
                  const SizedBox(width: 8),
                  TextButton(
                    onPressed: () => _selectDate(context, row),
                    style: TextButton.styleFrom(
                      backgroundColor: isDark ? Colors.white10 : Colors.black.withValues(alpha: 0.03),
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                    ),
                    child: Text(
                      DateFormat('EEE, MMM d, yyyy').format(row.date),
                      style: TextStyle(color: textColor, fontSize: 13, fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),

              // 3. Title & Amount
              Row(
                children: [
                  Expanded(
                    flex: 3,
                    child: TextField(
                      controller: row.titleController,
                      decoration: InputDecoration(
                        labelText: 'Title / Description',
                        labelStyle: const TextStyle(fontSize: 12),
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(vertical: 8),
                        focusedBorder: UnderlineInputBorder(
                          borderSide: BorderSide(color: Colors.blueAccent.withValues(alpha: 0.6)),
                        ),
                      ),
                      style: TextStyle(color: textColor, fontSize: 14),
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    flex: 2,
                    child: TextField(
                      controller: row.amountController,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: InputDecoration(
                        labelText: 'Amount',
                        labelStyle: const TextStyle(fontSize: 12),
                        prefixText: '${CurrencyFormatter.symbol} ',
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(vertical: 8),
                        focusedBorder: UnderlineInputBorder(
                          borderSide: BorderSide(color: Colors.blueAccent.withValues(alpha: 0.6)),
                        ),
                      ),
                      style: TextStyle(color: textColor, fontSize: 14, fontWeight: FontWeight.bold),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),

              // 4. Source Account & Category
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<int>(
                      isExpanded: true,
                      key: ValueKey(source),
                      value: source,
                      decoration: const InputDecoration(
                        labelText: 'Account',
                        labelStyle: TextStyle(fontSize: 12),
                        isDense: true,
                        contentPadding: EdgeInsets.zero,
                      ),
                      style: TextStyle(color: textColor, fontSize: 13),
                      items: sourceChoices.map((acc) {
                        return DropdownMenuItem<int>(
                          value: acc.id,
                          enabled: !acc.isArchived,
                          child: Text(acc.isArchived ? '${acc.name} (Archived)' : acc.name, overflow: TextOverflow.ellipsis),
                        );
                      }).toList(),
                      onChanged: (val) {
                        if (val != null) {
                          setState(() {
                            row.accountId = val;
                          });
                        }
                      },
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: DropdownButtonFormField<int>(
                      isExpanded: true,
                      value: row.categoryId,
                      decoration: const InputDecoration(
                        labelText: 'Category',
                        labelStyle: TextStyle(fontSize: 12),
                        isDense: true,
                        contentPadding: EdgeInsets.zero,
                      ),
                      style: TextStyle(color: textColor, fontSize: 13),
                      // Only categories that fit the row's type; the saved one stays so it can still be shown.
                      items: ref.read(categoriesProvider).categories
                          .where((c) => c.id == row.categoryId ||
                              (categories.any((s) => s.id == c.id) && categoryFitsRowType(c, row.type)))
                          .map((cat) {
                        return DropdownMenuItem<int>(
                          value: cat.id,
                          child: Text(cat.name, overflow: TextOverflow.ellipsis),
                        );
                      }).toList(),
                      onChanged: (val) {
                        if (val != null) {
                          setState(() {
                            row.categoryId = val;
                          });
                        }
                      },
                    ),
                  ),
                ],
              ),

              // 5. Transfer Target Account (only visible if transfer)
              if (row.type == 'transfer') ...[
                const SizedBox(height: 16),
                DropdownButtonFormField<int>(
                  isExpanded: true,
                  key: ValueKey(destination),
                  value: destination,
                  decoration: const InputDecoration(
                    labelText: 'Destination Account',
                    labelStyle: TextStyle(fontSize: 12),
                    isDense: true,
                    contentPadding: EdgeInsets.zero,
                  ),
                  style: TextStyle(color: textColor, fontSize: 13),
                  items: destinations.map((acc) {
                    return DropdownMenuItem<int>(
                      value: acc.id,
                      enabled: !acc.isArchived,
                      child: Text(acc.isArchived ? '${acc.name} (Archived)' : acc.name, overflow: TextOverflow.ellipsis),
                    );
                  }).toList(),
                  onChanged: (val) {
                    setState(() {
                      row.transferToAccountId = val;
                    });
                  },
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTypeButton(
    _EditableTxRow row,
    String type,
    String label,
    Color activeColor,
  ) {
    final isSelected = row.type == type;
    return Expanded(
      child: GestureDetector(
        onTap: () {
          final changed = row.type != type;
          setState(() {
            row.type = type;
            if (type != 'transfer') {
              row.transferToAccountId = null;
              // A category made for the other type no longer applies.
              final all = ref.read(categoriesProvider).selectableCategories;
              final current = all.where((c) => c.id == row.categoryId).firstOrNull;
              if (changed && (current == null || !categoryFitsRowType(current, type))) {
                final fitting = all.where((c) => categoryFitsRowType(c, type) && !CategoryRules.isCardPayment(c));
                if (fitting.isNotEmpty) row.categoryId = fitting.first.id!;
              }
            }
          });
        },
        child: Container(
          decoration: BoxDecoration(
            color: isSelected ? activeColor : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
          ),
          alignment: Alignment.center,
          child: Text(
            label,
            style: TextStyle(
              color: isSelected ? Colors.white : Colors.grey,
              fontWeight: FontWeight.bold,
              fontSize: 12,
            ),
          ),
        ),
      ),
    );
  }
}
