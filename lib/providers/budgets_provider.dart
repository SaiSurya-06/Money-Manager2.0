import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sqflite/sqflite.dart' show DatabaseExecutor;
import '../core/utils/money.dart';
import 'analytics_provider.dart';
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
  /// True once [selectedMonth]'s figures have loaded. A reload then keeps them
  /// on screen instead of replacing the tabs with a spinner (#34).
  final bool hasData;
  final String? errorMessage;

  BudgetsState({
    required this.budgets,
    required this.categorySpendings,
    this.categoryRollovers = const {},
    required this.selectedMonth,
    this.isLoading = false,
    this.hasData = false,
    this.errorMessage,
  });

  /// The spinner is for a month with nothing to show yet, never for a reload.
  bool get showsSpinner => isLoading && !hasData;

  BudgetsState copyWith({
    List<Budget>? budgets,
    Map<int, double>? categorySpendings,
    Map<int, double>? categoryRollovers,
    String? selectedMonth,
    bool? isLoading,
    bool? hasData,
    String? errorMessage,
  }) {
    return BudgetsState(
      budgets: budgets ?? this.budgets,
      categorySpendings: categorySpendings ?? this.categorySpendings,
      categoryRollovers: categoryRollovers ?? this.categoryRollovers,
      selectedMonth: selectedMonth ?? this.selectedMonth,
      isLoading: isLoading ?? this.isLoading,
      hasData: hasData ?? this.hasData,
      errorMessage: errorMessage,
    );
  }
}

/// The clock the Money Map reads: the month it opens on and the period of weekly
/// budgets. Tests replace it.
final budgetsClockProvider = Provider<DateTime Function()>((ref) => DateTime.now);

class BudgetsNotifier extends StateNotifier<BudgetsState> {
  final BudgetDao _budgetDao = BudgetDao();
  final DateTime Function() _clock;
  final Ref _ref;
  int _loadGeneration = 0;
  BudgetsNotifier(Ref ref)
      : _ref = ref,
        _clock = ref.read(budgetsClockProvider),
        super(BudgetsState(
          budgets: [],
          categorySpendings: {},
          selectedMonth: DateHelpers.toMonthString(ref.read(budgetsClockProvider)()),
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
      
      // Weekly and bi-weekly budgets measure their own period; one query each
      // kind, however many budgets there are (#34).
      await _applyPeriodSpending(budgets, month, spendings);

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
        hasData: true,
      );
    } catch (e) {
      if (!mounted || generation != _loadGeneration) return;
      state = state.copyWith(
        isLoading: false,
        errorMessage: 'Failed to load budgets: $e',
      );
    }
  }

  /// Also after a plan is saved or a backup restored, which write budgets directly.
  Future<void> loadBudgetsForCurrentMonth() async {
    await loadBudgetsForMonth(state.selectedMonth);
    _budgetsChanged();
  }

  /// The health score and the Dashboard read this month's budgets, so they are worked out again (AN-08).
  /// Only when they are open: this does not start them.
  void _budgetsChanged() {
    if (mounted && _ref.exists(analyticsProvider)) _ref.read(analyticsProvider.notifier).refreshAnalytics();
  }

  // A month the user chose on purpose stays on screen when the day changes (#93).
  bool _monthChosen = false;

  /// Moves to the month of [today] unless the user picked another month on purpose.
  void followToday(DateTime today) {
    final month = DateHelpers.toMonthString(today);
    loadBudgetsForMonth(_monthChosen ? state.selectedMonth : month);
  }

  void selectMonth(String month) {
    _monthChosen = month != DateHelpers.toMonthString(_clock());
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
    _budgetsChanged();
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

  /// Stores several limits for [month] together: all of them, or none. A
  /// category in [groups] also keeps that group (Needs, Wants ...).
  Future<bool> setBudgets(Map<int, int> limitsMinor,
          {required String month, Map<int, String> groups = const {}}) =>
      _write((txn) async {
        for (final e in limitsMinor.entries) {
          await BudgetDao.upsert(txn,
              categoryId: e.key,
              month: month,
              limitMinor: e.value,
              groupName: groups[e.key]);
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
      _budgetsChanged();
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

  /// Days a weekly and a bi-weekly budget span.
  static const _periodDays = {'weekly': 7, 'bi-weekly': 14};

  /// The spending dates [recurrence] covers on [today] as [from, to) stored
  /// dates, or null for a monthly budget. Weekly is Monday to Sunday; bi-weekly
  /// is the 14 days ending today. Both stop at the end of today's period, so
  /// later-dated entries never count early (#98).
  static List<String>? periodWindow(String recurrence, DateTime today) {
    String text(DateTime d) =>
        '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
    final day = DateTime(today.year, today.month, today.day);
    if (recurrence == 'weekly') {
      final start = DateTime(day.year, day.month, day.day - (day.weekday - 1));
      return [text(start), text(DateTime(start.year, start.month, start.day + 7))];
    }
    if (recurrence == 'bi-weekly') {
      return [text(DateTime(day.year, day.month, day.day - 13)),
          text(DateTime(day.year, day.month, day.day + 1))];
    }
    return null;
  }

  /// Replaces the monthly figure of weekly and bi-weekly budgets in [spendings]:
  /// this week's or fortnight's spending in the current month, the month's
  /// average per period in any other month.
  Future<void> _applyPeriodSpending(
      List<Budget> budgets, String month, Map<int, double> spendings) async {
    final now = _clock();
    final isCurrent = month == DateHelpers.toMonthString(now);
    for (final recurrence in _periodDays.keys) {
      final ids = [
        for (final b in budgets)
          if (b.recurrence == recurrence) b.categoryId,
      ];
      if (ids.isEmpty) continue;
      if (!isCurrent) {
        // A closed or future month: its total per period (4.33 weeks, 2.16 fortnights).
        for (final id in ids) {
          spendings[id] = (spendings[id] ?? 0.0) / (recurrence == 'weekly' ? 4.33 : 2.16);
        }
        continue;
      }
      final window = periodWindow(recurrence, now)!;
      final db = await AppDatabase.instance.database;
      final rows = await db.rawQuery('''
        SELECT r.category_id, SUM(r.amount_minor) / 100.0 as total
        FROM ${LedgerRules.categoryRows} r
        WHERE ${LedgerRules.budgetSpending('r')} AND r.category_id IN (${ids.join(',')})
          AND r.date >= ? AND r.date < ?
        GROUP BY r.category_id
      ''', window);
      final totals = {
        for (final row in rows) row['category_id'] as int: (row['total'] as num).toDouble(),
      };
      for (final id in ids) {
        spendings[id] = totals[id] ?? 0.0;
      }
    }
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

  /// 80 or 100 when an entry took spending across that share of the limit,
  /// otherwise null. Whole minor units, so no rounding decides an alert.
  static int? thresholdCrossed({
    required int previousSpentMinor,
    required int currentSpentMinor,
    required int limitMinor,
  }) {
    if (limitMinor <= 0) return null;
    bool reached(int spent, int percent) => spent * 100 >= limitMinor * percent;
    if (!reached(previousSpentMinor, 100) && reached(currentSpentMinor, 100)) return 100;
    if (!reached(previousSpentMinor, 80) && reached(currentSpentMinor, 80)) return 80;
    return null;
  }

  /// The alert an expense of [txAmount] on [txDate] causes, judged over the
  /// period the category's budget measures (month, week or fortnight). The
  /// entry is already stored when this runs.
  static Future<({int percent, String categoryName})?> budgetAlertFor({
    required int categoryId,
    required double txAmount,
    required DateTime txDate,
  }) async {
    final month = DateHelpers.toMonthString(txDate);
    final budget = await BudgetDao().getBudgetForCategoryAndMonth(categoryId, month);
    if (budget == null) return null;

    final db = await AppDatabase.instance.database;
    final window = periodWindow(budget.recurrence, txDate) ?? DateHelpers.monthRange(month);
    final result = await db.rawQuery('''
      SELECT SUM(r.amount_minor) AS total
      FROM ${LedgerRules.categoryRows} r
      WHERE ${LedgerRules.budgetSpending('r')} AND r.category_id = ? AND r.date >= ? AND r.date < ?
    ''', [categoryId, ...window]);
    final currentMinor = (result.first['total'] as num?)?.toInt() ?? 0;
    final percent = thresholdCrossed(
      previousSpentMinor: currentMinor - Money.fromMajorUnits(txAmount).minorUnits,
      currentSpentMinor: currentMinor,
      limitMinor: budget.limitAmountMinor,
    );
    if (percent == null) return null;

    final catResult = await db.query('category',
        columns: ['name'], where: 'id = ?', whereArgs: [categoryId]);
    return (
      percent: percent,
      categoryName: catResult.isNotEmpty ? catResult.first['name'] as String : 'Category',
    );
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
    final alert = await budgetAlertFor(
        categoryId: categoryId, txAmount: txAmount, txDate: txDate);
    if (alert == null) return;
    await NotificationService.instance
        .showBudgetAlert(alert.categoryName, alert.percent.toDouble());
  }

  /// Lowers the limits in [newLimitsMinor] (category id -> new limit) in one
  /// transaction. Returns false when nothing was stored.
  Future<bool> applyOptimizations(Map<int, int> newLimitsMinor) =>
      setBudgets(newLimitsMinor, month: state.selectedMonth);
}

final budgetsProvider = StateNotifierProvider<BudgetsNotifier, BudgetsState>((ref) {
  return BudgetsNotifier(ref);
});
