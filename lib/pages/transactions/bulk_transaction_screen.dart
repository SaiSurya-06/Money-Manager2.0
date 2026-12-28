import '../../core/utils/currency_formatter.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../models/transaction.dart';
import '../../models/category.dart';
import '../../models/account.dart';
import '../../providers/transactions_provider.dart';
import '../../providers/accounts_provider.dart';
import '../../providers/categories_provider.dart';
import '../../widgets/common/empty_state.dart';
import '../../widgets/common/glassmorphism_card.dart';
import '../../widgets/common/page_hero.dart';
import '../../widgets/common/segment_track.dart';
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
      return const Center(child: CircularProgressIndicator());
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
      return const Center(child: CircularProgressIndicator());
    }
    return EmptyState(
      message,
      icon: Icons.receipt_long_outlined,
      action: !_setupDone
          ? OutlinedButton.icon(
              onPressed: _retryLoad,
              icon: const Icon(Icons.refresh, size: 20),
              label: const Text('Retry'),
            )
          : null,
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

    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        flexibleSpace: const GlassBar(),
        leading: IconButton(
          tooltip: 'Back',
          icon: const Icon(Icons.arrow_back),
          onPressed: () => Navigator.pop(context),
        ),
        title: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(widget.mode == BulkMode.add ? 'Bulk Add Transactions' : 'Bulk Edit Transactions'),
        ),
        actions: [
          Center(
            child: ElevatedButton(
              style: ElevatedButton.styleFrom(
                minimumSize: const Size(0, 40),
                padding: const EdgeInsets.symmetric(horizontal: 16),
              ),
              onPressed: _saveAll,
              child: const Text('Save All'),
            ),
          ),
          const SizedBox(width: 16),
        ],
      ),
      body: Stack(
        children: [
          // The first row starts at once, so the light has no figure of its own here: the glass lies on it.
          const PageHero(child: SizedBox(height: 120)),
          SafeArea(
            child: Column(
              children: [
                Expanded(
                  child: _rows.isEmpty
                      ? _emptyBody(accountState, categoryState)
                      : ListView.builder(
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                          itemCount: _rows.length,
                          itemBuilder: (context, index) {
                            final row = _rows[index];
                            return _buildRowCard(index, row, accounts, categories);
                          },
                        ),
                ),
                if (widget.mode == BulkMode.add && activeAccounts.isNotEmpty && categories.isNotEmpty)
                  Container(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                    decoration: BoxDecoration(border: Border(top: BorderSide(color: AppPalette.of(context).line))),
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                      onPressed: () => setState(() => _addNewRow(activeAccounts.first.id!, _defaultExpenseCategory(categories))),
                      icon: const Icon(Icons.add, size: 20),
                      label: const Text('Add Another Transaction Row'),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRowCard(
    int index,
    _EditableTxRow row,
    List<Account> accounts,
    List<Category> categories,
  ) {
    final text = Theme.of(context).textTheme;
    final palette = AppPalette.of(context);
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
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: GlassmorphismCard(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Header index & Delete
            SizedBox(
              height: 48,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('Transaction #${index + 1}', style: text.titleSmall),
                  if (widget.mode == BulkMode.add)
                    IconButton(
                      tooltip: 'Remove',
                      icon: Icon(Icons.remove_circle_outline, color: palette.expense, size: 20),
                      onPressed: () {
                        setState(() {
                          final removed = _rows.removeAt(index);
                          removed.dispose();
                        });
                      },
                    ),
                ],
              ),
            ),

            // 1. Type selector
            SegmentTrack([
              _typeSegment(row, 'expense', 'Expense', palette.expense),
              _typeSegment(row, 'income', 'Income', palette.income),
              _typeSegment(row, 'transfer', 'Transfer', null),
            ]),
            const SizedBox(height: 16),

            // 2. Date Chip Picker
            Semantics(
              button: true,
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () => _selectDate(context, row),
                child: InputDecorator(
                  decoration: const InputDecoration(prefixIcon: Icon(Icons.calendar_today_outlined)),
                  child: Text(DateFormat('EEE, MMM d, yyyy').format(row.date), style: text.bodyLarge),
                ),
              ),
            ),
            const SizedBox(height: 16),

            // 3. Title & Amount
            TextField(
              controller: row.titleController,
              decoration: const InputDecoration(labelText: 'Title / Description'),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: row.amountController,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                labelText: 'Amount',
                prefixText: '${CurrencyFormatter.symbol} ',
              ),
              style: text.titleMedium,
            ),
            const SizedBox(height: 16),

            // 4. Source Account & Category, side by side where their names have room
            LayoutBuilder(
              builder: (context, box) {
                final sideBySide = box.maxWidth >= MediaQuery.textScalerOf(context).scale(320);
                final width = sideBySide ? (box.maxWidth - 8) / 2 : box.maxWidth;
                return Wrap(
                  spacing: 8,
                  runSpacing: 16,
                  children: [
                    SizedBox(
                      width: width,
                      child: DropdownButtonFormField<int>(
                        isExpanded: true,
                        key: ValueKey(source),
                        value: source,
                        decoration: const InputDecoration(labelText: 'Account'),
                        style: text.dropdown,
                        items: sourceChoices.map((acc) {
                          return DropdownMenuItem<int>(
                            value: acc.id,
                            enabled: !acc.isArchived,
                            child: Text(
                              acc.isArchived ? '${acc.name} (Archived)' : acc.name,
                              overflow: TextOverflow.ellipsis,
                            ),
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
                    SizedBox(
                      width: width,
                      child: DropdownButtonFormField<int>(
                        isExpanded: true,
                        value: row.categoryId,
                        decoration: const InputDecoration(labelText: 'Category'),
                        style: text.dropdown,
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
                );
              },
            ),

            // 5. Transfer Target Account (only visible if transfer)
            if (row.type == 'transfer') ...[
              const SizedBox(height: 16),
              DropdownButtonFormField<int>(
                isExpanded: true,
                key: ValueKey(destination),
                value: destination,
                decoration: const InputDecoration(labelText: 'Destination Account'),
                style: text.dropdown,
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
    );
  }

  ({String label, bool selected, VoidCallback onTap, Color? color}) _typeSegment(
    _EditableTxRow row,
    String type,
    String label,
    Color? color,
  ) {
    return (
      label: label,
      selected: row.type == type,
      color: color,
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
    );
  }
}
