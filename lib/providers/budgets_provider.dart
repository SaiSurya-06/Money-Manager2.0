import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sqflite/sqflite.dart' show DatabaseExecutor;
import '../core/utils/money.dart';
import 'transactions_provider.dart';
import '../core/database/database.dart';
import '../core/finance/ledger_rules.dart';
import '../core/database/daos/budget_dao.dart';
import '../core/notifications/notification_service.dart';
import '../models/budget.dart';
import '../models/transaction.dart';
import '../core/analytics/daily_budget_calculator.dart';
import '../core/utils/date_helpers.dart';

class BudgetsState {
  final List<Budget> budgets;
  final Map<int, double> categorySpendings; // categoryId -> spendAmount
  final Map<int, double> categoryRollovers; // categoryId -> rolloverAmount
  final String selectedMonth; // 'YYYY-MM'
  final bool isLoading;
  final String? errorMessage;

  BudgetsState({
    required this.budgets,
    required this.categorySpendings,
    this.categoryRollovers = const {},
    required this.selectedMonth,
    this.isLoading = false,
    this.errorMessage,
  });

  BudgetsState copyWith({
    List<Budget>? budgets,
    Map<int, double>? categorySpendings,
    Map<int, double>? categoryRollovers,
    String? selectedMonth,
    bool? isLoading,
    String? errorMessage,
  }) {
    return BudgetsState(
      budgets: budgets ?? this.budgets,
      categorySpendings: categorySpendings ?? this.categorySpendings,
      categoryRollovers: categoryRollovers ?? this.categoryRollovers,
      selectedMonth: selectedMonth ?? this.selectedMonth,
      isLoading: isLoading ?? this.isLoading,
      errorMessage: errorMessage,
    );
  }
}

class BudgetsNotifier extends StateNotifier<BudgetsState> {
  final BudgetDao _budgetDao = BudgetDao();
  int _loadGeneration = 0;
  BudgetsNotifier(Ref ref)
      : super(BudgetsState(
          budgets: [],
          categorySpendings: {},
          selectedMonth: DateTime.now().toIso8601String().substring(0, 7),
          isLoading: true,
        )) {
    loadBudgetsForMonth(state.selectedMonth);
    // Every add, edit, delete, import and automatic posting replaces this list.
    ref.listen(transactionsProvider.select((s) => s.transactions),
        (_, __) => loadBudgetsForMonth(state.selectedMonth));
  }

  Future<void> loadBudgetsForMonth(String month) async {
    final generation = ++_loadGeneration;
    try {
      state = state.selectedMonth == month
          ? state.copyWith(isLoading: true)
          : BudgetsState(budgets: [], categorySpendings: {}, selectedMonth: month,
              isLoading: true);
      final budgets = await _budgetDao.getBudgetsForMonth(month);
      
      // Calculate category spendings for this month (default monthly ones)
      final spendings = await _calculateSpendings(month);
      
      // Override or calculate period-specific spending for budgets
      for (var b in budgets) {
        spendings[b.categoryId] = await _calculateSpentForBudget(b, month);
      }

      final rollovers = await _calculateRollovers(budgets, month);

      // Overall Budget spending cap logic
      final totalBudgetCatId = await _getOrCreateTotalBudgetCategoryId();
      final overallSpent = await _calculateOverallSpent(month, totalBudgetCatId);
      spendings[totalBudgetCatId] = overallSpent;
      
      if (!mounted || generation != _loadGeneration) return;
      state = BudgetsState(
        budgets: budgets,
        categorySpendings: spendings,
        categoryRollovers: rollovers,
        selectedMonth: month,
        isLoading: false,
      );
    } catch (e) {
      if (!mounted || generation != _loadGeneration) return;
      state = state.copyWith(
        isLoading: false,
        errorMessage: 'Failed to load budgets: $e',
      );
    }
  }

  Future<void> loadBudgetsForCurrentMonth() async {
    await loadBudgetsForMonth(state.selectedMonth);
  }

  // A month the user chose on purpose stays on screen when the day changes (#93).
  bool _monthChosen = false;

  /// Moves to the month of [today] unless the user picked another month on purpose.
  void followToday(DateTime today) {
    final month = DateHelpers.toMonthString(today);
    loadBudgetsForMonth(_monthChosen ? state.selectedMonth : month);
  }

  void selectMonth(String month) {
    _monthChosen = month != DateHelpers.toMonthString(DateTime.now());
    loadBudgetsForMonth(month);
  }

  /// Runs [body] in one database transaction and reloads once. False means
  /// nothing was stored.
  Future<bool> _write(Future<void> Function(DatabaseExecutor txn) body) async {
    final month = state.selectedMonth;
    try {
      final db = await AppDatabase.instance.database;
      await db.transaction(body);
    } catch (e) {
      state = state.copyWith(errorMessage: 'Failed to save budget: $e');
      return false;
    }
    await loadBudgetsForMonth(month);
    return true;
  }

  /// A null [recurrence] or [groupName] keeps what is already stored.
  Future<bool> setBudget(
    int categoryId,
    double limitAmount, {
    String? recurrence,
    String? groupName,
  }) =>
      _write((txn) => BudgetDao.upsert(txn,
          categoryId: categoryId,
          month: state.selectedMonth,
          limitMinor: Money.fromMajorUnits(limitAmount).minorUnits,
          recurrence: recurrence,
          groupName: groupName));

  /// Stores several limits for [month] together: all of them, or none.
  Future<bool> setBudgets(Map<int, int> limitsMinor, {required String month}) =>
      _write((txn) async {
        for (final e in limitsMinor.entries) {
          await BudgetDao.upsert(txn,
              categoryId: e.key, month: month, limitMinor: e.value);
        }
      });

  /// Moves part of one budget's limit to another, atomically. Returns null on
  /// success, otherwise the reason shown to the user.
  Future<String?> transferBudget(int fromId, int toId, int amountMinor) async {
    if (fromId == toId) return 'Choose two different categories.';
    if (amountMinor <= 0) return 'Enter an amount above zero.';
    String? refused;
    final month = state.selectedMonth;
    final ok = await _write((txn) async {
      final rows = await txn.query('budget',
          where: 'month = ? AND category_id IN (?, ?)',
          whereArgs: [month, fromId, toId]);
      final limits = {
        for (final row in rows)
          row['category_id'] as int: Budget.fromMap(row).limitAmountMinor,
      };
      final from = limits[fromId], to = limits[toId];
      if (from == null || to == null) {
        refused = 'One of these budgets no longer exists.';
      } else if (from < amountMinor) {
        refused = 'The amount is more than the source budget.';
      } else {
        await BudgetDao.upsert(txn,
            categoryId: fromId, month: month, limitMinor: from - amountMinor);
        await BudgetDao.upsert(txn,
            categoryId: toId, month: month, limitMinor: to + amountMinor);
      }
    });
    if (refused != null) return refused;
    return ok ? null : 'The budgets could not be saved. Nothing was moved.';
  }

  Future<bool> deleteBudget(int id) async {
    try {
      await _budgetDao.deleteBudget(id);
      await loadBudgetsForMonth(state.selectedMonth);
      return true;
    } catch (e) {
      state = state.copyWith(errorMessage: 'Failed to delete budget: $e');
      return false;
    }
  }

  /// Calculates total expense spending per category for a given month
  Future<Map<int, double>> _calculateSpendings(String month) async {
    final db = await AppDatabase.instance.database;
    final List<Map<String, dynamic>> results = await db.rawQuery('''
      SELECT r.category_id, SUM(r.amount_minor) / 100.0 as total
      FROM ${LedgerRules.categoryRows} r
      WHERE ${LedgerRules.budgetSpending('r')} AND r.date >= ? AND r.date < ?
      GROUP BY r.category_id
    ''', [...DateHelpers.monthRange(month)]);

    final Map<int, double> spendings = {};
    for (var row in results) {
      spendings[row['category_id'] as int] = (row['total'] as num).toDouble();
    }
    return spendings;
  }

  Future<double> _calculateSpentForBudget(Budget budget, String selectedMonth) async {
    final db = await AppDatabase.instance.database;
    final now = DateTime.now();
    final currentMonthStr = now.toIso8601String().substring(0, 7);
    
    if (selectedMonth == currentMonthStr) {
      if (budget.recurrence == 'weekly') {
        final startOfWeek = DateTime(now.year, now.month, now.day).subtract(Duration(days: now.weekday - 1));
        final startOfWeekStr = startOfWeek.toIso8601String().substring(0, 10);
        final result = await db.rawQuery('''
          SELECT SUM(r.amount_minor) / 100.0 as total
          FROM ${LedgerRules.categoryRows} r
          WHERE ${LedgerRules.budgetSpending('r')} AND r.category_id = ? AND r.date >= ?
        ''', [budget.categoryId, startOfWeekStr]);
        return (result.first['total'] as num?)?.toDouble() ?? 0.0;
      } else if (budget.recurrence == 'bi-weekly') {
        final startOfBiWeekly = DateTime(now.year, now.month, now.day).subtract(const Duration(days: 14));
        final startOfBiWeeklyStr = startOfBiWeekly.toIso8601String().substring(0, 10);
        final result = await db.rawQuery('''
          SELECT SUM(r.amount_minor) / 100.0 as total
          FROM ${LedgerRules.categoryRows} r
          WHERE ${LedgerRules.budgetSpending('r')} AND r.category_id = ? AND r.date >= ?
        ''', [budget.categoryId, startOfBiWeeklyStr]);
        return (result.first['total'] as num?)?.toDouble() ?? 0.0;
      }
    }
    
    // Default/fallback for monthly or historical weekly/bi-weekly (use whole month)
    final result = await db.rawQuery('''
      SELECT SUM(r.amount_minor) / 100.0 as total
      FROM ${LedgerRules.categoryRows} r
      WHERE ${LedgerRules.budgetSpending('r')} AND r.category_id = ? AND r.date >= ? AND r.date < ?
    ''', [budget.categoryId, ...DateHelpers.monthRange(selectedMonth)]);
    
    double totalMonthSpent = (result.first['total'] as num?)?.toDouble() ?? 0.0;
    if (budget.recurrence == 'weekly') {
      return totalMonthSpent / 4.33;
    } else if (budget.recurrence == 'bi-weekly') {
      return totalMonthSpent / 2.16;
    }
    return totalMonthSpent;
  }

  Future<Map<int, double>> _calculateRollovers(List<Budget> budgets, String month) async {
    if (budgets.isEmpty) return {};
    final date = DateTime.parse('$month-01');
    final db = await AppDatabase.instance.database;
    final rows = await db.rawQuery('''
      SELECT r.id, r.account_id, r.category_id, r.title, r.amount_minor, r.type, r.date,
             r.is_private, r.is_budget_included, r.tags, r.created_at
      FROM ${LedgerRules.categoryRows} r
      WHERE ${LedgerRules.budgetSpending('r')} AND r.date >= ? AND r.date < ?
    ''', [...DateHelpers.monthRange(month)]);

    final byCategory = <int, List<Transaction>>{
      for (final budget in budgets) budget.categoryId: [],
    };
    for (final row in rows) {
      byCategory[row['category_id']]?.add(Transaction.fromMap(row));
    }
    return {
      for (final budget in budgets)
        budget.categoryId: DailySpendingCalculator.calculate(
          year: date.year,
          month: date.month,
          monthlyBudgetMinor: budget.limitAmountMinor,
          transactions: byCategory[budget.categoryId]!,
          categoryId: budget.categoryId,
        ).netRolloverBalance,
    };
  }

  Future<int> _getOrCreateTotalBudgetCategoryId() async {
    final db = await AppDatabase.instance.database;
    // One transaction, so overlapping loads cannot each create the row.
    return db.transaction((txn) async {
      final result = await txn.query('category', where: 'name = ?', whereArgs: ['Total Budget']);
      if (result.isNotEmpty) return result.first['id'] as int;
      return txn.insert('category', {
        'name': 'Total Budget',
        'icon': 'monetization_on',
        'color': 'E53935',
        'is_default': 1,
        'is_system': 1,
        'type': 'expense'
      });
    });
  }

  Future<double> _calculateOverallSpent(String month, int totalBudgetCatId) async {
    final db = await AppDatabase.instance.database;
    final result = await db.rawQuery('''
      SELECT SUM(r.amount_minor) / 100.0 as total
      FROM ${LedgerRules.totalRows} r
      WHERE ${LedgerRules.budgetSpending('r')} AND r.category_id != ? AND r.date >= ? AND r.date < ?
    ''', [totalBudgetCatId, ...DateHelpers.monthRange(month)]);
    return (result.first['total'] as num?)?.toDouble() ?? 0.0;
  }

  Future<Map<int, double>> getAutoSuggestedLimits() async {
    final db = await AppDatabase.instance.database;
    final now = DateTime.now();
    final currentMonth = now.toIso8601String().substring(0, 7);

    // Get 3 months average spending per category
    final List<Map<String, dynamic>> results = await db.rawQuery('''
      SELECT r.category_id, SUM(r.amount_minor) / 100.0 as total_sum, COUNT(DISTINCT strftime('%Y-%m', r.date)) as months_count
      FROM ${LedgerRules.categoryRows} r
      WHERE ${LedgerRules.spending('r')} AND r.date < ?
      GROUP BY r.category_id
    ''', [DateHelpers.monthRange(currentMonth).first]);

    final Map<int, double> suggestions = {};
    for (var row in results) {
      final catId = row['category_id'] as int;
      final sum = (row['total_sum'] as num).toDouble();
      final count = (row['months_count'] as num).toInt();
      if (count > 0) {
        suggestions[catId] = (sum / count).roundToDouble();
      }
    }
    return suggestions;
  }

  /// Checks if adding a new transaction triggers a budget threshold alert (80% or 100%).
  /// This fires immediately when a transaction is added.
  static Future<void> checkBudgetThreshold({
    required int categoryId,
    required double txAmount,
    required DateTime txDate,
    required String txType,
  }) async {
    if (txType != 'expense') return; // Only expenses impact budget

    final month = txDate.toIso8601String().substring(0, 7);
    final budget = await BudgetDao().getBudgetForCategoryAndMonth(categoryId, month);
    if (budget == null) return;

    final db = await AppDatabase.instance.database;
    
    // Calculate total spend in this category *before* adding this transaction
    final List<Map<String, dynamic>> result = await db.rawQuery('''
      SELECT SUM(r.amount_minor) / 100.0 as total
      FROM ${LedgerRules.categoryRows} r
      WHERE ${LedgerRules.budgetSpending('r')} AND r.category_id = ? AND r.date >= ? AND r.date < ?
    ''', [categoryId, ...DateHelpers.monthRange(month)]);

    final double currentSpend = (result.first['total'] as num?)?.toDouble() ?? 0.0;
    
    // We assume the new transaction has already been added to the DB before calling this,
    // or we are running it immediately after adding.
    // If it's already added, currentSpend is the *new* spend.
    // Let's assume currentSpend contains the transaction amount (i.e. it was already inserted)
    final double previousSpend = currentSpend - txAmount;
    final double limit = budget.limitAmount;

    final double previousPercent = (previousSpend / limit) * 100;
    final double currentPercent = (currentSpend / limit) * 100;

    // Get category name
    final List<Map<String, dynamic>> catResult = await db.query(
      'category',
      columns: ['name'],
      where: 'id = ?',
      whereArgs: [categoryId],
    );
    final categoryName = catResult.isNotEmpty ? catResult.first['name'] as String : 'Category';

    // Fire alert if crossing 80% threshold
    if (previousPercent < 80.0 && currentPercent >= 80.0 && currentPercent < 100.0) {
      await NotificationService.instance.showBudgetAlert(categoryName, 80.0);
    }
    // Fire alert if crossing 100% threshold
    else if (previousPercent < 100.0 && currentPercent >= 100.0) {
      await NotificationService.instance.showBudgetAlert(categoryName, 100.0);
    }
  }

  /// Lowers the limits in [newLimitsMinor] (category id -> new limit) in one
  /// transaction. Returns false when nothing was stored.
  Future<bool> applyOptimizations(Map<int, int> newLimitsMinor) =>
      setBudgets(newLimitsMinor, month: state.selectedMonth);
}

final budgetsProvider = StateNotifierProvider<BudgetsNotifier, BudgetsState>((ref) {
  return BudgetsNotifier(ref);
});
