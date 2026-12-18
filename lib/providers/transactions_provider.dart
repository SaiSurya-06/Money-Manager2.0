import '../core/finance/ledger_csv.dart';
import '../core/utils/currency_formatter.dart';
import 'dart:io';
import 'dart:convert';
import 'package:flutter/foundation.dart' show compute, debugPrint, listEquals, visibleForTesting;
import 'package:csv/csv.dart';
import 'package:flutter/material.dart'
    show AlertDialog, BuildContext, Navigator, SelectableText, SingleChildScrollView, Text, TextButton, showDialog;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:file_picker/file_picker.dart';
import 'package:share_plus/share_plus.dart';
import 'package:path_provider/path_provider.dart';
import '../core/database/database.dart';
import '../core/database/category_rules.dart';
import '../core/finance/ledger_rules.dart';
import '../widgets/common/toast_notification.dart';
import '../core/database/daos/transaction_dao.dart';
import '../models/transaction.dart';
import '../core/utils/excel_export_helper.dart';
import 'accounts_provider.dart';
import 'budgets_provider.dart';
import '../core/notifications/notification_service.dart';
import '../core/analytics/recurrence_engine.dart';
import '../core/utils/app_logger.dart';
import '../core/utils/date_helpers.dart';

class TransactionsState {
  final List<Transaction> transactions;
  final List<Transaction> projectedTransactions; // Includes future instances
  final bool isLoading;
  final String? errorMessage;
  /// The last attempt to read the ledger failed; the list is not really empty.
  final bool loadFailed;
  final bool sortAscending;
  
  // Filter settings
  final String? filterType; // 'income', 'expense', 'transfer'
  final List<int> filterAccountIds;
  int? get filterAccountId => filterAccountIds.length == 1 ? filterAccountIds.first : null;
  final int? filterCategoryId;
  final int? filterSubcategoryId;
  final DateTimeRange? filterDateRange;
  final String searchQuery;
  final double? minAmount;
  final double? maxAmount;
  final List<String> selectedTags;
  final List<Map<String, dynamic>> presets;

  TransactionsState({
    required this.transactions,
    required this.projectedTransactions,
    this.isLoading = false,
    this.errorMessage,
    this.loadFailed = false,
    this.sortAscending = false,
    this.filterType,
    this.filterAccountIds = const [],
    this.filterCategoryId,
    this.filterSubcategoryId,
    this.filterDateRange,
    this.searchQuery = '',
    this.minAmount,
    this.maxAmount,
    this.selectedTags = const [],
    this.presets = const [],
  });

  TransactionsState copyWith({
    List<Transaction>? transactions,
    List<Transaction>? projectedTransactions,
    bool? isLoading,
    String? errorMessage,
    bool? loadFailed,
    bool? sortAscending,
    String? filterType,
    int? filterAccountId,
    List<int>? filterAccountIds,
    int? filterCategoryId,
    int? filterSubcategoryId,
    DateTimeRange? filterDateRange,
    String? searchQuery,
    double? minAmount,
    double? maxAmount,
    List<String>? selectedTags,
    List<Map<String, dynamic>>? presets,
    bool clearType = false,
    bool clearAccount = false,
    bool clearCategory = false,
    bool clearSubcategory = false,
    bool clearDateRange = false,
    bool clearMinAmount = false,
    bool clearMaxAmount = false,
  }) {
    List<int> resolvedAccountIds;
    if (clearAccount) {
      resolvedAccountIds = const [];
    } else if (filterAccountIds != null) {
      resolvedAccountIds = filterAccountIds;
    } else if (filterAccountId != null) {
      resolvedAccountIds = [filterAccountId];
    } else {
      resolvedAccountIds = this.filterAccountIds;
    }

    return TransactionsState(
      transactions: transactions ?? this.transactions,
      projectedTransactions: projectedTransactions ?? this.projectedTransactions,
      isLoading: isLoading ?? this.isLoading,
      errorMessage: errorMessage,
      loadFailed: loadFailed ?? this.loadFailed,
      sortAscending: sortAscending ?? this.sortAscending,
      filterType: clearType ? null : (filterType ?? this.filterType),
      filterAccountIds: resolvedAccountIds,
      filterCategoryId: clearCategory ? null : (filterCategoryId ?? this.filterCategoryId),
      filterSubcategoryId: clearSubcategory ? null : (filterSubcategoryId ?? this.filterSubcategoryId),
      filterDateRange: clearDateRange ? null : (filterDateRange ?? this.filterDateRange),
      searchQuery: searchQuery ?? this.searchQuery,
      minAmount: clearMinAmount ? null : (minAmount ?? this.minAmount),
      maxAmount: clearMaxAmount ? null : (maxAmount ?? this.maxAmount),
      selectedTags: selectedTags ?? this.selectedTags,
      presets: presets ?? this.presets,
    );
  }
}

class DateTimeRange {
  final DateTime start;
  final DateTime end;
  DateTimeRange({required this.start, required this.end});
}

/// The categories and amounts spending alerts check for a new expense: each
/// split part, or the entry itself when it is not split.
@visibleForTesting
List<({int categoryId, double amount})> alertTargets(
        int categoryId, double amount, List<Map<String, dynamic>>? splits) =>
    splits == null || splits.isEmpty
        ? [(categoryId: categoryId, amount: amount)]
        : [
            for (final part in splits)
              (categoryId: part['categoryId'] as int, amount: (part['amount'] as num).toDouble()),
          ];

/// Every tag of a transaction, lower case: the stored Tags field first, then
/// #hashtags typed in the title or note.
List<String> transactionTags(Transaction tx) {
  final tags = <String>[];
  void add(String? raw) {
    final tag = raw?.trim().toLowerCase().replaceFirst(RegExp(r'^#+'), '');
    if (tag != null && tag.isNotEmpty && !tags.contains(tag)) tags.add(tag);
  }

  tx.tags.split(',').forEach(add);
  for (final match in RegExp(r'#(\w+)').allMatches('${tx.title} ${tx.note ?? ""}')) {
    add(match.group(1));
  }
  return tags;
}

class TransactionsNotifier extends StateNotifier<TransactionsState> {
  final TransactionDao _transactionDao = TransactionDao();
  final Ref _ref;

  TransactionsNotifier(this._ref)
      : super(TransactionsState(
          transactions: [],
          projectedTransactions: [],
          isLoading: true,
          selectedTags: [],
          presets: [],
        )) {
    _ref.listen(accountsProvider, (_, next) {
      if (!next.isLoading && next.errorMessage == null &&
          state.filterAccountIds.isNotEmpty) {
        setFilterAccounts(state.filterAccountIds);
      }
    });
    loadTransactions(postDue: true); // startup
    loadPresets();
  }

  /// A sentence the user can read; the technical detail goes to the log.
  String _plain(String action, Object error, [StackTrace? stack]) {
    if (error is StateError) return error.message;
    if (error is ArgumentError) return '${error.message}';
    if (error is LinkedEntryException) return error.message;
    AppLogger.w(action, error: error, tag: 'TransactionsProvider');
    return '$action. Please try again.';
  }

  Future<void> autoPostDueRecurrences() async {
    try {
      if (await _transactionDao.postDueRecurrences(DateTime.now())) {
        _ref.read(accountsProvider.notifier).loadAccounts();
      }
    } catch (e, stack) {
      // Auto-posting is a background task; surface it as a debug log
      // so production issues are diagnosable without crashing the app.
      debugPrint('[autoPostDueRecurrences] Error: $e\n$stack');
    }
  }

  int _transactionLoadGeneration = 0;

  bool _loadedOnce = false;

  /// Reloads the ledger. Due recurring entries are posted only when [postDue]
  /// is set: at startup, on a new day, and after a recurring entry changes (#92).
  Future<void> loadTransactions({bool postDue = false}) async {
    final generation = ++_transactionLoadGeneration;
    try {
      // The list shows a spinner only until it has rows; a refresh keeps them (#91).
      if (!_loadedOnce) state = state.copyWith(isLoading: true);
      if (postDue) await autoPostDueRecurrences();
      final txs = await _transactionDao.getAllTransactions();
      // The projection adds future rows only for recurring entries, and runs off the UI thread.
      final projected = txs.any((t) => t.recurrence != 'none')
          ? await compute(RecurrenceEngine.projectFutureInstances, txs)
          : txs;
      if (!mounted || generation != _transactionLoadGeneration) return;
      _loadedOnce = true;
      state = state.copyWith(
        transactions: txs,
        projectedTransactions: projected,
        isLoading: false,
        loadFailed: false,
      );
    } catch (e, stack) {
      if (!mounted || generation != _transactionLoadGeneration) return;
      state = state.copyWith(
        isLoading: false,
        loadFailed: true,
        errorMessage: _plain('Could not load your transactions', e, stack),
      );
    }
  }

  /// Internal transfers never carry an income/expense category; callers pass
  /// a placeholder and the protected Transfer category is resolved here.
  Future<int> _resolveCategoryId(String type, int categoryId) async {
    if (type != 'transfer') return categoryId;
    final db = await AppDatabase.instance.database;
    return await CategoryRules.transferCategoryIdIfSupported(db) ?? categoryId;
  }

  /// Category limit and budget alerts after an expense is saved. A split is
  /// checked part by part, because the money went to the parts' categories.
  Future<void> _checkSpendingAlerts({
    required String type,
    required DateTime date,
    required bool isBudgetIncluded,
    required List<({int categoryId, double amount})> targets,
  }) async {
    if (type != 'expense') return;
    for (final target in targets) {
      try {
        final db = await AppDatabase.instance.database;
        final catResult = await db.query(
          'category',
          columns: ['name', 'spending_limit'],
          where: 'id = ?',
          whereArgs: [target.categoryId],
        );
        if (catResult.isNotEmpty) {
          final catName = catResult.first['name'] as String;
          final limit = (catResult.first['spending_limit'] as num?)?.toDouble();
          if (limit != null && limit > 0) {
            final monthStr = date.toIso8601String().substring(0, 7);
            final spendResult = await db.rawQuery('''
              SELECT SUM(r.amount_minor) / 100.0 as total
              FROM ${LedgerRules.categoryRows} r
              WHERE ${LedgerRules.spending('r')} AND r.category_id = ? AND r.date >= ? AND r.date < ?
            ''', [target.categoryId, ...DateHelpers.monthRange(monthStr)]);
            final currentSpend = (spendResult.first['total'] as num?)?.toDouble() ?? 0.0;
            if (currentSpend >= limit) {
              await NotificationService.instance.showCategoryLimitAlert(catName, limit);
            }
          }
        }
        if (isBudgetIncluded) {
          await BudgetsNotifier.checkBudgetThreshold(
            categoryId: target.categoryId,
            txAmount: target.amount,
            txDate: date,
            txType: type,
          );
        }
      } catch (e) {
        // The entry is already saved; a failed alert must not report a failed save.
        AppLogger.w('Spending alert check error', error: e, tag: 'TransactionsProvider');
      }
    }
  }

  Future<bool> addTransaction({
    required int accountId,
    required int categoryId,
    required String title,
    required double amount,
    required String type,
    required DateTime date,
    String? note,
    required String recurrence,
    DateTime? recurrenceEndDate,
    required bool isPrivate,
    String tags = '',
    int? transferToAccountId,
    bool isBudgetIncluded = true,
  }) async {
    // ── Input validation ──────────────────────────────────────────────────
    if (title.trim().isEmpty) {
      state = state.copyWith(errorMessage: 'Transaction title cannot be empty.');
      return false;
    }
    if (amount <= 0) {
      state = state.copyWith(errorMessage: 'Transaction amount must be greater than zero.');
      return false;
    }
    if (!['income', 'expense', 'transfer'].contains(type)) {
      state = state.copyWith(errorMessage: 'Invalid transaction type: $type.');
      return false;
    }
    // ─────────────────────────────────────────────────────────────────────
    try {
      categoryId = await _resolveCategoryId(type, categoryId);
      final isDuplicate = await checkForDuplicate(accountId, categoryId, title.trim(), amount, type);
      if (isDuplicate) {
        await NotificationService.instance.showDuplicateAlert(title.trim(), amount);
      }

      final tx = Transaction(
        accountId: accountId,
        categoryId: categoryId,
        title: title.trim(),
        amount: amount,
        type: type,
        date: date,
        note: note,
        recurrence: recurrence,
        recurrenceEndDate: recurrenceEndDate,
        isPrivate: isPrivate,
        tags: tags,
        transferToAccountId: transferToAccountId,
        createdAt: DateTime.now(),
        isBudgetIncluded: isBudgetIncluded,
      );

      await _transactionDao.insertTransaction(tx);
      await loadTransactions(postDue: recurrence != 'none');

      await _checkSpendingAlerts(
        type: type,
        date: date,
        isBudgetIncluded: isBudgetIncluded,
        targets: alertTargets(categoryId, amount, null),
      );

      // Refresh accounts provider as balances changed!
      _ref.read(accountsProvider.notifier).loadAccounts();
      return true;
    } catch (e) {
      state = state.copyWith(errorMessage: _plain('Could not add the transaction', e));
      return false;
    }
  }

  Future<int?> addTransactionAndReturnId({
    required int accountId,
    required int categoryId,
    required String title,
    required double amount,
    required String type,
    required DateTime date,
    String? note,
    required String recurrence,
    DateTime? recurrenceEndDate,
    required bool isPrivate,
    String tags = '',
    int? transferToAccountId,
    int? subcategoryId,
    bool isBudgetIncluded = true,
    List<Map<String, dynamic>>? splits,
  }) async {
    if (title.trim().isEmpty) {
      state = state.copyWith(errorMessage: 'Transaction title cannot be empty.');
      return null;
    }
    if (amount <= 0) {
      state = state.copyWith(errorMessage: 'Transaction amount must be greater than zero.');
      return null;
    }
    if (!['income', 'expense', 'transfer'].contains(type)) {
      state = state.copyWith(errorMessage: 'Invalid transaction type: $type.');
      return null;
    }
    try {
      categoryId = await _resolveCategoryId(type, categoryId);
      final isDuplicate = await checkForDuplicate(accountId, categoryId, title.trim(), amount, type);
      if (isDuplicate) {
        await NotificationService.instance.showDuplicateAlert(title.trim(), amount);
      }

      final tx = Transaction(
        accountId: accountId,
        categoryId: categoryId,
        title: title.trim(),
        amount: amount,
        type: type,
        date: date,
        note: note,
        recurrence: recurrence,
        recurrenceEndDate: recurrenceEndDate,
        isPrivate: isPrivate,
        tags: tags,
        transferToAccountId: transferToAccountId,
        createdAt: DateTime.now(),
        subcategoryId: subcategoryId,
        isBudgetIncluded: isBudgetIncluded,
      );

      final id = await _transactionDao.insertTransaction(tx, splits: splits);
      await loadTransactions(postDue: recurrence != 'none');

      await _checkSpendingAlerts(
        type: type,
        date: date,
        isBudgetIncluded: isBudgetIncluded,
        targets: alertTargets(categoryId, amount, splits),
      );

      _ref.read(accountsProvider.notifier).loadAccounts();
      return id;
    } catch (e) {
      state = state.copyWith(errorMessage: _plain('Could not add the transaction', e));
      return null;
    }
  }

  Future<List<Transaction>> getSplitsForParent(int parentId) async {
    try {
      final db = await AppDatabase.instance.database;
      final result = await db.query(
        'transaction_log',
        where: 'parent_id = ?',
        whereArgs: [parentId],
        orderBy: 'id ASC',
      );
      return result.map<Transaction>((json) => Transaction.fromMap(json)).toList();
    } catch (_) {
      return [];
    }
  }

  Future<bool> checkForDuplicate(int accountId, int categoryId, String title, double amount, String type) async {
    try {
      final db = await AppDatabase.instance.database;
      final tenMinutesAgo = DateTime.now().subtract(const Duration(minutes: NotificationService.duplicateCheckWindowMinutes)).toIso8601String();
      
      final results = await db.rawQuery('''
        SELECT * FROM transaction_log
        WHERE account_id = ? AND category_id = ? AND amount = ? AND type = ? AND created_at >= ?
      ''', [accountId, categoryId, amount, type, tenMinutesAgo]);
      
      for (var row in results) {
        final existingTitle = row['title'] as String;
        if (existingTitle.toLowerCase().trim() == title.toLowerCase().trim()) {
          return true;
        }
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> bulkDeleteTransactions(List<Transaction> txs) async {
    try {
      final List<Transaction> allChildren = [];
      for (var tx in txs) {
        if (tx.id != null) {
          final children = await getSplitsForParent(tx.id!);
          allChildren.addAll(children);
        }
      }

      await _transactionDao.bulkDeleteTransactions(txs);
      await loadTransactions();
      _ref.read(accountsProvider.notifier).loadAccounts();
      return true;
    } catch (e) {
      state = state.copyWith(errorMessage: _plain('Could not delete the selected transactions', e));
      return false;
    }
  }

  Future<bool> bulkEditCategory(List<Transaction> txs, int categoryId) async {
    try {
      await _transactionDao.bulkChangeCategory(txs, categoryId);
      await loadTransactions();
      return true;
    } catch (e) {
      state = state.copyWith(errorMessage: _plain('Could not change the category', e));
      return false;
    }
  }

  Future<bool> updateTransaction(Transaction newTx, Transaction oldTx,
      {List<Map<String, dynamic>>? splits}) async {
    // ── Input validation ──────────────────────────────────────────────────
    if (newTx.title.trim().isEmpty) {
      state = state.copyWith(errorMessage: 'Transaction title cannot be empty.');
      return false;
    }
    if (newTx.amount <= 0) {
      state = state.copyWith(errorMessage: 'Transaction amount must be greater than zero.');
      return false;
    }
    if (!['income', 'expense', 'transfer'].contains(newTx.type)) {
      state = state.copyWith(errorMessage: 'Invalid transaction type: ${newTx.type}.');
      return false;
    }
    // ─────────────────────────────────────────────────────────────────────
    try {
      final updated = await _transactionDao.updateTransaction(newTx, oldTx, splits: splits);
      if (updated == 0) {
        await loadTransactions();
        state = state.copyWith(errorMessage: 'This transaction no longer exists.');
        return false;
      }
      await loadTransactions(postDue: newTx.recurrence != 'none' || oldTx.recurrence != 'none');

      // Refresh accounts provider
      _ref.read(accountsProvider.notifier).loadAccounts();
      return true;
    } catch (e) {
      state = state.copyWith(errorMessage: _plain('Could not update the transaction', e));
      return false;
    }
  }

  /// What [deleteTransaction] removed, so Undo restores it exactly (#16, #4).
  final Map<int, DeletedEntry> _deleted = {};

  Future<bool> deleteTransaction(Transaction tx) async {
    try {
      final id = tx.id;
      final entry = id == null ? null : await _transactionDao.deleteCapturing(id);
      if (entry != null) _deleted[id!] = entry;
      await loadTransactions();


      // Refresh accounts provider
      _ref.read(accountsProvider.notifier).loadAccounts();
      return true;
    } catch (e) {
      state = state.copyWith(errorMessage: _plain('Could not delete the transaction', e));
      return false;
    }
  }

  Future<bool> restoreTransaction(Transaction tx) async {
    try {
      final entry = tx.id == null ? null : _deleted.remove(tx.id);
      if (entry != null) {
        await _transactionDao.restoreDeleted(entry);
      } else {
        await _transactionDao.insertTransaction(tx, restoring: true);
      }
      await loadTransactions(postDue: tx.recurrence != 'none');
      _ref.read(accountsProvider.notifier).loadAccounts();
      return true;
    } catch (e) {
      state = state.copyWith(errorMessage: _plain('Could not restore the transaction', e));
      return false;
    }
  }


  // Filters updates
  void setFilterType(String? type) {
    if (type == null) {
      state = state.copyWith(clearType: true);
    } else {
      state = state.copyWith(filterType: type);
    }
  }

  void setFilterAccount(int? accountId) {
    setFilterAccounts(accountId == null ? [] : [accountId]);
  }

  List<int> _eligibleFilterIds(List<int> ids) {
    final accounts = _ref.read(accountsProvider);
    if (accounts.isLoading || accounts.errorMessage != null) return ids;
    final eligible = accounts.activeAccounts.map((account) => account.id).toSet();
    return ids.where(eligible.contains).toList();
  }

  void setFilterAccounts(List<int> accountIds) {
    final eligible = _eligibleFilterIds(accountIds);
    if (listEquals(eligible, state.filterAccountIds)) return;
    state = state.copyWith(filterAccountIds: eligible);
  }

  void toggleFilterAccount(int accountId) {
    final current = List<int>.from(state.filterAccountIds);
    if (current.contains(accountId)) {
      current.remove(accountId);
    } else {
      current.add(accountId);
    }
    setFilterAccounts(current);
  }

  void setFilterCategory(int? categoryId) {
    if (categoryId == null) {
      state = state.copyWith(clearCategory: true, clearSubcategory: true);
    } else {
      state = state.copyWith(filterCategoryId: categoryId, clearSubcategory: true);
    }
  }

  void setFilterSubcategory(int? subcategoryId) {
    if (subcategoryId == null) {
      state = state.copyWith(clearSubcategory: true);
    } else {
      state = state.copyWith(filterSubcategoryId: subcategoryId);
    }
  }

  void setFilterDateRange(DateTimeRange? range) {
    if (range == null) {
      state = state.copyWith(clearDateRange: true);
    } else {
      state = state.copyWith(filterDateRange: range);
    }
  }

  void setSearchQuery(String query) {
    state = state.copyWith(searchQuery: query);
  }

  void setMinAmount(double? amt) {
    if (amt == null) {
      state = state.copyWith(clearMinAmount: true);
    } else {
      state = state.copyWith(minAmount: amt);
    }
  }

  void setMaxAmount(double? amt) {
    if (amt == null) {
      state = state.copyWith(clearMaxAmount: true);
    } else {
      state = state.copyWith(maxAmount: amt);
    }
  }

  void setSelectedTags(List<String> tags) {
    state = state.copyWith(selectedTags: tags);
  }

  Future<void> loadPresets() async {
    try {
      final db = await AppDatabase.instance.database;
      final list = await db.query('filter_preset', orderBy: 'name ASC');
      state = state.copyWith(presets: list);
    } catch (e) {
      state = state.copyWith(errorMessage: _plain('Could not load your saved filters', e));
    }
  }

  Future<bool> savePreset(String name) async {
    try {
      final db = await AppDatabase.instance.database;
      final filtersMap = {
        'filterType': state.filterType,
        'filterAccountId': state.filterAccountId,
        'filterAccountIds': state.filterAccountIds,
        'filterCategoryId': state.filterCategoryId,
        'filterSubcategoryId': state.filterSubcategoryId,
        'minAmount': state.minAmount,
        'maxAmount': state.maxAmount,
        'selectedTags': state.selectedTags,
      };
      final jsonStr = jsonEncode(filtersMap);
      await db.insert('filter_preset', {
        'name': name,
        'filters_json': jsonStr,
      });
      await loadPresets();
      return true;
    } catch (e) {
      state = state.copyWith(errorMessage: _plain('Could not save the filter', e));
      return false;
    }
  }

  Future<void> deletePreset(int id) async {
    try {
      final db = await AppDatabase.instance.database;
      await db.delete('filter_preset', where: 'id = ?', whereArgs: [id]);
      await loadPresets();
    } catch (e) {
      state = state.copyWith(errorMessage: _plain('Could not delete the saved filter', e));
    }
  }

  void applyPreset(Map<String, dynamic> filters) {
    List<int> accountIds = [];
    if (filters['filterAccountIds'] != null) {
      accountIds = List<int>.from(filters['filterAccountIds']);
    } else if (filters['filterAccountId'] != null) {
      accountIds = [filters['filterAccountId'] as int];
    }

    accountIds = _eligibleFilterIds(accountIds);
    state = state.copyWith(
      filterType: filters['filterType'] as String?,
      filterAccountIds: accountIds,
      filterCategoryId: filters['filterCategoryId'] as int?,
      filterSubcategoryId: filters['filterSubcategoryId'] as int?,
      minAmount: (filters['minAmount'] as num?)?.toDouble(),
      maxAmount: (filters['maxAmount'] as num?)?.toDouble(),
      selectedTags: List<String>.from(filters['selectedTags'] ?? []),
      clearType: filters['filterType'] == null,
      clearAccount: accountIds.isEmpty,
      clearCategory: filters['filterCategoryId'] == null,
      clearSubcategory: filters['filterSubcategoryId'] == null,
      clearMinAmount: filters['minAmount'] == null,
      clearMaxAmount: filters['maxAmount'] == null,
    );
  }

  void resetFilters() {
    state = state.copyWith(
      clearType: true,
      clearAccount: true,
      clearCategory: true,
      clearSubcategory: true,
      clearDateRange: true,
      clearMinAmount: true,
      clearMaxAmount: true,
      selectedTags: [],
      searchQuery: '',
    );
  }

  void toggleSortOrder() {
    state = state.copyWith(sortAscending: !state.sortAscending);
  }

  // The filtered, sorted list for the current rows and filters (#102). Selection
  // taps and other unrelated rebuilds reuse it instead of scanning the ledger again.
  final Map<bool, (List<Object?>, List<Transaction>)> _filteredCache = {};

  List<Object?> _filterKey(List<Transaction> list) => [
        list, state.filterType, state.filterAccountIds, state.filterCategoryId,
        state.filterSubcategoryId, state.filterDateRange, state.searchQuery,
        state.minAmount, state.maxAmount, state.selectedTags, state.sortAscending,
      ];

  bool _sameKey(List<Object?> a, List<Object?> b) {
    for (var i = 0; i < a.length; i++) {
      final x = a[i], y = b[i];
      if (x is List && y is List && !identical(x, y)) {
        if (x is List<Transaction> || !listEquals(x, y)) return false; // ledger rows compare by identity
      } else if (!identical(x, y) && x != y) {
        return false;
      }
    }
    return true;
  }

  List<Transaction> getFilteredTransactions({bool includeProjected = false}) {
    final list = includeProjected ? state.projectedTransactions : state.transactions;
    final key = _filterKey(list);
    final cached = _filteredCache[includeProjected];
    if (cached != null && _sameKey(cached.$1, key)) return cached.$2;
    final result = _computeFilteredTransactions(list);
    _filteredCache[includeProjected] = (key, result);
    return result;
  }

  List<Transaction> _computeFilteredTransactions(List<Transaction> list) {
    final filtered = list.where((tx) {
      if (tx.parentId != null) {
        return false;
      }
      if (state.filterType != null && tx.type != state.filterType) {
        return false;
      }
      if (state.filterAccountIds.isNotEmpty) {
        // A transfer, and a card payment saved as an expense, also belong to the account they pay into.
        final destId = tx.effectiveDestinationAccountId;
        final isSource = state.filterAccountIds.contains(tx.accountId);
        final isDest = destId != null && state.filterAccountIds.contains(destId);
        if (!isSource && !isDest) {
          return false;
        }
      }
      if (state.filterCategoryId != null && tx.categoryId != state.filterCategoryId) {
        return false;
      }
      if (state.filterSubcategoryId != null && tx.subcategoryId != state.filterSubcategoryId) {
        return false;
      }
      if (state.filterDateRange != null &&
          !DateHelpers.isWithinDays(tx.date, state.filterDateRange!.start, state.filterDateRange!.end)) {
        return false;
      }
      if (state.searchQuery.isNotEmpty) {
        final query = state.searchQuery.toLowerCase();
        final matchesTitle = tx.title.toLowerCase().contains(query);
        final matchesNote = tx.note?.toLowerCase().contains(query) ?? false;
        final matchesAmount = tx.amount.toString().contains(query) || tx.amount.toStringAsFixed(2).contains(query);
        if (!matchesTitle && !matchesNote && !matchesAmount) {
          return false;
        }
      }
      if (state.minAmount != null && tx.amount < state.minAmount!) {
        return false;
      }
      if (state.maxAmount != null && tx.amount > state.maxAmount!) {
        return false;
      }
      if (state.selectedTags.isNotEmpty) {
        final txTags = transactionTags(tx);
        final matchesAny = state.selectedTags.any((t) => txTags.contains(t.toLowerCase()));
        if (!matchesAny) return false;
      }
      return true;
    }).toList();

    filtered.sort((a, b) {
      final cmp = state.sortAscending 
          ? a.date.compareTo(b.date) 
          : b.date.compareTo(a.date);
      if (cmp != 0) return cmp;
      final idA = a.id ?? 0;
      final idB = b.id ?? 0;
      return state.sortAscending 
          ? idA.compareTo(idB) 
          : idB.compareTo(idA);
    });

    return filtered;
  }

  Future<void> exportTransactionsToCsv(
    BuildContext context, {
    DateTimeRange? dateRange,
    String? dateRangeStr,
  }) async {
    try {
      state = state.copyWith(isLoading: true);
      final db = await AppDatabase.instance.database;
      // One read transaction, so balances and rows come from the same moment.
      final csvString = await db.transaction((txn) => LedgerCsv.build(
            txn,
            accountIds: state.filterAccountIds.isEmpty ? null : state.filterAccountIds.toSet(),
            from: dateRange?.start,
            to: dateRange?.end,
            rangeLabel: dateRangeStr,
          ));
      final tempDir = await getTemporaryDirectory();
      final file = File('${tempDir.path}/money_manager_transactions.csv');
      await file.writeAsString(csvString);

      state = state.copyWith(isLoading: false);

      if (context.mounted) {
        await Share.shareXFiles(
          [XFile(file.path, mimeType: 'text/csv')],
          subject: 'Transactions Export',
        );
        if (context.mounted) {
          ToastNotification.show(context, 'Transactions exported successfully.');
        }
      }
    } catch (e) {
      final message = _plain('Could not export the transactions', e);
      state = state.copyWith(isLoading: false, errorMessage: message);
      if (context.mounted) {
        ToastNotification.show(context, message, isError: true);
      }
    }
  }

  Future<void> exportTransactionsToJson(
    BuildContext context, {
    DateTimeRange? dateRange,
    String? dateRangeStr,
  }) async {
    try {
      state = state.copyWith(isLoading: true);
      final db = await AppDatabase.instance.database;

      List<Transaction> exportTxs = getFilteredTransactions();
      if (dateRange != null) {
        final start = dateRange.start;
        final end = dateRange.end;
        final startOfDay = DateTime(start.year, start.month, start.day);
        final endOfDay = DateTime(end.year, end.month, end.day, 23, 59, 59, 999);
        exportTxs = exportTxs.where((tx) {
          return (tx.date.isAfter(startOfDay) || tx.date.isAtSameMomentAs(startOfDay)) &&
                 (tx.date.isBefore(endOfDay) || tx.date.isAtSameMomentAs(endOfDay));
        }).toList();
      }

      final categoryList = await db.query('category');
      final Map<int, String> categoryMap = {
        for (var row in categoryList) row['id'] as int: row['name'] as String
      };

      final accountList = await db.query('account');
      final Map<int, String> accountMap = {
        for (var row in accountList) row['id'] as int: row['name'] as String
      };

      final List<Map<String, dynamic>> jsonData = [];
      for (var tx in exportTxs) {
        jsonData.add({
          'date': tx.date.toIso8601String().substring(0, 10),
          'title': tx.title,
          'amount': tx.amount,
          'type': tx.type,
          'category': categoryMap[tx.categoryId] ?? 'Other',
          'account': accountMap[tx.accountId] ?? 'Account',
          'note': tx.note ?? '',
          'recurrence': tx.recurrence,
          'recurrence_end_date': tx.recurrenceEndDate?.toIso8601String().substring(0, 10) ?? '',
          'is_private': tx.isPrivate,
        });
      }

      final jsonString = const JsonEncoder.withIndent('  ').convert(jsonData);
      final tempDir = await getTemporaryDirectory();
      final file = File('${tempDir.path}/money_manager_transactions.json');
      await file.writeAsString(jsonString);

      state = state.copyWith(isLoading: false);

      if (context.mounted) {
        await Share.shareXFiles(
          [XFile(file.path, mimeType: 'application/json')],
          subject: 'Transactions JSON Export',
        );
        if (context.mounted) {
          ToastNotification.show(context, 'Transactions exported to JSON successfully.');
        }
      }
    } catch (e) {
      final message = _plain('Could not export the transactions as JSON', e);
      state = state.copyWith(isLoading: false, errorMessage: message);
      if (context.mounted) {
        ToastNotification.show(context, message, isError: true);
      }
    }
  }

  Future<void> exportTransactionsToExcel(
    BuildContext context, {
    DateTimeRange? dateRange,
    String? dateRangeStr,
  }) async {
    try {
      state = state.copyWith(isLoading: true);
      final db = await AppDatabase.instance.database;

      final categoryList = await db.query('category');
      final Map<int, String> categoryNames = {
        for (var row in categoryList) row['id'] as int: row['name'] as String
      };
      final accountList = await db.query('account');
      final Map<int, String> accountNames = {
        for (var row in accountList) row['id'] as int: row['name'] as String
      };

      List<Transaction> exportTxs = state.transactions;
      if (dateRange != null) {
        final startOfDay = DateTime(dateRange.start.year, dateRange.start.month, dateRange.start.day);
        final endOfDay = DateTime(dateRange.end.year, dateRange.end.month, dateRange.end.day, 23, 59, 59, 999);
        exportTxs = state.transactions.where((tx) {
          return (tx.date.isAfter(startOfDay) || tx.date.isAtSameMomentAs(startOfDay)) &&
                 (tx.date.isBefore(endOfDay) || tx.date.isAtSameMomentAs(endOfDay));
        }).toList();
      }

      exportTxs.sort((a, b) => b.date.compareTo(a.date));

      state = state.copyWith(isLoading: false);

      await ExcelExportHelper.exportTransactionsToExcel(
        transactions: exportTxs,
        categoryNames: categoryNames,
        accountNames: accountNames,
        currency: CurrencyFormatter.displayCurrency,
        dateRangeStr: dateRangeStr ?? 'All-Time',
      );

      if (context.mounted) {
        ToastNotification.show(context, 'Transactions exported to Excel successfully.');
      }
    } catch (e) {
      final message = _plain('Could not export the transactions to Excel', e);
      state = state.copyWith(isLoading: false, errorMessage: message);
      if (context.mounted) {
        ToastNotification.show(context, message, isError: true);
      }
    }
  }

  void _validateBulkRows(List<Transaction> transactions) {
    for (final tx in transactions) {
      if (tx.title.trim().isEmpty || tx.amountMinorUnits <= 0 ||
          !const {'income', 'expense', 'transfer'}.contains(tx.type)) {
        throw ArgumentError('Check each transaction title, amount, and type.');
      }
    }
  }

  Future<bool> bulkAddTransactions(List<Transaction> txList) async {
    state = state.copyWith(isLoading: true);
    try {
      _validateBulkRows(txList);
      await _transactionDao.insertBatch(txList);
      await loadTransactions(postDue: txList.any((t) => t.recurrence != 'none'));
      await _ref.read(accountsProvider.notifier).loadAccounts();
      return true;
    } catch (e) {
      state = state.copyWith(isLoading: false, errorMessage: _plain('Could not add the transactions', e));
      return false;
    }
  }

  Future<bool> bulkUpdateTransactions(List<Transaction> oldList, List<Transaction> newList) async {
    state = state.copyWith(isLoading: true);
    try {
      _validateBulkRows(newList);
      await _transactionDao.updateBatch(newList, oldList);
      await loadTransactions(postDue: newList.any((t) => t.recurrence != 'none') || oldList.any((t) => t.recurrence != 'none'));
      await _ref.read(accountsProvider.notifier).loadAccounts();
      return true;
    } catch (e) {
      state = state.copyWith(isLoading: false, errorMessage: _plain('Could not update the transactions', e));
      return false;
    }
  }

  Future<void> importTransactionsFromCsv(BuildContext context) async {
    try {
      final pickerResult = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['csv'],
      );

      if (pickerResult == null || pickerResult.files.single.path == null) {
        return;
      }

      state = state.copyWith(isLoading: true);

      final csvString = await File(pickerResult.files.single.path!).readAsString();
      final result = await LedgerCsv.import(
          await AppDatabase.instance.database, csvString, _transactionDao);

      await loadTransactions(postDue: true);
      _ref.read(accountsProvider.notifier).loadAccounts();

      state = state.copyWith(isLoading: false);

      if (!context.mounted) return;
      if (result.skipped.isEmpty) {
        ToastNotification.show(context, 'Imported ${result.imported} transactions successfully.');
      } else {
        await showDialog<void>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: Text('Imported ${result.imported}, not imported ${result.skipped.length}'),
            content: SingleChildScrollView(child: SelectableText(result.skipped.join('\n'))),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: const Text('OK'),
              ),
            ],
          ),
        );
      }
    } catch (e) {
      final message = _plain('Could not import the file', e);
      state = state.copyWith(isLoading: false, errorMessage: message);
      if (context.mounted) {
        ToastNotification.show(context, message, isError: true);
      }
    }
  }


  Future<List<ReconciliationItem>?> parseStatementCsv(int accountId) async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['csv'],
      );

      if (result == null || result.files.isEmpty) return null;

      final file = File(result.files.first.path!);
      final input = file.openRead();
      final fields = await input
          .transform(utf8.decoder)
          .transform(const CsvToListConverter())
          .toList();

      if (fields.isEmpty) return null;

      // 1. Find Header Row
      int headerRowIndex = 0;
      for (int i = 0; i < fields.length; i++) {
        final row = fields[i];
        final rowStr = row.map((e) => e.toString().toLowerCase()).toList();
        if (rowStr.any((s) => s.contains('date')) &&
            (rowStr.any((s) => s.contains('desc')) || rowStr.any((s) => s.contains('memo')) || rowStr.any((s) => s.contains('payee')) || rowStr.any((s) => s.contains('title')))) {
          headerRowIndex = i;
          break;
        }
      }

      final header = fields[headerRowIndex].map((e) => e.toString().toLowerCase().trim()).toList();
      
      // Index mapping
      int dateIdx = header.indexWhere((s) => s.contains('date'));
      int descIdx = header.indexWhere((s) => s.contains('desc') || s.contains('memo') || s.contains('payee') || s.contains('title') || s.contains('description'));
      int amountIdx = header.indexWhere((s) => s.contains('amount') || s.contains('value') || s.contains('charge'));
      int debitIdx = header.indexWhere((s) => s.contains('debit') || s.contains('withdrawal') || s.contains('spent'));
      int creditIdx = header.indexWhere((s) => s.contains('credit') || s.contains('deposit') || s.contains('received'));

      if (dateIdx == -1 || descIdx == -1) {
        dateIdx = 0;
        descIdx = 1;
        amountIdx = 2;
      }

      final db = await AppDatabase.instance.database;
      
      // Get all existing transactions for this account to match
      final existingMaps = await db.query(
        'transaction_log',
        where: 'account_id = ?',
        whereArgs: [accountId],
      );
      final existingTxs = existingMaps.map((m) => Transaction.fromMap(m)).toList();

      final List<ReconciliationItem> items = [];

      for (int i = headerRowIndex + 1; i < fields.length; i++) {
        final row = fields[i];
        if (row.length <= (dateIdx > descIdx ? dateIdx : descIdx)) continue;

        final dateStr = row[dateIdx].toString().trim();
        final description = row[descIdx].toString().trim();
        if (dateStr.isEmpty || description.isEmpty) continue;

        DateTime date;
        try {
          date = DateTime.parse(dateStr);
        } catch (_) {
          try {
            final parts = dateStr.split('/');
            if (parts.length == 3) {
              int year = int.parse(parts[2]);
              if (year < 100) year += 2000;
              int month = int.parse(parts[0]);
              int day = int.parse(parts[1]);
              date = DateTime(year, month, day);
            } else {
              date = DateTime.now();
            }
          } catch (_) {
            date = DateTime.now();
          }
        }

        double amount = 0.0;
        String type = 'expense';

        if (amountIdx != -1 && row.length > amountIdx) {
          final amtVal = double.tryParse(row[amountIdx].toString().replaceAll(RegExp(r'[^\d\.\-]'), '')) ?? 0.0;
          amount = amtVal.abs();
          type = amtVal >= 0 ? 'income' : 'expense';
        } else if (debitIdx != -1 && creditIdx != -1 && row.length > (debitIdx > creditIdx ? debitIdx : creditIdx)) {
          final debitVal = double.tryParse(row[debitIdx].toString().replaceAll(RegExp(r'[^\d\.]'), '')) ?? 0.0;
          final creditVal = double.tryParse(row[creditIdx].toString().replaceAll(RegExp(r'[^\d\.]'), '')) ?? 0.0;
          if (debitVal > 0) {
            amount = debitVal;
            type = 'expense';
          } else if (creditVal > 0) {
            amount = creditVal;
            type = 'income';
          }
        } else if (row.length > 2) {
          final amtVal = double.tryParse(row[2].toString().replaceAll(RegExp(r'[^\d\.\-]'), '')) ?? 0.0;
          amount = amtVal.abs();
          type = amtVal >= 0 ? 'income' : 'expense';
        }

        if (amount <= 0) continue;

        Transaction? matchedTx;
        for (var tx in existingTxs) {
          final dateDiff = tx.date.difference(date).inDays.abs();
          final amountMatch = (tx.amount - amount).abs() < 0.01;
          if (amountMatch && dateDiff <= 3 && tx.type == type) {
            matchedTx = tx;
            break;
          }
        }

        items.add(ReconciliationItem(
          date: date,
          description: description,
          amount: amount,
          type: type,
          isMatched: matchedTx != null,
          matchedTransaction: matchedTx,
        ));
      }

      return items;
    } catch (e) {
      debugPrint('[parseStatementCsv] Error: $e');
      return null;
    }
  }

  Future<bool> importReconciledTransactions({
    required int accountId,
    required List<ReconciliationItem> items,
  }) async {
    try {
      final db = await AppDatabase.instance.database;
      
      final categoryList = await db.query('category');
      int otherCategoryId = 8;
      for (var cat in categoryList) {
        if ((cat['name'] as String).toLowerCase() == 'other') {
          otherCategoryId = cat['id'] as int;
          break;
        }
      }
      await db.transaction((txn) async {
        for (var item in items) {
          if (item.isMatched) continue;

          await _transactionDao.insertInTransaction(txn, Transaction(
            accountId: accountId,
            categoryId: otherCategoryId,
            title: item.description,
            amount: item.amount,
            type: item.type,
            date: item.date,
            note: 'Imported from reconciled bank statement.',
            recurrence: 'none',
            isPrivate: false,
            createdAt: DateTime.now(),
          ));
        }
      });

      await loadTransactions(postDue: true);
      _ref.read(accountsProvider.notifier).loadAccounts();
      return true;
    } catch (e) {
      debugPrint('[importReconciledTransactions] Error: $e');
      return false;
    }
  }
}

class ReconciliationItem {
  final DateTime date;
  final String description;
  final double amount;
  final String type;
  final bool isMatched;
  final Transaction? matchedTransaction;

  ReconciliationItem({
    required this.date,
    required this.description,
    required this.amount,
    required this.type,
    required this.isMatched,
    this.matchedTransaction,
  });
}

final transactionsProvider = StateNotifierProvider<TransactionsNotifier, TransactionsState>((ref) {
  return TransactionsNotifier(ref);
});
