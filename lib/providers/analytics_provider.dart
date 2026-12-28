import '../core/finance/net_worth.dart';
import 'debts_provider.dart';
import 'savings_goals_provider.dart';
import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/foundation.dart' show debugPrintStack;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/utils/app_logger.dart';
import 'package:intl/intl.dart';
import 'package:home_widget/home_widget.dart';
import '../core/constants/app_constants.dart';
import '../core/database/database.dart';
import '../core/finance/ledger_rules.dart';
import '../core/utils/currency_formatter.dart';
import '../models/savings_goal.dart';
import '../core/analytics/ai_analyst.dart';
import '../core/analytics/health_score_service.dart';
import 'accounts_provider.dart';
import 'monthly_budget_summary_provider.dart' show savingsBudgetGroups;
import 'transactions_provider.dart';
import 'auth_provider.dart';

class MonthlyComparison {
  final String month; // 'Jan', 'Feb', etc.
  final double income;
  final double expense;
  MonthlyComparison({required this.month, required this.income, required this.expense});
}

class CategorySpending {
  final String categoryName;
  final double amount;
  final double percentage;
  final String colorHex;
  CategorySpending({
    required this.categoryName,
    required this.amount,
    required this.percentage,
    required this.colorHex,
  });
}

class NetWorthPoint {
  final DateTime date;
  final double amount;
  NetWorthPoint({required this.date, required this.amount});
}

class CategoryTrend {
  final int categoryId;
  final String categoryName;
  final double monthlyAverage; // Average of the finished months (up to 5), 0 without any
  final double threeMonthRollingAverage; // Last 90 days divided by 3
  final double projectedMonthEnd; // Spent so far plus what finished months spent after today's day (AN-06)
  final double currentMonthSpend;

  CategoryTrend({
    required this.categoryId,
    required this.categoryName,
    required this.monthlyAverage,
    required this.threeMonthRollingAverage,
    required this.projectedMonthEnd,
    required this.currentMonthSpend,
  });
}

class AnalyticsState {
  final List<MonthlyComparison> monthlyData;
  /// The finished months of [monthlyData] from the first month with records, oldest
  /// first; empty in a user's first month (AN-04). The score and goals read [scoredMonths] of it.
  final List<MonthlyComparison> completedHistory;
  final List<CategorySpending> categoryData;
  final List<CategorySpending> incomeCategoryData;
  final List<CategorySpending> personCategoryData;
  final List<CategorySpending> personIncomeCategoryData;
  final List<NetWorthPoint> netWorthData;
  final List<CategoryTrend> categoryTrends;
  final double totalBalance;
  final double monthlyIncome;
  final double monthlyExpenses;
  final double netSavings;
  final double todayIncome;
  final double todayExpenses;
  final String todayMajorExpenseCategory;
  final double todayMajorExpenseAmount;
  final String todayMajorIncomeCategory;
  final double todayMajorIncomeAmount;
  /// From [FinancialHealthCalculator]; null when its inputs are unavailable.
  final double? healthScore;
  /// The budget compliance (0-100) inside [healthScore], so a screen names the figure the score used (AN-07).
  final double? budgetCompliance;
  final AiSpendingForecast? aiForecast;
  final List<AiAnomaly> aiAnomalies;
  final List<AiGoalProjection> aiGoalProjections;
  final List<AiRecommendation> aiRecommendations;
  final bool isLoading;
  /// Set when the last refresh failed. The other fields then hold the last
  /// values that did load, or nothing if [hasData] is false.
  final String? errorMessage;
  final bool hasData;

  AnalyticsState({
    required this.monthlyData,
    this.completedHistory = const [],
    required this.categoryData,
    this.incomeCategoryData = const [],
    this.personCategoryData = const [],
    this.personIncomeCategoryData = const [],
    required this.netWorthData,
    this.categoryTrends = const [],
    this.totalBalance = 0.0,
    this.monthlyIncome = 0.0,
    this.monthlyExpenses = 0.0,
    this.netSavings = 0.0,
    this.todayIncome = 0.0,
    this.todayExpenses = 0.0,
    this.todayMajorExpenseCategory = 'None',
    this.todayMajorExpenseAmount = 0.0,
    this.todayMajorIncomeCategory = 'None',
    this.todayMajorIncomeAmount = 0.0,
    this.healthScore,
    this.budgetCompliance,
    this.aiForecast,
    this.aiAnomalies = const [],
    this.aiGoalProjections = const [],
    this.aiRecommendations = const [],
    this.isLoading = false,
    this.errorMessage,
    this.hasData = false,
  });

  /// The score a screen may show. A failed refresh leaves no score to show.
  double? get displayedHealthScore => hasData && errorMessage == null ? healthScore : null;

  AnalyticsState withStatus({required bool isLoading, String? errorMessage}) => AnalyticsState(
        monthlyData: monthlyData,
        completedHistory: completedHistory,
        categoryData: categoryData,
        incomeCategoryData: incomeCategoryData,
        personCategoryData: personCategoryData,
        personIncomeCategoryData: personIncomeCategoryData,
        netWorthData: netWorthData,
        categoryTrends: categoryTrends,
        totalBalance: totalBalance,
        monthlyIncome: monthlyIncome,
        monthlyExpenses: monthlyExpenses,
        netSavings: netSavings,
        todayIncome: todayIncome,
        todayExpenses: todayExpenses,
        todayMajorExpenseCategory: todayMajorExpenseCategory,
        todayMajorExpenseAmount: todayMajorExpenseAmount,
        todayMajorIncomeCategory: todayMajorIncomeCategory,
        todayMajorIncomeAmount: todayMajorIncomeAmount,
        healthScore: healthScore,
        budgetCompliance: budgetCompliance,
        aiForecast: aiForecast,
        aiAnomalies: aiAnomalies,
        aiGoalProjections: aiGoalProjections,
        aiRecommendations: aiRecommendations,
        isLoading: isLoading,
        errorMessage: errorMessage,
        hasData: hasData,
      );
}

/// The finished months the health score and goal figures read, oldest first (AN-01, AN-04).
/// Months before the first one with income are from before the first salary was logged, such
/// as the month the app was installed in, and a month with nothing logged is missing: neither
/// is a month of no income. A month logged with spending and no income still counts. Empty
/// when no finished month has income; the running month is read then.
List<MonthlyComparison> scoredMonths(List<MonthlyComparison> completedHistory) => completedHistory
    .skipWhile((m) => m.income <= 0)
    .where((m) => m.income > 0 || m.expense > 0)
    .toList();

/// The monthly saving the goal cards project with: the average of the last three [scoredMonths],
/// or the running month (the last of [monthlyData]) before any month counts; 0 with neither.
double goalSavingsVelocity(List<MonthlyComparison> completedHistory, List<MonthlyComparison> monthlyData) {
  final counted = scoredMonths(completedHistory);
  final months = counted.isNotEmpty
      ? counted
      : (monthlyData.isEmpty ? const <MonthlyComparison>[] : [monthlyData.last]);
  final recent = months.reversed.take(3).toList();
  if (recent.isEmpty) return 0.0;
  return recent.fold(0.0, (sum, m) => sum + (m.income - m.expense)) / recent.length;
}

/// One goal's part of [velocity]: shared between the goals still open, as the goal cards'
/// timelines share it (A5); the whole of it with one open goal or none.
double goalShareOfSavings(double velocity, List<SavingsGoal> goals) {
  final open = goals.where((g) => g.targetAmount - g.currentAmount > 0).length;
  return open > 1 ? velocity / open : velocity;
}

/// Account net worth at the end of each of the last 31 days, oldest first (#28):
/// the sum of account balances on that day, credit cards left out.
/// Goals and debts are not accounts and are not in it.
///
/// Each balance is walked back from today's through [rows] (top-level ledger
/// rows). An account counts from the earlier of its creation and its first
/// entry ([firstEntryDay]) until the day it was archived.
List<NetWorthPoint> netWorthSeries({
  required DateTime now,
  required List<Map<String, Object?>> accounts,
  required Map<int, String> firstEntryDay,
  required List<Map<String, Object?>> rows,
}) {
  String day(Object value) => (value as String).substring(0, 10);
  String key(DateTime d) => d.toIso8601String().substring(0, 10);
  final today = DateTime(now.year, now.month, now.day);

  final balance = <int, int>{
    for (final a in accounts) a['id'] as int: a['balance_minor'] as int,
  };
  final changeByDay = <String, Map<int, int>>{};
  for (final row in rows) {
    final type = row['type'] as String;
    final minor = row['amount_minor'] as int;
    final changes = changeByDay.putIfAbsent(day(row['date']!), () => {});
    void move(int id, int delta) => changes[id] = (changes[id] ?? 0) + delta;
    final source = row['account_id'] as int;
    if (type == 'income') {
      move(source, minor);
    } else if (type == 'expense' || type == 'transfer') {
      move(source, -minor);
      final to = LedgerRules.destinationOf(
          type, row['transfer_to_account_id'] as int?, row['note'] as String?);
      if (to != null) move(to, minor);
    }
  }
  void undo(Map<int, int>? changes) => changes?.forEach((id, delta) {
        if (balance.containsKey(id)) balance[id] = balance[id]! - delta;
      });

  bool counts(Map<String, Object?> a, String on) {
    if (a['type'] == 'Credit Card') return false;
    final archived = a['is_archived'] == 1;
    if (on == key(today)) return !archived;
    var from = day(a['created_at']!);
    final first = firstEntryDay[a['id']];
    if (first != null && first.compareTo(from) < 0) from = first;
    if (on.compareTo(from) < 0) return false;
    if (!archived) return true;
    final until = a['archived_at'];
    return until != null && on.compareTo(day(until)) < 0;
  }

  int totalOn(String on) => accounts.fold(
      0, (sum, a) => counts(a, on) ? sum + balance[a['id']]! : sum);

  // Today's point is the current balances; yesterday's excludes today's rows
  // and any dated later.
  final points = [NetWorthPoint(date: now, amount: totalOn(key(today)) / 100)];
  changeByDay.forEach((date, changes) {
    if (date.compareTo(key(today)) >= 0) undo(changes);
  });
  for (var i = 1; i <= 30; i++) {
    final date = DateTime(today.year, today.month, today.day - i);
    final on = key(date);
    points.add(NetWorthPoint(date: date, amount: totalOn(on) / 100));
    undo(changeByDay[on]);
  }
  return points.reversed.toList();
}

class AnalyticsNotifier extends StateNotifier<AnalyticsState> {
  final Ref _ref;

  AnalyticsNotifier(this._ref)
      : super(AnalyticsState(
          monthlyData: [],
          categoryData: [],
          incomeCategoryData: [],
          netWorthData: [],
          isLoading: true,
        )) {
    // Reload analytics when accounts or transactions change
    _ref.listen(accountsProvider.select((state) => state.accounts), (_, __) => refreshAnalytics());
    // Only the ledger rows matter; search text and selection must not recalculate (#69).
    _ref.listen(transactionsProvider.select((state) => state.transactions), (_, __) => refreshAnalytics());
    _ref.listen(debtsProvider.select((state) => state.debts), (_, __) => refreshAnalytics());
    _ref.listen(savingsGoalsProvider.select((state) => state.goals), (_, __) => refreshAnalytics());
    refreshAnalytics();
  }

  Timer? _debounceTimer;

  /// The one health score every screen shows (#66), loading it first if needed.
  Future<double?> loadHealthScore() async {
    if (!state.hasData || state.errorMessage != null) await _executeRefresh();
    return mounted ? state.displayedHealthScore : null;
  }

  void refreshAnalytics() {
    if (_debounceTimer?.isActive ?? false) {
      _debounceTimer!.cancel();
    }
    _debounceTimer = Timer(const Duration(milliseconds: 300), () async {
      await _executeRefresh();
    });
  }

  @override
  void dispose() {
    _debounceTimer?.cancel();
    super.dispose();
  }

  int _refreshGeneration = 0;

  Future<void> _executeRefresh() async {
    // A slower, older refresh must never overwrite a newer result.
    final generation = ++_refreshGeneration;
    try {
      state = state.withStatus(isLoading: true);

      final db = await AppDatabase.instance.database;
      final now = DateTime.now();
      final currentMonth = now.toIso8601String().substring(0, 7);
      final todayStr = now.toIso8601String().substring(0, 10);

      // Query all transaction logs from the last 6 months in a single query
      final sixMonthsAgo = DateTime(now.year, now.month - 5, 1);
      final sixMonthsAgoStr = DateFormat('yyyy-MM-dd').format(sixMonthsAgo);

      final List<Map<String, dynamic>> txRows = await db.rawQuery('''
        SELECT t.id, t.account_id, t.category_id, t.title, ${LedgerRules.amountMinorSql('t')} / 100.0 AS amount, t.type, t.date, t.note, t.recurrence, t.is_private, t.tags, t.parent_id, t.transfer_to_account_id, t.entry_kind, t.created_at,
               c.name as category_name, c.color as category_color, c.type as category_type
        FROM transaction_log t
        INNER JOIN category c ON t.category_id = c.id
        WHERE t.date >= ?
      ''', [sixMonthsAgoStr]);

      // Shared ledger rules: totals use top-level, non-internal rows; category
      // figures use split parts instead of a parent that has parts.
      final splitParents = LedgerRules.splitParentIds(txRows.map((r) => r['parent_id'] as int?));
      bool isInternal(Map<String, dynamic> r) => LedgerRules.isInternal(
          r['type'] as String, r['transfer_to_account_id'] as int?, r['note'] as String?,
          r['entry_kind'] as String?);
      bool countsTotal(Map<String, dynamic> r) => r['parent_id'] == null && !isInternal(r);
      // A part is judged by its parent: the parts of an older split card bill are a card bill too (C7).
      final byId = {for (final r in txRows) r['id']: r};
      bool countsCategory(Map<String, dynamic> r) =>
          !splitParents.contains(r['id']) && !isInternal(byId[r['parent_id']] ?? r);

      final List<Map<String, dynamic>> allCategories = await db.query('category');
      final Map<int, String> categoryNamesMap = {
        for (var cat in allCategories) cat['id'] as int: cat['name'] as String
      };

      // 1. Calculate Summary Cards
      // A. Net worth: account balances, credit cards left out.
      final netWorth = await NetWorth.load(db);
      final totalBalance = netWorth.minor / 100;

      // B. Monthly Income & Expense & C. Today's Income & Expense & D. Today's Major Spending/Income
      double monthlyIncome = 0.0;
      double monthlyExpenses = 0.0;
      double todayIncome = 0.0;
      double todayExpenses = 0.0;

      final Map<String, double> todayExpByCat = {};
      final Map<String, double> todayIncByCat = {};

      for (var row in txRows) {
        final date = row['date'] as String;
        final type = row['type'] as String;
        final amount = (row['amount'] as num).toDouble();
        final catName = row['category_name'] as String;

        final asTotal = countsTotal(row);
        final asCategory = countsCategory(row);
        if (date.startsWith(currentMonth) && asTotal) {
          if (type == 'income') {
            monthlyIncome += amount;
          } else if (type == 'expense') {
            monthlyExpenses += amount;
          }
        }

        if (date.startsWith(todayStr)) {
          if (type == 'income') {
            if (asTotal) todayIncome += amount;
            if (asCategory) todayIncByCat[catName] = (todayIncByCat[catName] ?? 0.0) + amount;
          } else if (type == 'expense') {
            if (asTotal) todayExpenses += amount;
            if (asCategory) todayExpByCat[catName] = (todayExpByCat[catName] ?? 0.0) + amount;
          }
        }
      }

      String todayMajorExpenseCategory = 'None';
      double todayMajorExpenseAmount = 0.0;
      if (todayExpByCat.isNotEmpty) {
        final sorted = todayExpByCat.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
        todayMajorExpenseCategory = sorted.first.key;
        todayMajorExpenseAmount = sorted.first.value;
      }

      String todayMajorIncomeCategory = 'None';
      double todayMajorIncomeAmount = 0.0;
      if (todayIncByCat.isNotEmpty) {
        final sorted = todayIncByCat.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
        todayMajorIncomeCategory = sorted.first.key;
        todayMajorIncomeAmount = sorted.first.value;
      }

      // 2. Fetch Bar Chart (Income vs Expense last 6 months)
      final List<MonthlyComparison> monthlyData = [];
      for (int i = 5; i >= 0; i--) {
        final targetMonth = DateTime(now.year, now.month - i, 1);
        final targetMonthStr = DateFormat('yyyy-MM').format(targetMonth);
        final label = DateFormat('MMM').format(targetMonth);

        double inc = 0.0;
        double exp = 0.0;
        for (var row in txRows) {
          final date = row['date'] as String;
          if (date.startsWith(targetMonthStr) && countsTotal(row)) {
            final type = row['type'] as String;
            final amount = (row['amount'] as num).toDouble();
            if (type == 'income') {
              inc += amount;
            } else if (type == 'expense') {
              exp += amount;
            }
          }
        }
        monthlyData.add(MonthlyComparison(month: label, income: inc, expense: exp));
      }

      // 3. Fetch Category Spending for current month
      final Map<int, Map<String, dynamic>> expenseAgg = {};
      final Map<int, Map<String, dynamic>> incomeAgg = {};
      final Map<int, Map<String, dynamic>> personExpenseAgg = {};
      final Map<int, Map<String, dynamic>> personIncomeAgg = {};

      double totalExpenseSum = 0.0;
      double totalIncomeSum = 0.0;
      double totalPersonExpenseSum = 0.0;
      double totalPersonIncomeSum = 0.0;

      for (var row in txRows) {
        final date = row['date'] as String;
        if (date.startsWith(currentMonth) && countsCategory(row)) {
          final type = row['type'] as String;
          final amount = (row['amount'] as num).toDouble();
          final catId = row['category_id'] as int;
          final catName = row['category_name'] as String;
          final catColor = row['category_color'] as String;
          final catType = row['category_type'] as String? ?? 'both';

          if (type == 'expense') {
            if (catType == 'person') {
              personExpenseAgg.putIfAbsent(catId, () => {'name': catName, 'color': catColor, 'total': 0.0});
              personExpenseAgg[catId]!['total'] = (personExpenseAgg[catId]!['total'] as double) + amount;
              totalPersonExpenseSum += amount;
            } else {
              expenseAgg.putIfAbsent(catId, () => {'name': catName, 'color': catColor, 'total': 0.0});
              expenseAgg[catId]!['total'] = (expenseAgg[catId]!['total'] as double) + amount;
              totalExpenseSum += amount;
            }
          } else if (type == 'income') {
            if (catType == 'person') {
              personIncomeAgg.putIfAbsent(catId, () => {'name': catName, 'color': catColor, 'total': 0.0});
              personIncomeAgg[catId]!['total'] = (personIncomeAgg[catId]!['total'] as double) + amount;
              totalPersonIncomeSum += amount;
            } else {
              incomeAgg.putIfAbsent(catId, () => {'name': catName, 'color': catColor, 'total': 0.0});
              incomeAgg[catId]!['total'] = (incomeAgg[catId]!['total'] as double) + amount;
              totalIncomeSum += amount;
            }
          }
        }
      }

      final List<CategorySpending> categoryData = [];
      final sortedExpense = expenseAgg.entries.toList()..sort((a, b) => (b.value['total'] as num).compareTo(a.value['total'] as num));
      for (var entry in sortedExpense) {
        final double amount = entry.value['total'] as double;
        final double pct = totalExpenseSum > 0 ? (amount / totalExpenseSum) * 100 : 0.0;
        categoryData.add(CategorySpending(
          categoryName: entry.value['name'] as String,
          amount: amount,
          percentage: pct,
          colorHex: entry.value['color'] as String,
        ));
      }

      final List<CategorySpending> incomeCategoryData = [];
      final sortedIncome = incomeAgg.entries.toList()..sort((a, b) => (b.value['total'] as num).compareTo(a.value['total'] as num));
      for (var entry in sortedIncome) {
        final double amount = entry.value['total'] as double;
        final double pct = totalIncomeSum > 0 ? (amount / totalIncomeSum) * 100 : 0.0;
        incomeCategoryData.add(CategorySpending(
          categoryName: entry.value['name'] as String,
          amount: amount,
          percentage: pct,
          colorHex: entry.value['color'] as String,
        ));
      }

      final List<CategorySpending> personCategoryData = [];
      final sortedPersonExpense = personExpenseAgg.entries.toList()..sort((a, b) => (b.value['total'] as num).compareTo(a.value['total'] as num));
      for (var entry in sortedPersonExpense) {
        final double amount = entry.value['total'] as double;
        final double pct = totalPersonExpenseSum > 0 ? (amount / totalPersonExpenseSum) * 100 : 0.0;
        personCategoryData.add(CategorySpending(
          categoryName: entry.value['name'] as String,
          amount: amount,
          percentage: pct,
          colorHex: entry.value['color'] as String,
        ));
      }

      final List<CategorySpending> personIncomeCategoryData = [];
      final sortedPersonIncome = personIncomeAgg.entries.toList()..sort((a, b) => (b.value['total'] as num).compareTo(a.value['total'] as num));
      for (var entry in sortedPersonIncome) {
        final double amount = entry.value['total'] as double;
        final double pct = totalPersonIncomeSum > 0 ? (amount / totalPersonIncomeSum) * 100 : 0.0;
        personIncomeCategoryData.add(CategorySpending(
          categoryName: entry.value['name'] as String,
          amount: amount,
          percentage: pct,
          colorHex: entry.value['color'] as String,
        ));
      }

      // 4. Net Worth Trend Line (last 30 days), from the database: the loaded
      // transaction list also holds split parts.
      final transactions = _ref.read(transactionsProvider).transactions;
      final netWorthRows = await db.query('transaction_log',
          columns: [
            'account_id', 'type', 'date', 'note', 'transfer_to_account_id',
            '${LedgerRules.amountMinorSql('transaction_log')} AS amount_minor',
          ],
          where: 'parent_id IS NULL AND date >= ?',
          whereArgs: [DateTime(now.year, now.month, now.day - 31).toIso8601String().substring(0, 10)]);
      final firstEntries = await db.rawQuery('''
        SELECT id, MIN(date) AS first FROM (
          SELECT account_id AS id, date FROM transaction_log WHERE parent_id IS NULL
          UNION ALL
          SELECT transfer_to_account_id, date FROM transaction_log
          WHERE parent_id IS NULL AND transfer_to_account_id IS NOT NULL
        ) GROUP BY id''');
      final sortedNetWorth = netWorthSeries(
        now: now,
        accounts: await db.query('account',
            columns: ['id', 'type', 'balance_minor', 'is_archived', 'archived_at', 'created_at']),
        firstEntryDay: {
          for (final r in firstEntries) r['id'] as int: (r['first'] as String).substring(0, 10),
        },
        rows: netWorthRows,
      );

      // Update Home Screen Widget
      try {
        final profile = _ref.read(authProvider).profile;
        // Without a profile, leave the widget as the eraser cleared it.
        if (profile != null) {
          final currency = profile.preferredCurrency;
          final todaySpendStr = CurrencyFormatter.format(todayExpenses, currency);
          final todayIncomeStr = CurrencyFormatter.format(todayIncome, currency);

          await HomeWidget.saveWidgetData<String>('net_worth', '••••••');
          await HomeWidget.saveWidgetData<String>('today_spend', todaySpendStr);
          await HomeWidget.saveWidgetData<String>('today_spend_date', now.toIso8601String().substring(0, 10));
          await HomeWidget.saveWidgetData<String>('today_income', todayIncomeStr);
          await HomeWidget.updateWidget(
            name: 'MoneyWidgetProvider',
            qualifiedAndroidName: AppConstants.widgetProviderClass,
          );
        }
      } catch (_) {}

      // E. Calculate Category Trends
      final ninetyDaysAgo = now.subtract(const Duration(days: 90));

      final Map<int, double> rollingSpendMap = {};
      final Map<int, Map<String, double>> historyByCatAndMonth = {};
      // What the finished months had spent by today's day of the month, per category (AN-06).
      final Map<int, double> historyByThisDay = {};
      // This month's spending already entered for later days, per category (FR-1).
      final Map<int, double> laterThisMonth = {};

      for (var row in txRows) {
        final dateStr = row['date'] as String;
        // An entry dated after today has not happened yet; a time part on today's date is fine (MISS-2).
        if (dateStr.substring(0, 10).compareTo(todayStr) > 0) {
          if (dateStr.startsWith(currentMonth) && row['type'] == 'expense' && countsCategory(row)) {
            final catId = row['category_id'] as int;
            laterThisMonth[catId] = (laterThisMonth[catId] ?? 0.0) + (row['amount'] as num).toDouble();
          }
          continue;
        }
        final date = DateTime.tryParse(dateStr) ?? now;
        final catId = row['category_id'] as int;
        final amount = (row['amount'] as num).toDouble();
        final type = row['type'] as String;
        final catType = row['category_type'] as String? ?? 'both';

        if (type == 'expense' && catType != 'person' && countsCategory(row)) {
          if (date.isAfter(ninetyDaysAgo)) {
            rollingSpendMap[catId] = (rollingSpendMap[catId] ?? 0.0) + amount;
          }

          if (!dateStr.startsWith(currentMonth)) {
            final monthStr = dateStr.substring(0, 7);
            historyByCatAndMonth.putIfAbsent(catId, () => {});
            historyByCatAndMonth[catId]![monthStr] = (historyByCatAndMonth[catId]![monthStr] ?? 0.0) + amount;
            if (date.day <= now.day) historyByThisDay[catId] = (historyByThisDay[catId] ?? 0.0) + amount;
          }
        }
      }

      final Map<int, double> categoryHistoricalAverage = {};
      final Map<String, List<double>> categoryMonthlyHistories = {};
      final Map<String, double> lastMonthByCategory = {};

      final completedMonths = AiAnalyst.completedMonths(
          txRows.map((r) => (r['date'] as String).substring(0, 7)), currentMonth);
      historyByCatAndMonth.forEach((catId, monthMap) {
        if (monthMap.isNotEmpty) {
          final catName = categoryNamesMap[catId] ?? 'Category';
          final series = [for (final m in completedMonths) monthMap[m] ?? 0.0];
          // Every finished month counts, one without spending as zero (AN-11).
          if (series.isNotEmpty) categoryHistoricalAverage[catId] = series.reduce((a, b) => a + b) / series.length;
          if (series.length >= 2) {
            categoryMonthlyHistories[catName] = series;
            lastMonthByCategory[catName] = series.last;
          }
        }
      });

      final Map<int, double> currentMonthSpendMap = {};
      expenseAgg.forEach((catId, map) {
        currentMonthSpendMap[catId] = map['total'] as double;
      });
      personExpenseAgg.forEach((catId, map) {
        currentMonthSpendMap[catId] = map['total'] as double;
      });

      final List<CategoryTrend> categoryTrendsList = [];
      final int elapsedDays = now.day;
      final int totalDaysInMonth = DateTime(now.year, now.month + 1, 0).day;
      final double elapsedDaysSafe = elapsedDays > 0 ? elapsedDays.toDouble() : 1.0;

      for (var cat in allCategories) {
        final catId = cat['id'] as int;
        final catName = cat['name'] as String;
        final catType = cat['type'] as String? ?? 'both';
        if (catType == 'person') continue;

        final curSpend = currentMonthSpendMap[catId] ?? 0.0;
        final rollingAvg = (rollingSpendMap[catId] ?? 0.0) / 3.0;
        final histAvg = categoryHistoricalAverage[catId] ?? 0.0;
        // Spent so far plus what a finished month went on to spend after this day of it, so
        // rent paid on the 1st is not multiplied by the days in the month. Without a finished
        // month this month's pace is all there is (AN-06). A bill already entered for a later
        // day stands in for that rest, not on top of it, as monthEndSpendMinor counts it (FR-1).
        final later = laterThisMonth[catId] ?? 0.0;
        final soFar = curSpend - later;
        final projected = completedMonths.isEmpty
            ? math.max((soFar / elapsedDaysSafe) * totalDaysInMonth, curSpend)
            : soFar + math.max(later, histAvg - (historyByThisDay[catId] ?? 0.0) / completedMonths.length);

        categoryTrendsList.add(CategoryTrend(
          categoryId: catId,
          categoryName: catName,
          monthlyAverage: histAvg,
          threeMonthRollingAverage: rollingAvg,
          projectedMonthEnd: projected,
          currentMonthSpend: curSpend,
        ));
      }

      final profile = _ref.read(authProvider).profile;
      final currency = profile?.preferredCurrency ?? 'USD';

      // Compute AI/ML metrics
      final completedHistory = monthlyData.sublist(monthlyData.length - 1 - completedMonths.length, monthlyData.length - 1);
      // The score reads finished months, so it does not sink every month until payday;
      // without one to read there is only the running month, as in a first month (AN-01).
      final countedMonths = scoredMonths(completedHistory);
      final scoredHistory = countedMonths.isEmpty ? [monthlyData.last] : countedMonths;
      final aiForecast = AiAnalyst.calculateForecast(completedHistory, categoryMonthlyHistories);
      final aiAnomalies = AiAnalyst.detectAnomalies(transactions, categoryNamesMap, currency);

      final List<Map<String, dynamic>> goalsData = await db.query('savings_goal');
      final List<SavingsGoal> goalsList = goalsData.map((map) => SavingsGoal.fromMap(map)).toList();

      // Goal timelines read finished months too: months before the first record and the
      // unfinished month are not savings of zero (AN-04).
      final List<double> monthlySavingsHistory = scoredHistory.map((e) => e.income - e.expense).toList();
      final averageSavingsVelocity = goalSavingsVelocity(completedHistory, monthlyData);
      final aiGoalProjections = AiAnalyst.projectSavingsTimeline(goalsList, averageSavingsVelocity, monthlySavingsHistory);

      final aiRecommendations = AiAnalyst.generateRecommendations(
        transactions, 
        aiForecast.categoryForecasts, 
        monthlyIncome > 0 ? ((monthlyIncome - monthlyExpenses) / monthlyIncome * 100) : null,
        currency,
        lastMonthByCategory: lastMonthByCategory,
      );

      final anomalyCount = aiAnomalies.length;
      // Entries, not split parts, and no card payments or transfers (Audit v2 #58).
      final transactionCount = LedgerRules.totalTransactions(transactions).length;
      final last6MonthsIncome = scoredHistory.map((e) => e.income).toList();
      
      // A paid-off debt keeps its row and EMI, but nothing is paid on it any more (AN-09). A debt
      // linked to an active account owes what that account owes, as the Debts page reads it (FR-2).
      final List<Map<String, dynamic>> debtData = await db.rawQuery('''
        SELECT SUM(d.monthly_payment) AS total FROM debt_loan d
        LEFT JOIN account a ON a.id = d.linked_account_id AND a.is_archived = 0
        WHERE CASE WHEN a.id IS NULL THEN d.balance_minor > 0 ELSE a.balance_minor < 0 END''');
      final debtPayments = debtData.isNotEmpty ? (debtData.first['total'] as num?)?.toDouble() ?? 0.0 : 0.0;

      // Savings and Investments budgets are money set aside, so going past them is not
      // overspending, as on the Money Map (#31, MISS-1).
      final List<Map<String, dynamic>> budgetsData = await db.rawQuery('''
        SELECT b.limit_amount, ${LedgerRules.budgetSpentMinor('b', 'c')} / 100.0 AS spent,
          ${LedgerRules.isOverallCap('c')} AS is_overall
        FROM budget b LEFT JOIN category c ON c.id = b.category_id WHERE b.month = ?
          AND COALESCE(b.group_name, '') NOT IN (${savingsBudgetGroups.map((_) => '?').join(', ')})
      ''', [currentMonth, ...savingsBudgetGroups]);
      double totalBudgetLimits = 0.0;
      double exceededAmount = 0.0;
      double? capLimit;
      double capOver = 0.0;
      for (var b in budgetsData) {
        final limit = (b['limit_amount'] as num).toDouble();
        final spend = (b['spent'] as num).toDouble();
        if (b['is_overall'] == 1) {
          capLimit = limit;
          capOver = spend - limit;
          continue;
        }
        totalBudgetLimits += limit;
        if (spend > limit) {
          exceededAmount += (spend - limit);
        }
      }
      // The overall cap holds the category budgets' spending, so when it is set the month is
      // measured on it, and an overspend inside it counts once, as the budget analyzer does (FR-4).
      if (capLimit != null && capLimit > 0) {
        totalBudgetLimits = capLimit;
        if (capOver > exceededAmount) exceededAmount = capOver;
      }
      final budgetCompliance = totalBudgetLimits > 0 
          ? ((totalBudgetLimits - exceededAmount) / totalBudgetLimits * 100).clamp(0.0, 100.0) 
          : 100.0;

      // Without a single income or expense entry there is nothing to score.
      final healthScore = !txRows.any(countsTotal) ? null : FinancialHealthCalculator.calculate(
        monthlyIncome: scoredHistory.last.income,
        monthlyExpense: scoredHistory.last.expense,
        budgetCompliance: budgetCompliance,
        debtPayments: debtPayments,
        last6MonthsIncome: last6MonthsIncome,
        anomalyCount: anomalyCount,
        transactionCount: transactionCount,
      );

      if (!mounted || generation != _refreshGeneration) return;
      if (healthScore != null) await HealthScoreService.instance.recordScore(healthScore);
      if (!mounted || generation != _refreshGeneration) return;

      state = AnalyticsState(
        monthlyData: monthlyData,
        completedHistory: completedHistory,
        categoryData: categoryData,
        incomeCategoryData: incomeCategoryData,
        personCategoryData: personCategoryData,
        personIncomeCategoryData: personIncomeCategoryData,
        netWorthData: sortedNetWorth,
        categoryTrends: categoryTrendsList,
        totalBalance: totalBalance,
        monthlyIncome: monthlyIncome,
        monthlyExpenses: monthlyExpenses,
        netSavings: monthlyIncome - monthlyExpenses,
        todayIncome: todayIncome,
        todayExpenses: todayExpenses,
        todayMajorExpenseCategory: todayMajorExpenseCategory,
        todayMajorExpenseAmount: todayMajorExpenseAmount,
        todayMajorIncomeCategory: todayMajorIncomeCategory,
        todayMajorIncomeAmount: todayMajorIncomeAmount,
        healthScore: healthScore,
        budgetCompliance: budgetCompliance,
        aiForecast: aiForecast,
        aiAnomalies: aiAnomalies,
        aiGoalProjections: aiGoalProjections,
        aiRecommendations: aiRecommendations,
        isLoading: false,
        hasData: true,
      );
    } catch (e, stack) {
      AppLogger.w('Analytics refresh failed', error: e, tag: 'Analytics');
      debugPrintStack(stackTrace: stack, maxFrames: 8);
      if (!mounted || generation != _refreshGeneration) return;
      state = state.withStatus(
          isLoading: false, errorMessage: 'Your figures could not be loaded.');
    }
  }
}

final analyticsProvider = StateNotifierProvider<AnalyticsNotifier, AnalyticsState>((ref) {
  return AnalyticsNotifier(ref);
});
