import '../../providers/planning_state_provider.dart';
import '../../core/database/database.dart';
import '../../core/analytics/daily_budget_calculator.dart';
import '../../core/database/daos/budget_dao.dart';
import '../../models/budget.dart';
import '../../core/finance/ledger_rules.dart';
import '../../widgets/common/analytics_load_guard.dart';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import '../../providers/analytics_provider.dart';
import '../../providers/transactions_provider.dart' hide DateTimeRange;
import '../../providers/savings_goals_provider.dart';
import '../../providers/categories_provider.dart';
import '../../providers/budgets_provider.dart';
import '../../providers/monthly_budget_summary_provider.dart';
import '../../providers/accounts_provider.dart';
import '../../models/category.dart';
import '../../models/transaction.dart';
import '../../widgets/common/icon_tile.dart';
import '../../widgets/common/page_hero.dart';
import 'dart:ui' as ui;
import 'package:flutter/rendering.dart';
import '../../core/utils/motion.dart';

import 'widgets/overview_tab.dart';
import 'widgets/charts_tab.dart';
import 'widgets/budgets_tab.dart';
import 'widgets/projections_tab.dart';
import 'widgets/merchants_tags_tab.dart';
import 'widgets/monthly_reports_tab.dart';
import 'widgets/trends_tab.dart';
import 'widgets/lifestyle_inflation_tab.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common/picker_theme.dart';

class DerivedAnalyticsValues {
  final double? healthScore;
  final double dailyBurnRate;
  final double projectedMonthEndBalance;
  final double runwayDays;
  final double safeToSpendToday;
  /// Whether a budget or plan sets this month's limit, and whether [safeToSpendToday] is below today's own
  /// allowance because of spending recorded for later this month.
  final bool hasSpendingLimit;
  final bool safeToSpendCapped;
  final double velocity;
  final double acceleration;
  final String velocityTrendText;
  final double budgetCompliance;
  final double monthlyIncome;
  final double monthlyExpense;
  final double spendThisYearMonth;
  final double spendLastYearMonth;
  final double spendTwoYearsAgoMonth;
  /// This month and last month from the 1st up to today's day of the month (AN-03).
  final ({double income, double expense}) thisMonthSoFar;
  final ({double income, double expense}) lastMonthSoFar;
  /// The ledger within the chosen date range. Only Merchants & Tags and Trends read it (AN-02).
  final List<Transaction> filteredTransactions;
  final List<Transaction> thisMonthTxs;
  final Map<int, Category> categoryMap;
  final Map<int, String> categoryNames;
  final double totalBalance;
  /// Spendable money: active accounts other than cards. Runway uses this.
  final double cashBalance;
  /// What [cashBalance] held on the 1st, before this month's entries: the waterfall's start (AN-12).
  final double cashAtMonthStart;
  /// The days [dailyBurnRate] is averaged over: 30, or fewer when the ledger is younger (AN-06).
  final int burnRateDays;
  final int daysRemaining;
  final int daysInMonth;
  final Map<int, double> currentCategorySpends;

  DerivedAnalyticsValues({
    required this.healthScore,
    required this.dailyBurnRate,
    required this.projectedMonthEndBalance,
    required this.runwayDays,
    required this.safeToSpendToday,
    required this.hasSpendingLimit,
    required this.safeToSpendCapped,
    required this.velocity,
    required this.acceleration,
    required this.velocityTrendText,
    required this.budgetCompliance,
    required this.monthlyIncome,
    required this.monthlyExpense,
    required this.spendThisYearMonth,
    required this.spendLastYearMonth,
    required this.spendTwoYearsAgoMonth,
    required this.thisMonthSoFar,
    required this.lastMonthSoFar,
    required this.filteredTransactions,
    required this.thisMonthTxs,
    required this.categoryMap,
    required this.categoryNames,
    required this.totalBalance,
    required this.cashBalance,
    required this.cashAtMonthStart,
    required this.burnRateDays,
    required this.daysRemaining,
    required this.daysInMonth,
    required this.currentCategorySpends,
  });
}

/// Income and spending of the month [monthsBack] months before [now]'s, from its 1st up to
/// [now]'s day of the month, so a month still running is set against the same days of an
/// earlier one, not all of it. An entry dated later, such as a bill logged early, has not
/// happened yet (AN-03).
@visibleForTesting
({double income, double expense}) monthSoFar(Iterable<Transaction> ledger, DateTime now, int monthsBack) {
  final month = DateTime(now.year, now.month - monthsBack);
  var income = 0.0;
  var expense = 0.0;
  for (final tx in LedgerRules.totalTransactions(ledger)) {
    if (tx.date.year != month.year || tx.date.month != month.month || tx.date.day > now.day) continue;
    if (tx.type == 'income') income += tx.amount;
    if (tx.type == 'expense') expense += tx.amount;
  }
  return (income: income, expense: expense);
}

/// Spending per day over the 30 days up to [now], today included, and the days divided by:
/// fewer when the ledger's first entry is more recent, so a young ledger is not understated.
/// Rent paid on the 1st is then one month's bill, not the daily rate (AN-06).
@visibleForTesting
({double perDay, int days}) recentDailySpend(List<Transaction> ledger, DateTime now) {
  if (ledger.isEmpty) return (perDay: 0.0, days: 0);
  final first = ledger.map((tx) => tx.date).reduce((a, b) => a.isBefore(b) ? a : b);
  final today = DateTime.utc(now.year, now.month, now.day);
  final since = today.difference(DateTime.utc(first.year, first.month, first.day)).inDays + 1;
  final days = since < 30 ? since : 30;
  if (days <= 0) return (perDay: 0.0, days: 0);
  final from = DateTime(now.year, now.month, now.day - days + 1);
  final until = DateTime(now.year, now.month, now.day + 1);
  final spent = LedgerRules.totalTransactions(ledger)
      .where((tx) => tx.type == 'expense' && !tx.date.isBefore(from) && tx.date.isBefore(until))
      .fold(0.0, (sum, tx) => sum + tx.amount);
  return (perDay: spent / days, days: days);
}

/// This month's budgets and spending limit, whatever month the Money Map is browsing, by the Money Map's
/// rule ([moneyMapLimitMinor]).
final currentMonthBudgetsProvider =
    FutureProvider<({List<Budget> budgets, int limitMinor})>((ref) async {
  ref.watch(budgetsProvider.select((s) => s.budgets));
  ref.watch(planningStateProvider);
  final month = DateTime.now().toIso8601String().substring(0, 7);
  final budgets = await BudgetDao().getBudgetsForMonth(month);
  final db = await AppDatabase.instance.database;
  final row = (await db.query('planning_meta', where: 'month = ?', whereArgs: [month])).firstOrNull;
  final stored = row?['estimated_income_minor'] as int? ?? 0;
  final income = row == null ? 0 : stored != 0 ? stored : ((row['estimated_income'] as num) * 100).round();
  return (
    budgets: budgets,
    limitMinor: moneyMapLimitMinor(budgets,
        planIncomeMinor: income,
        needsPct: (row?['needs_pct'] as num?)?.toDouble() ?? 0,
        wantsPct: (row?['wants_pct'] as num?)?.toDouble() ?? 0,
        planCompleted: row?['is_completed'] == 1),
  );
});

/// Safe to Spend Today, the figure the Money Map shows for today, capped by spending dated later this month,
/// so Trend Analytics, the Money Map and the Dashboard agree (#68). An overspent day stays negative (MISS-3);
/// with no limit set there is no allowance to be over, so it stays 0. [capped] when spending dated later this
/// month leaves less than today's own allowance.
final safeToSpendTodayProvider = Provider<({double amount, bool hasLimit, bool capped})>((ref) {
  final transactions = ref.watch(transactionsProvider.select((s) => s.transactions));
  final thisMonth = ref.watch(currentMonthBudgetsProvider).valueOrNull;
  final now = DateTime.now();
  final limitMinor = thisMonth?.limitMinor ?? 0;
  final day = DailySpendingCalculator.calculate(
    year: now.year,
    month: now.month,
    monthlyBudgetMinor: limitMinor,
    transactions: moneyMapSpending(thisMonth?.budgets ?? const <Budget>[], transactions),
  );
  return (
    amount: day.today == null || limitMinor <= 0 ? 0.0 : day.safeTodayMinor! / 100,
    hasLimit: limitMinor > 0,
    capped: day.today != null && day.safeTodayMinor! < day.today!.remainingMinor,
  );
});

final analyticsDateRangeProvider = StateProvider<DateTimeRange?>((ref) => null);

final derivedAnalyticsProvider = Provider<DerivedAnalyticsValues>((ref) {
  final analyticsState = ref.watch(analyticsProvider);
  final categoriesState = ref.watch(categoriesProvider);
  final transactionsState = ref.watch(transactionsProvider);
  final accountsState = ref.watch(accountsProvider);
  final selectedRange = ref.watch(analyticsDateRangeProvider);

  final transactions = transactionsState.transactions;
  final categories = categoriesState.categories;
  final totalBalance = ref.watch(activeNetWorthMinorProvider) / 100;
  final cashAccounts = accountsState.accounts.where((a) => !a.isArchived && a.type != 'Credit Card');
  final cashBalance = cashAccounts.fold(0.0, (sum, a) => sum + a.balance);

  final Map<int, Category> categoryMap = {
    for (var cat in categories) cat.id ?? 0: cat
  };
  final Map<int, String> categoryNames = {
    for (var cat in categories) cat.id ?? 0: cat.name
  };

  final now = DateTime.now();
  final currentYear = now.year;
  final currentMonth = now.month;

  // Filter transactions by custom date range if selected
  var displayTransactions = transactions;
  if (selectedRange != null) {
    displayTransactions = transactions.where((tx) =>
        tx.date.isAfter(selectedRange.start.subtract(const Duration(seconds: 1))) &&
        tx.date.isBefore(selectedRange.end.add(const Duration(days: 1)))).toList();
  }

  // This month's figures never follow the range: only Merchants & Tags and Trends do (AN-02).
  final thisMonthTxs = transactions.where((tx) =>
      tx.date.year == currentYear && tx.date.month == currentMonth).toList();

  // The spendable accounts on the 1st: today's balances with every top-level row dated this
  // month or later undone, as netWorthSeries does. Card purchases never left them, while card
  // bills and goal moves did, so income and spending alone give the wrong start (AN-12).
  // Projected repeats (negative ids) never touched a balance.
  final cashIds = {for (final a in cashAccounts) if (a.id != null) a.id!};
  final monthStart = DateTime(currentYear, currentMonth);
  var sinceMonthStartMinor = 0;
  for (final tx in transactions) {
    if (tx.parentId != null || (tx.id ?? 0) < 0 || tx.date.isBefore(monthStart)) continue;
    final minor = tx.amountMinorUnits;
    if (tx.type == 'income') {
      if (cashIds.contains(tx.accountId)) sinceMonthStartMinor += minor;
    } else if (tx.type == 'expense' || tx.type == 'transfer') {
      if (cashIds.contains(tx.accountId)) sinceMonthStartMinor -= minor;
      if (cashIds.contains(tx.effectiveDestinationAccountId)) sinceMonthStartMinor += minor;
    }
  }
  final cashAtMonthStart = cashBalance - sinceMonthStartMinor / 100;

  double monthlyIncome = 0.0;
  double monthlyExpense = 0.0;
  for (var tx in LedgerRules.totalTransactions(thisMonthTxs)) {
    if (tx.type == 'income') {
      monthlyIncome += tx.amount;
    } else if (tx.type == 'expense') {
      monthlyExpense += tx.amount;
    }
  }

  // Category spends for the current month
  final Map<int, double> currentCategorySpends = {};
  for (var tx in LedgerRules.categoryTransactions(thisMonthTxs)) {
    final cat = categoryMap[tx.categoryId];
    if (cat?.type == 'person') continue;
    if (tx.type == 'expense') {
      currentCategorySpends[tx.categoryId] = (currentCategorySpends[tx.categoryId] ?? 0.0) + tx.amount;
    }
  }

  // The compliance the health score used, not a count of budgets met (AN-07).
  final budgetCompliance = analyticsState.budgetCompliance ?? 100.0;

  // One health score for every screen (#66).
  final healthScore = analyticsState.displayedHealthScore;

  final int daysElapsed = now.day;
  final int daysInMonth = DateTime(currentYear, currentMonth + 1, 0).day;
  final int daysRemaining = daysInMonth - daysElapsed;
  // The last 30 days, not this month so far: rent paid on the 1st read as a day's spending (AN-06).
  final recent = recentDailySpend(transactions, now);
  final double dailyBurnRate = recent.perDay;
  final double projectedMonthEndBalance = cashBalance - (dailyBurnRate * daysRemaining);
  final double runwayDays = dailyBurnRate > 0 ? (cashBalance / dailyBurnRate) : double.infinity;

  final safeToday = ref.watch(safeToSpendTodayProvider);

  // Velocity and acceleration set each month's 1st up to today's day against the same days of
  // the months before; a part month against whole ones read as falling spending (AN-03).
  final thisMonthSoFar = monthSoFar(transactions, now, 0);
  final lastMonthSoFar = monthSoFar(transactions, now, 1);
  final double velocity = thisMonthSoFar.expense - lastMonthSoFar.expense;
  final double prevVelocity = lastMonthSoFar.expense - monthSoFar(transactions, now, 2).expense;
  final double acceleration = velocity - prevVelocity;
  // A swing under 5% of this month's spending is steady; a fixed amount would suit one currency only (Audit v2 #97).
  final accelerationLimit = thisMonthSoFar.expense * 0.05;
  final String velocityTrendText = acceleration > accelerationLimit
      ? 'Your spending is accelerating. Be careful!'
      : acceleration < -accelerationLimit
          ? 'Your spending growth is slowing down. Excellent!'
          : 'Your spending momentum is steady.';

  double spendThisYearMonth = 0.0;
  double spendLastYearMonth = 0.0;
  double spendTwoYearsAgoMonth = 0.0;

  // The same days of this month in each year (AN-03).
  for (var tx in LedgerRules.totalTransactions(transactions)) {
    if (tx.type == 'expense' && tx.date.month == now.month && tx.date.day <= now.day) {
      if (tx.date.year == now.year) {
        spendThisYearMonth += tx.amount;
      } else if (tx.date.year == now.year - 1) {
        spendLastYearMonth += tx.amount;
      } else if (tx.date.year == now.year - 2) {
        spendTwoYearsAgoMonth += tx.amount;
      }
    }
  }

  return DerivedAnalyticsValues(
    healthScore: healthScore,
    dailyBurnRate: dailyBurnRate,
    projectedMonthEndBalance: projectedMonthEndBalance,
    runwayDays: runwayDays,
    safeToSpendToday: safeToday.amount,
    hasSpendingLimit: safeToday.hasLimit,
    safeToSpendCapped: safeToday.capped,
    velocity: velocity,
    acceleration: acceleration,
    velocityTrendText: velocityTrendText,
    budgetCompliance: budgetCompliance,
    monthlyIncome: monthlyIncome,
    monthlyExpense: monthlyExpense,
    spendThisYearMonth: spendThisYearMonth,
    spendLastYearMonth: spendLastYearMonth,
    spendTwoYearsAgoMonth: spendTwoYearsAgoMonth,
    thisMonthSoFar: thisMonthSoFar,
    lastMonthSoFar: lastMonthSoFar,
    filteredTransactions: displayTransactions,
    thisMonthTxs: thisMonthTxs,
    categoryMap: categoryMap,
    categoryNames: categoryNames,
    totalBalance: totalBalance,
    cashBalance: cashBalance,
    cashAtMonthStart: cashAtMonthStart,
    burnRateDays: recent.days,
    daysRemaining: daysRemaining,
    daysInMonth: daysInMonth,
    currentCategorySpends: currentCategorySpends,
  );
});

class TrendAnalyticsPage extends ConsumerStatefulWidget {
  const TrendAnalyticsPage({super.key});

  @override
  ConsumerState<TrendAnalyticsPage> createState() => _TrendAnalyticsPageState();
}

class _TrendAnalyticsPageState extends ConsumerState<TrendAnalyticsPage> {
  int _activeTab = 0; // 0: Overview, 1: Charts, 2: Budgets & Deltas, 3: Projections, 4: Merchants & Tags, 5: Monthly Reports, 6: Trends
  final GlobalKey _repaintKey = GlobalKey();

  Future<void> _shareTabAsImage() async {
    try {
      final boundary = _repaintKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
      if (boundary == null) return;
      
      final canvasColor = AppPalette.of(context).canvas;
      final tab = await boundary.toImage(pixelRatio: 3.0);
      // On screen the tab lies on the page's light, so on its own it is see-through; the image gets the plain page.
      final recorder = ui.PictureRecorder();
      Canvas(recorder)
        ..drawColor(canvasColor, BlendMode.src)
        ..drawImage(tab, Offset.zero, Paint());
      final picture = recorder.endRecording();
      final image = await picture.toImage(tab.width, tab.height);
      picture.dispose();
      tab.dispose();
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      if (byteData == null) return;
      
      final pngBytes = byteData.buffer.asUint8List();
      final tempDir = await getTemporaryDirectory();
      final file = File('${tempDir.path}/money_manager_analytics_section.png');
      await file.writeAsBytes(pngBytes);
      
      await Share.shareXFiles(
        [XFile(file.path, mimeType: 'image/png')],
        subject: 'My Financial Analytics Card',
        text: 'Sharing my analytics card from Money Manager!',
      );
    } catch (e) {
      debugPrint('[ShareTabAsImage] Error: $e');
    }
  }

  Future<void> _selectCustomDateRange() async {
    final current = ref.read(analyticsDateRangeProvider);
    final picked = await pickDateRange(
      context,
      current: current,
      initial: current ?? DateTimeRange(
        start: DateTime.now().subtract(const Duration(days: 30)),
        end: DateTime.now(),
      ),
    );
    if (picked != null) {
      ref.read(analyticsDateRangeProvider.notifier).state = picked;
    }
  }

  @override
  Widget build(BuildContext context) {
    final analyticsState = ref.watch(analyticsProvider);
    final transactionsState = ref.watch(transactionsProvider);
    final goalsState = ref.watch(savingsGoalsProvider);
    // The chip shows the filter that is applied: both read the same provider (Audit v2 #63).
    final selectedRange = ref.watch(analyticsDateRangeProvider);

    // The spinner is for the first load only; a reload after an edit keeps the screen,
    // its scroll position and inputs, and the figures update in place (Audit v2 #34).
    final bool isLoading = (analyticsState.isLoading && !analyticsState.hasData) ||
                           (transactionsState.isLoading && transactionsState.transactions.isEmpty) ||
                           (goalsState.isLoading && goalsState.goals.isEmpty);

    if (isLoading) {
      return Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(title: const Text('Trend Analytics')),
        body: const Center(child: CircularProgressIndicator()),
      );
    }

    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        flexibleSpace: const GlassBar(),
        title: const Row(
          children: [
            LogoTile(),
            SizedBox(width: 8),
            // Opened as Trend Analytics; Advanced Analytics is the other screen (AN-14).
            Flexible(child: Text('Trend Analytics')),
          ],
        ),
        // The load guard below replaces the figures before anything has loaded; these controls go with them.
        bottom: analyticsState.errorMessage != null && !analyticsState.hasData ? null : _controls(selectedRange),
      ),
      body: AnalyticsLoadGuard(
        child: TweenAnimationBuilder<double>(
          tween: Tween<double>(begin: 0.0, end: 1.0),
          duration: entranceDuration(context),
          curve: Curves.easeOutQuart,
          builder: (context, value, child) => Opacity(opacity: value, child: child),
          // Active Tab View (Wrapped inside RepaintBoundary for Sharing)
          child: RepaintBoundary(
            key: _repaintKey,
            child: SizedBox.expand(
              child: SingleChildScrollView(
                clipBehavior: Clip.none, // the hero and what scrolls up are seen through the bar
                padding: EdgeInsets.only(bottom: 24 + MediaQuery.paddingOf(context).bottom),
                child: () {
                  switch (_activeTab) {
                    case 0:
                      return const OverviewTab();
                    case 1:
                      return const ChartsTab();
                    case 2:
                      return const BudgetsTab();
                    case 3:
                      return const ProjectionsTab();
                    case 4:
                      return const MerchantsTagsTab();
                    case 5:
                      return const MonthlyReportsTab();
                    case 6:
                      return const TrendsTab();
                    case 7:
                      return const LifestyleInflationTab();
                    default:
                      return const SizedBox.shrink();
                  }
                }(),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// The date filter with the share button, and the tabs. They are part of the app bar's glass.
  PreferredSizeWidget _controls(DateTimeRange? selectedRange) {
    final text = Theme.of(context).textTheme;
    final scaler = MediaQuery.textScalerOf(context);
    final filterHeight = math.max(48.0, scaler.scale(32) + 16);
    final tabsHeight = math.max(48.0, scaler.scale(20) + 28);
    return PreferredSize(
      preferredSize: Size.fromHeight(filterHeight + tabsHeight + 8),
      child: Column(
        children: [
          Container(
            height: filterHeight,
            padding: const EdgeInsets.only(left: 16, right: 4),
            child: Row(
              children: [
                Expanded(
                  child: Row(
                    children: [
                      Flexible(
                        child: FilterChip(
                          avatar: Icon(Icons.date_range,
                              color: selectedRange == null ? null : AppPalette.of(context).gold),
                          avatarBoxConstraints: const BoxConstraints.tightFor(width: 16), // or as wide as two lines are high
                          padding: const EdgeInsets.fromLTRB(12, 6, 4, 6), // in line with the tabs' symbols below
                          // The other tabs show this month and its comparisons, so say what the range filters (AN-02).
                          label: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text.rich(
                              TextSpan(
                                text: selectedRange == null
                                    ? "Filter by Date Range"
                                    : "${DateFormat('MMM dd, yyyy').format(selectedRange.start)} - ${DateFormat('MMM dd, yyyy').format(selectedRange.end)}",
                                children: [
                                  TextSpan(text: '\nMerchants & Tags and Trends only', style: text.labelSmall),
                                ],
                              ),
                              maxLines: 2, // a chip allows one, which hid the second
                            ),
                          ),
                          showCheckmark: false,
                          onSelected: (_) => _selectCustomDateRange(),
                          selected: selectedRange != null,
                        ),
                      ),
                      if (selectedRange != null)
                        IconButton(
                          icon: const Icon(Icons.clear, size: 20),
                          onPressed: () {
                            ref.read(analyticsDateRangeProvider.notifier).state = null;
                          },
                          tooltip: 'Reset Filter',
                        ),
                    ],
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.share, size: 20),
                  onPressed: _shareTabAsImage,
                  tooltip: 'Share current view as image',
                ),
              ],
            ),
          ),
          Container(
            height: tabsHeight,
            margin: const EdgeInsets.only(bottom: 8),
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              children: [
                _buildTabPill(0, 'Overview', Icons.analytics_outlined),
                _buildTabPill(1, 'Charts', Icons.bar_chart_outlined),
                _buildTabPill(2, 'Budgets & MoM', Icons.compare_arrows_outlined),
                _buildTabPill(3, 'Projections', Icons.timeline_outlined),
                _buildTabPill(4, 'Merchants & Tags', Icons.tag_outlined),
                _buildTabPill(5, 'Monthly Reports', Icons.picture_as_pdf_outlined),
                _buildTabPill(6, 'Trends', Icons.trending_up),
                _buildTabPill(7, 'Lifestyle Inflation', Icons.local_fire_department),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTabPill(int index, String label, IconData icon) {
    final active = _activeTab == index;
    final palette = AppPalette.of(context);

    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: Builder(builder: (chipContext) => ChoiceChip(
        label: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 16, color: active ? palette.gold : palette.muted),
            const SizedBox(width: 8),
            Text(label),
          ],
        ),
        showCheckmark: false,
        selected: active,
        onSelected: (selected) {
          if (selected) {
            setState(() => _activeTab = index);
            // A tab half past the screen edge is brought fully into view, so its name is never cut off.
            Scrollable.ensureVisible(chipContext, alignment: 0.5, duration: const Duration(milliseconds: 250));
          }
        },
      )),
    );
  }
}
