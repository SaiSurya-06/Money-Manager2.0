import '../core/finance/net_worth.dart';
import 'debts_provider.dart';
import 'savings_goals_provider.dart';
import 'dart:async';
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
  final double monthlyAverage; // Historical monthly average (up to 6 months)
  final double threeMonthRollingAverage; // Last 90 days divided by 3
  final double projectedMonthEnd; // Projected total for current month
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
        aiForecast: aiForecast,
        aiAnomalies: aiAnomalies,
        aiGoalProjections: aiGoalProjections,
        aiRecommendations: aiRecommendations,
        isLoading: isLoading,
        errorMessage: errorMessage,
        hasData: hasData,
      );
}

/// Balance of all non-card accounts at the end of each of the last 31 days,
/// oldest first, rebuilt backwards from [currentMinor] (#28). [rows] are
/// top-level ledger rows.
List<NetWorthPoint> netWorthSeries({
  required DateTime now,
  required int currentMinor,
  required Set<int> countedAccountIds,
  required Set<String> neutralNotes,
  required List<Map<String, Object?>> rows,
}) {
  final changeByDay = <String, int>{};
  for (final row in rows) {
    final type = row['type'] as String;
    final minor = row['amount_minor'] as int;
    final note = row['note'] as String?;
    final to = LedgerRules.destinationOf(type, row['transfer_to_account_id'] as int?, note);
    final sourceCounts = countedAccountIds.contains(row['account_id'] as int);
    var change = 0;
    if (LedgerRules.isInternal(type, row['transfer_to_account_id'] as int?, note)) {
      if (to == null) continue;
      if (sourceCounts) change -= minor;
      if (countedAccountIds.contains(to)) change += minor;
    } else {
      final signed = type == 'income' ? minor : (type == 'expense' ? -minor : 0);
      if (neutralNotes.contains(note)) {
        // The goal or debt side always counts, so the row only nets to zero
        // while its account counts too.
        if (!sourceCounts) change = -signed;
      } else if (sourceCounts) {
        change = signed;
      }
    }
    final day = (row['date'] as String).substring(0, 10);
    changeByDay[day] = (changeByDay[day] ?? 0) + change;
  }

  String key(DateTime d) => d.toIso8601String().substring(0, 10);
  final today = DateTime(now.year, now.month, now.day);
  final points = [NetWorthPoint(date: now, amount: currentMinor / 100)];
  // Rows dated after today are already in the current balance.
  var balance = currentMinor;
  changeByDay.forEach((day, change) {
    if (day.compareTo(key(today)) > 0) balance -= change;
  });
  for (var i = 0; i < 30; i++) {
    balance -= changeByDay[key(DateTime(today.year, today.month, today.day - i))] ?? 0;
    points.add(NetWorthPoint(
        date: DateTime(today.year, today.month, today.day - i - 1), amount: balance / 100));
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
    _ref.listen(transactionsProvider, (_, __) => refreshAnalytics());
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

  Future<void> _executeRefresh() async {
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
        SELECT t.id, t.account_id, t.category_id, t.title, ${LedgerRules.amountMinorSql('t')} / 100.0 AS amount, t.type, t.date, t.note, t.recurrence, t.is_private, t.tags, t.parent_id, t.transfer_to_account_id, t.created_at,
               c.name as category_name, c.color as category_color, c.type as category_type
        FROM transaction_log t
        INNER JOIN category c ON t.category_id = c.id
        WHERE t.date >= ?
      ''', [sixMonthsAgoStr]);

      // Shared ledger rules: totals use top-level, non-internal rows; category
      // figures use split parts instead of a parent that has parts.
      final splitParents = LedgerRules.splitParentIds(txRows.map((r) => r['parent_id'] as int?));
      bool isInternal(Map<String, dynamic> r) => LedgerRules.isInternal(
          r['type'] as String, r['transfer_to_account_id'] as int?, r['note'] as String?);
      bool countsTotal(Map<String, dynamic> r) => r['parent_id'] == null && !isInternal(r);
      bool countsCategory(Map<String, dynamic> r) => !splitParents.contains(r['id']) && !isInternal(r);

      final List<Map<String, dynamic>> allCategories = await db.query('category');
      final Map<int, String> categoryNamesMap = {
        for (var cat in allCategories) cat['id'] as int: cat['name'] as String
      };

      // 1. Calculate Summary Cards
      // A. Net worth: assets minus liabilities (#66).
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
      final sortedExpense = expenseAgg.entries.toList()..sort((a, b) => b.value['total'].compareTo(a.value['total']));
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
      final sortedIncome = incomeAgg.entries.toList()..sort((a, b) => b.value['total'].compareTo(a.value['total']));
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
      final sortedPersonExpense = personExpenseAgg.entries.toList()..sort((a, b) => b.value['total'].compareTo(a.value['total']));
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
      final sortedPersonIncome = personIncomeAgg.entries.toList()..sort((a, b) => b.value['total'].compareTo(a.value['total']));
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
      final sortedNetWorth = netWorthSeries(
        now: now,
        currentMinor: netWorth.minor,
        countedAccountIds: {for (final acc in netWorth.accounts) acc.id!},
        neutralNotes: netWorth.neutralNotes,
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

      for (var row in txRows) {
        final dateStr = row['date'] as String;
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
          final sum = monthMap.values.reduce((a, b) => a + b);
          categoryHistoricalAverage[catId] = sum / monthMap.length;

          final catName = categoryNamesMap[catId] ?? 'Category';
          final series = [for (final m in completedMonths) monthMap[m] ?? 0.0];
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
        final projected = (curSpend / elapsedDaysSafe) * totalDaysInMonth;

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
      final aiForecast = AiAnalyst.calculateForecast(completedHistory, categoryMonthlyHistories);
      final aiAnomalies = AiAnalyst.detectAnomalies(transactions, categoryNamesMap, currency);

      final List<Map<String, dynamic>> goalsData = await db.query('savings_goal');
      final List<SavingsGoal> goalsList = goalsData.map((map) => SavingsGoal.fromMap(map)).toList();

      double averageSavingsVelocity = 0.0;
      if (monthlyData.isNotEmpty) {
        int count = 0;
        double savingsSum = 0.0;
        for (int i = monthlyData.length - 1; i >= 0 && count < 3; i--) {
          savingsSum += (monthlyData[i].income - monthlyData[i].expense);
          count++;
        }
        if (count > 0) {
          averageSavingsVelocity = savingsSum / count;
        }
      }
      
      final List<double> monthlySavingsHistory = monthlyData.map((e) => e.income - e.expense).toList();
      final aiGoalProjections = AiAnalyst.projectSavingsTimeline(goalsList, averageSavingsVelocity, monthlySavingsHistory);

      final aiRecommendations = AiAnalyst.generateRecommendations(
        transactions, 
        aiForecast.categoryForecasts, 
        monthlyIncome > 0 ? ((monthlyIncome - monthlyExpenses) / monthlyIncome * 100) : null,
        currency,
        lastMonthByCategory: lastMonthByCategory,
      );

      final anomalyCount = aiAnomalies.length;
      final transactionCount = transactions.length;
      final last6MonthsIncome = monthlyData.map((e) => e.income).toList();
      
      final List<Map<String, dynamic>> debtData = await db.rawQuery("SELECT SUM(monthly_payment) as total FROM debt_loan");
      final debtPayments = debtData.isNotEmpty ? (debtData.first['total'] as num?)?.toDouble() ?? 0.0 : 0.0;

      final List<Map<String, dynamic>> budgetsData = await db.rawQuery('''
        SELECT b.limit_amount, COALESCE((SELECT SUM(r.amount_minor) / 100.0
          FROM ${LedgerRules.categoryRows} r
          WHERE ${LedgerRules.budgetSpending('r')} AND r.category_id = b.category_id
            AND strftime('%Y-%m', r.date) = b.month), 0) AS spent
        FROM budget b WHERE b.month = ?
      ''', [currentMonth]);
      double totalBudgetLimits = 0.0;
      double exceededAmount = 0.0;
      for (var b in budgetsData) {
        final limit = (b['limit_amount'] as num).toDouble();
        final spend = (b['spent'] as num).toDouble();
        totalBudgetLimits += limit;
        if (spend > limit) {
          exceededAmount += (spend - limit);
        }
      }
      final budgetCompliance = totalBudgetLimits > 0 
          ? ((totalBudgetLimits - exceededAmount) / totalBudgetLimits * 100).clamp(0.0, 100.0) 
          : 100.0;

      // Without a single income or expense entry there is nothing to score.
      final healthScore = !txRows.any(countsTotal) ? null : FinancialHealthCalculator.calculate(
        monthlyIncome: monthlyIncome,
        monthlyExpense: monthlyExpenses,
        budgetCompliance: budgetCompliance,
        debtPayments: debtPayments,
        last6MonthsIncome: last6MonthsIncome,
        anomalyCount: anomalyCount,
        transactionCount: transactionCount,
      );

      if (healthScore != null) await HealthScoreService.instance.recordScore(healthScore);

      state = AnalyticsState(
        monthlyData: monthlyData,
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
      if (!mounted) return;
      state = state.withStatus(
          isLoading: false, errorMessage: 'Your figures could not be loaded.');
    }
  }
}

final analyticsProvider = StateNotifierProvider<AnalyticsNotifier, AnalyticsState>((ref) {
  return AnalyticsNotifier(ref);
});
