import 'dart:math' as math;
import '../../widgets/common/analytics_load_guard.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:intl/intl.dart';
import '../../providers/analytics_provider.dart';
import '../../providers/auth_provider.dart';
import '../../providers/transactions_provider.dart' hide DateTimeRange;
import '../../core/analytics/advanced_analytics_queries.dart';
import '../../core/database/database.dart';
import '../../widgets/common/empty_state.dart';
import '../../widgets/common/glassmorphism_card.dart';
import '../../widgets/common/menu_text.dart';
import '../../widgets/common/page_hero.dart';
import '../../widgets/common/status_pill.dart';
import '../../core/utils/currency_formatter.dart';
import '../../core/utils/motion.dart';
import '../../theme/app_theme.dart';

/// The Compare tab's rows by category name, in rupees: 'current' from [current] and 'previous'
/// from [previous]. Names are not unique, so rows sharing one are added together (MISS-5).
@visibleForTesting
Map<String, Map<String, double>> mergeCompareRows(
    List<Map<String, dynamic>> current, List<Map<String, dynamic>> previous) {
  final merged = <String, Map<String, double>>{};
  void add(List<Map<String, dynamic>> rows, String key) {
    for (final row in rows) {
      final amounts = merged.putIfAbsent(row['name'] as String, () => {'current': 0, 'previous': 0});
      amounts[key] = amounts[key]! + ((row['total_minor'] as num?)?.toInt() ?? 0) / 100;
    }
  }
  add(current, 'current');
  add(previous, 'previous');
  return merged;
}

/// A year on year card's title: '1-25 Dec 2025' while [month] is still running on [now], as every year
/// then counts only those days (AN-03), so it is not read as that whole month; otherwise 'Dec 2025'.
@visibleForTesting
String yoyCardTitle(int month, String year, DateTime now) {
  final name = DateFormat('MMM').format(DateTime(2000, month));
  return month == now.month ? '1-${now.day} $name $year' : '$name $year';
}

class AnalyticsAdvancedPage extends ConsumerStatefulWidget {
  const AnalyticsAdvancedPage({super.key});

  @override
  ConsumerState<AnalyticsAdvancedPage> createState() => _AnalyticsAdvancedPageState();
}

class _AnalyticsAdvancedPageState extends ConsumerState<AnalyticsAdvancedPage> {
  int _selectedTab = 0;
  bool _showGuide = true;
  int _selectedYoYMonth = DateTime.now().month;

  // Each tab's query runs once and again only when the ledger or the chosen month changes (Audit v2 #71).
  late Future<Map<String, List<Map<String, dynamic>>>> _compareFuture;
  late Future<List<Map<String, dynamic>>> _yoyFuture;
  late Future<List<Map<String, dynamic>>> _timelineFuture;

  @override
  void initState() {
    super.initState();
    _loadCompare();
    _loadYoY();
    _loadTimeline();
  }

  void _loadCompare() {
    final now = DateTime.now();
    _compareFuture = _started(AppDatabase.instance.database.then((db) => AdvancedAnalyticsQueries.periodComparison(
        db, DateFormat('yyyy-MM').format(now), DateFormat('yyyy-MM').format(DateTime(now.year, now.month - 1)))));
  }

  void _loadYoY() {
    final now = DateTime.now();
    _yoyFuture = _started(AppDatabase.instance.database
        .then((db) => AdvancedAnalyticsQueries.yearOnYear(db, now.year, _selectedYoYMonth)));
  }

  void _loadTimeline() {
    _timelineFuture = _started(AppDatabase.instance.database
        .then((db) => AdvancedAnalyticsQueries.categoryTimeline(db, DateTime.now())));
  }

  /// A tab that is not on screen yet has no listener; its failure is shown when it opens,
  /// so it is not also reported as an unhandled error.
  Future<T> _started<T>(Future<T> future) {
    future.ignore();
    return future;
  }

  Widget _loadError(String what) => EmptyState(
        'Could not load $what.',
        action: TextButton(
          onPressed: () => setState(() {
            _loadCompare();
            _loadYoY();
            _loadTimeline();
          }),
          child: const Text('Retry'),
        ),
      );

  void _showAnalyticsInsights() {
    final analyticsState = ref.read(analyticsProvider);
    if (analyticsState.aiRecommendations.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No analytics insights available yet.')),
      );
      return;
    }

    showDialog<void>(
      context: context,
      builder: (context) {
        final text = Theme.of(context).textTheme;
        final palette = AppPalette.of(context);
        return AlertDialog(
          title: const Text('Analytics Insights'),
          content: SizedBox(
            width: double.maxFinite,
            child: ListView.separated(
              shrinkWrap: true,
              itemCount: analyticsState.aiRecommendations.length,
              separatorBuilder: (_, __) => const SizedBox(height: 16),
              itemBuilder: (context, index) {
                final rec = analyticsState.aiRecommendations[index];
                final color = rec.type == 'warning' ? palette.expense
                    : rec.type == 'saving' ? palette.income
                    : palette.gold;
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      rec.type == 'warning' ? Icons.warning_amber_rounded
                          : rec.type == 'saving' ? Icons.savings
                          : Icons.info_outline,
                      color: color,
                      size: 20,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(rec.title, style: text.titleSmall),
                          const SizedBox(height: 4),
                          Text(rec.description, style: text.bodyMedium?.copyWith(color: palette.muted)),
                        ],
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close')),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final analyticsState = ref.watch(analyticsProvider);
    final authState = ref.watch(authProvider);
    final currency = authState.profile?.preferredCurrency ?? 'USD';
    ref.listen(transactionsProvider.select((s) => s.transactions), (_, __) {
      setState(() {
        _loadCompare();
        _loadYoY();
        _loadTimeline();
      });
    });

    final tabs = ['Trends', 'Compare', 'YoY', 'Category Timeline'];

    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        title: const Text('Advanced Analytics'),
        actions: [
          IconButton(
            icon: const Icon(Icons.notifications_active_outlined),
            tooltip: 'Analytics Insights & Alerts',
            onPressed: _showAnalyticsInsights,
          ),
        ],
      ),
      body: AnalyticsLoadGuard(child: TweenAnimationBuilder<double>(
        tween: Tween<double>(begin: 0.0, end: 1.0),
        duration: entranceDuration(context),
        curve: Curves.easeOutQuart,
        builder: (context, value, child) => Opacity(opacity: value, child: child),
        child: StandingHero(
          hero: PageHero(
            padding: const EdgeInsets.only(bottom: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Layman Guide Card
                _buildGuideCard(),
                const SizedBox(height: 8),

                // Tabs
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.only(left: 16, right: 8), // the four just fit a common phone
                  child: Row(
                    spacing: 8,
                    children: List.generate(tabs.length, (i) {
                      return Builder(
                        builder: (chipContext) => ChoiceChip(
                          label: Text(tabs[i]),
                          showCheckmark: false,
                          selected: _selectedTab == i,
                          onSelected: (_) {
                            setState(() => _selectedTab = i);
                            // As on Trend Analytics a tab half past the screen edge comes fully into view. Only the
                            // strip moves: on a low screen the page scrolls too, and has to stay where it is.
                            Scrollable.of(chipContext).position.ensureVisible(chipContext.findRenderObject()!,
                                alignment: 0.5, duration: const Duration(milliseconds: 250));
                          },
                        ),
                      );
                    }),
                  ),
                ),
              ],
            ),
          ),
          child: Column(
            children: [
              // The YoY tab has its hairline under its own month field.
              if (_selectedTab != 2) const ScrollHairline(),

              // Tab Content
              Expanded(
                child: _selectedTab == 0
                    ? _buildTrendsTab(analyticsState, currency)
                    : _selectedTab == 1
                        ? _buildCompareTab(currency)
                        : _selectedTab == 2
                            ? _buildYoYTab(currency)
                            : _buildCategoryTimelineTab(currency),
              ),
            ],
          ),
        ),
      )),
    );
  }

  Widget _buildTrendsTab(AnalyticsState state, String currency) {
    // Every category is listed, so check whether any row would be drawn (AN-11).
    if (state.categoryTrends.every((t) => t.monthlyAverage <= 0 && t.currentMonthSpend <= 0)) {
      return const EmptyState('No trend data available.', icon: Icons.trending_up);
    }

    final text = Theme.of(context).textTheme;
    final palette = AppPalette.of(context);
    return ListView.builder(
      padding: EdgeInsets.fromLTRB(16, 8, 16, 24 + MediaQuery.paddingOf(context).bottom),
      itemCount: state.categoryTrends.length,
      itemBuilder: (context, index) {
        final trend = state.categoryTrends[index];
        if (trend.monthlyAverage <= 0 && trend.currentMonthSpend <= 0) return const SizedBox.shrink();

        // Where this month is heading against a usual month: this month so far against a whole
        // month read as spending less every month until its last days (AN-03, AN-06).
        final diff = trend.projectedMonthEnd - trend.monthlyAverage;
        final diffPct = trend.monthlyAverage > 0 ? (diff / trend.monthlyAverage * 100) : 0.0;
        final isOver = diff > 0;
        // No finished month to compare with: a percentage would mean nothing.
        final isNew = trend.monthlyAverage <= 0;
        final badgeColor = isNew ? null : (isOver ? palette.expense : palette.income);

        return Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: GlassmorphismCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(trend.categoryName,
                          maxLines: 1, overflow: TextOverflow.ellipsis, style: text.titleSmall),
                    ),
                    const SizedBox(width: 8),
                    StatusPill(
                      isNew ? 'New' : '${isOver ? '+' : ''}${diffPct.toStringAsFixed(1)}%',
                      color: badgeColor,
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  spacing: 16,
                  children: [
                    _trendMetric('Monthly Avg', CurrencyFormatter.format(trend.monthlyAverage, currency)),
                    _trendMetric('Current', CurrencyFormatter.format(trend.currentMonthSpend, currency)),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  spacing: 16,
                  children: [
                    _trendMetric('3-Mo Rolling', CurrencyFormatter.format(trend.threeMonthRollingAverage, currency)),
                    _trendMetric('Projected', CurrencyFormatter.format(trend.projectedMonthEnd, currency), lead: true),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// Half a row of a Trends card.
  Widget _trendMetric(String label, String value, {bool lead = false}) {
    final text = Theme.of(context).textTheme;
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: text.labelMedium),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(value, style: lead ? text.titleSmall : text.labelLarge),
          ),
        ],
      ),
    );
  }

  Widget _buildCompareTab(String currency) {
    final text = Theme.of(context).textTheme;
    final palette = AppPalette.of(context);
    return FutureBuilder<Map<String, List<Map<String, dynamic>>>>(
      future: _compareFuture,
      builder: (context, snapshot) {
        if (snapshot.hasError) return _loadError('the comparison');
        if (!snapshot.hasData) return const Center(child: CircularProgressIndicator());
        final data = snapshot.data!;
        final period1 = data['period1']!;
        final period2 = data['period2']!;

        // Merge categories. Two categories can share a name (an archived 'Food' and a new one),
        // so their amounts are added, not overwritten (MISS-5).
        final merged = mergeCompareRows(period1, period2);

        final entries = merged.entries.toList()..sort((a, b) => b.value['current']!.compareTo(a.value['current']!));

        return ListView(
          padding: EdgeInsets.fromLTRB(16, 8, 16, 24 + MediaQuery.paddingOf(context).bottom),
          children: [
            Wrap(
              spacing: 16,
              runSpacing: 4,
              children: [
                // Both stop at today's day of the month (AN-03).
                _legendDot(AppColors.gold, 'This month so far'),
                _legendDot(palette.muted, 'Same days last month'),
              ],
            ),
            const SizedBox(height: 8),
            if (entries.isEmpty)
              const EmptyState('No data for comparison.', icon: Icons.compare_arrows)
            else
              ...entries.map((e) {
                final cur = e.value['current']!;
                final prev = e.value['previous']!;
                final diff = cur - prev;

                return Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: GlassmorphismCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(e.key, style: text.titleSmall),
                        const SizedBox(height: 12),
                        Row(
                          spacing: 8,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  _legendDot(AppColors.gold, 'Current', style: text.labelMedium),
                                  const SizedBox(height: 4),
                                  FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Text(CurrencyFormatter.format(cur, currency), style: text.titleMedium),
                                  ),
                                ],
                              ),
                            ),
                            StatusPill(
                              '${diff > 0 ? '+' : ''}${CurrencyFormatter.format(diff, currency)}',
                              color: diff > 0 ? palette.expense : palette.income,
                            ),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  _legendDot(palette.muted, 'Previous', style: text.labelMedium),
                                  const SizedBox(height: 4),
                                  FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Text(CurrencyFormatter.format(prev, currency),
                                        style: text.titleMedium?.copyWith(color: palette.muted)),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                );
              }),
          ],
        );
      },
    );
  }

  Widget _buildYoYTab(String currency) {
    final text = Theme.of(context).textTheme;
    final palette = AppPalette.of(context);
    final months = [
      'January', 'February', 'March', 'April', 'May', 'June',
      'July', 'August', 'September', 'October', 'November', 'December'
    ];

    return Column(
      children: [
        // Month Selector Header
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: DropdownButtonFormField<int>(
            value: _selectedYoYMonth,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'YoY Month:'),
            style: text.dropdown,
            items: List.generate(12, (index) {
              return DropdownMenuItem<int>(
                value: index + 1,
                child: MenuText(months[index]),
              );
            }),
            onChanged: (val) {
              if (val != null) {
                setState(() {
                  _selectedYoYMonth = val;
                  _loadYoY();
                });
              }
            },
          ),
        ),
        SizedBox(key: ValueKey(_selectedYoYMonth), height: 1, child: const GlassBar(depth: 1)),
        Expanded(
          child: FutureBuilder<List<Map<String, dynamic>>>(
            future: _yoyFuture,
            key: ValueKey(_selectedYoYMonth), // Force rebuild when month changes
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting) {
                return const Center(child: CircularProgressIndicator());
              }
              if (!snapshot.hasData) return _loadError('the year-on-year figures');
              final yoyData = snapshot.data!;

              final allZero = yoyData.every((d) => (d['income'] as double) == 0 && (d['expenses'] as double) == 0);
              if (allZero) {
                return const EmptyState('No YoY data available for this month.', icon: Icons.calendar_month);
              }

              return ListView(
                padding: EdgeInsets.fromLTRB(16, 8, 16, 24 + MediaQuery.paddingOf(context).bottom),
                children: [
                  // The latest year leads, then the chart, then the years before it, newest first.
                  _buildYoYCard(yoyData.last, currency, leads: true),
                  const SizedBox(height: 8),

                  // Bar chart for YoY
                  GlassmorphismCard(
                    child: Column(
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          spacing: 16,
                          children: [
                            _legendDot(palette.incomeMark, 'Income'),
                            _legendDot(palette.expenseMark, 'Expenses'),
                          ],
                        ),
                        const SizedBox(height: 16),
                        SizedBox(
                          height: 200,
                          child: BarChart(
                            BarChartData(
                              alignment: BarChartAlignment.spaceAround,
                              barTouchData: BarTouchData(
                                touchTooltipData: BarTouchTooltipData(
                                  getTooltipColor: (_) => palette.raised,
                                  tooltipBorder: BorderSide(color: palette.line),
                                  getTooltipItem: (_, __, rod, ___) => BarTooltipItem(
                                    CurrencyFormatter.format(rod.toY, currency),
                                    text.labelMedium!.copyWith(color: palette.ink),
                                  ),
                                ),
                              ),
                              barGroups: yoyData.asMap().entries.map((e) {
                                final idx = e.key;
                                final data = e.value;
                                return BarChartGroupData(
                                  x: idx,
                                  barRods: [
                                    BarChartRodData(
                                      toY: data['income'] as double,
                                      color: palette.incomeMark,
                                      width: 12,
                                      borderRadius: const BorderRadius.vertical(top: Radius.circular(4)),
                                    ),
                                    BarChartRodData(
                                      toY: data['expenses'] as double,
                                      color: palette.expenseMark,
                                      width: 12,
                                      borderRadius: const BorderRadius.vertical(top: Radius.circular(4)),
                                    ),
                                  ],
                                );
                              }).toList(),
                              titlesData: FlTitlesData(
                                show: true,
                                bottomTitles: AxisTitles(
                                  sideTitles: SideTitles(
                                    showTitles: true,
                                    reservedSize: _axisRoom,
                                    getTitlesWidget: (val, meta) {
                                      final idx = val.toInt();
                                      if (idx < yoyData.length) {
                                        // Fix: Show the year instead of repeating the month name!
                                        return Padding(
                                          padding: const EdgeInsets.only(top: 4),
                                          child: Text(yoyData[idx]['year'] as String, style: text.labelSmall),
                                        );
                                      }
                                      return const Text('');
                                    },
                                  ),
                                ),
                                leftTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                                topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                                rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                              ),
                              borderData: _baseline,
                              gridData: const FlGridData(show: false),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),

                  // Detail cards
                  for (final data in yoyData.reversed.skip(1)) ...[ // Reversed to show latest year first
                    const SizedBox(height: 8),
                    _buildYoYCard(data, currency, leads: false),
                  ],
                ],
              );
            },
          ),
        ),
      ],
    );
  }

  /// One year's figures. The latest year [leads] with its net; the years before it are one quiet row.
  Widget _buildYoYCard(Map<String, dynamic> data, String currency, {required bool leads}) {
    final text = Theme.of(context).textTheme;
    final palette = AppPalette.of(context);
    final income = data['income'] as double;
    final expenses = data['expenses'] as double;
    final net = data['net'] as double;
    final figure = leads ? text.titleMedium : text.titleSmall;
    final netMetric = _yoyMetric('Net', CurrencyFormatter.format(net, currency),
        net >= 0 ? palette.income : palette.expense, leads ? text.displaySmall : figure);

    return GlassmorphismCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            yoyCardTitle(data['month'] as int, data['year'] as String, DateTime.now()),
            style: text.titleSmall,
          ),
          const SizedBox(height: 12),
          if (leads) ...[netMetric, const SizedBox(height: 12)],
          Row(
            spacing: 8,
            children: [
              Expanded(
                child: _yoyMetric('Income', CurrencyFormatter.format(income, currency), palette.income, figure),
              ),
              Expanded(
                child: _yoyMetric('Expenses', CurrencyFormatter.format(expenses, currency), palette.expense, figure),
              ),
              if (!leads) Expanded(child: netMetric),
            ],
          ),
        ],
      ),
    );
  }

  Widget _yoyMetric(String label, String value, Color color, TextStyle? style) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: Theme.of(context).textTheme.labelMedium),
        const SizedBox(height: 4),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(value, style: style?.copyWith(color: color)),
        ),
      ],
    );
  }

  Widget _buildCategoryTimelineTab(String currency) {
    final text = Theme.of(context).textTheme;
    final palette = AppPalette.of(context);
    return FutureBuilder<List<Map<String, dynamic>>>(
      future: _timelineFuture,
      builder: (context, snapshot) {
        if (snapshot.hasError) return _loadError('the category timeline');
        if (!snapshot.hasData) return const Center(child: CircularProgressIndicator());
        final rawData = snapshot.data!;

        if (rawData.isEmpty) return const EmptyState('No category timeline data.', icon: Icons.timeline);

        // Group by category
        final Map<String, List<Map<String, dynamic>>> byCategory = {};
        for (var row in rawData) {
          final name = row['name'] as String;
          byCategory.putIfAbsent(name, () => []).add(row);
        }

        // Get all months
        final months = rawData.map((r) => r['month'] as String).toSet().toList()..sort();

        return ListView(
          padding: EdgeInsets.fromLTRB(16, 8, 16, 24 + MediaQuery.paddingOf(context).bottom),
          children: [
            ...byCategory.entries.map((entry) {
              final catName = entry.key;
              final catData = entry.value;
              final colorHex = catData.first['color'] as String;
              final hex = '0xFF$colorHex';
              final catColor = palette.legible(Color(int.tryParse(hex) ?? 0xFF757575));

              // Map month -> amount; two categories with this name add up (MISS-5).
              final Map<String, double> monthAmounts = {};
              for (var row in catData) {
                final month = row['month'] as String;
                monthAmounts[month] = (monthAmounts[month] ?? 0.0) + ((row['total_minor'] as num?)?.toInt() ?? 0) / 100;
              }

              final spots = <FlSpot>[];
              for (int i = 0; i < months.length; i++) {
                spots.add(FlSpot(i.toDouble(), monthAmounts[months[i]] ?? 0.0));
              }
              final highest = spots.fold(0.0, (high, spot) => math.max(high, spot.y));

              return Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: GlassmorphismCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        spacing: 8,
                        children: [
                          Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(color: catColor, shape: BoxShape.circle),
                          ),
                          Expanded(
                            child: Text(catName,
                                maxLines: 1, overflow: TextOverflow.ellipsis, style: text.titleSmall),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      SizedBox(
                        height: 104,
                        child: spots.length >= 2
                            ? Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 12), // half of the first and the last month
                                child: LineChart(
                                  LineChartData(
                                    // The line below is zero, or the lowest month would look like one without spending.
                                    minY: 0,
                                    maxY: highest > 0 ? highest * 1.1 : 1,
                                    gridData: const FlGridData(show: false),
                                    lineTouchData: LineTouchData(
                                      touchTooltipData: LineTouchTooltipData(
                                        getTooltipColor: (_) => palette.raised,
                                        tooltipBorder: BorderSide(color: palette.line),
                                          getTooltipItems: (touched) => [
                                          for (final spot in touched)
                                            LineTooltipItem(
                                              CurrencyFormatter.format(spot.y, currency),
                                              text.labelMedium!.copyWith(color: palette.ink),
                                            ),
                                        ],
                                      ),
                                    ),
                                    titlesData: FlTitlesData(
                                      show: true,
                                      leftTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                                      rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                                      topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                                      bottomTitles: AxisTitles(
                                        sideTitles: SideTitles(
                                          showTitles: true,
                                          reservedSize: _axisRoom,
                                          // One label per month; a fractional step repeated each month's name (AN-10).
                                          interval: 1,
                                          getTitlesWidget: (val, meta) {
                                            final idx = val.toInt();
                                            if (idx < months.length) {
                                              final m = DateTime.parse('${months[idx]}-01');
                                              return Padding(
                                                padding: const EdgeInsets.only(top: 4),
                                                child: Text(DateFormat('MMM').format(m), style: text.labelSmall),
                                              );
                                            }
                                            return const Text('');
                                          },
                                        ),
                                      ),
                                    ),
                                    borderData: _baseline,
                                    lineBarsData: [
                                      LineChartBarData(
                                        spots: spots,
                                        isCurved: true,
                                        preventCurveOverShooting: true, // or the curve dips through the month names
                                        color: catColor,
                                        barWidth: 2,
                                        isStrokeCapRound: true,
                                        dotData: FlDotData(
                                          show: true,
                                          getDotPainter: (spot, percent, barData, index) => FlDotCirclePainter(
                                            radius: 4,
                                            color: catColor,
                                            strokeWidth: 2,
                                            strokeColor: palette.raised,
                                          ),
                                        ),
                                        belowBarData: BarAreaData(
                                          show: true,
                                          gradient: LinearGradient(
                                            colors: [catColor.withValues(alpha: 0.2), catColor.withValues(alpha: 0.0)],
                                            begin: Alignment.topCenter,
                                            end: Alignment.bottomCenter,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              )
                            : const EmptyState('Need at least 2 data points'),
                      ),
                    ],
                  ),
                ),
              );
            }),
          ],
        );
      },
    );
  }

  /// The line the bars and the curves stand on.
  FlBorderData get _baseline => FlBorderData(
        border: Border(bottom: BorderSide(color: AppPalette.of(context).muted.withValues(alpha: 0.5))),
      );

  /// Room for the names under a chart grows with the phone's text size.
  double get _axisRoom => MediaQuery.textScalerOf(context).scale(24);

  /// A dot in a series' colour and its name.
  Widget _legendDot(Color color, String label, {TextStyle? style}) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(width: 8, height: 8, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
        const SizedBox(width: 4),
        Flexible(child: Text(label, style: style ?? Theme.of(context).textTheme.labelSmall)),
      ],
    );
  }

  Widget _buildGuideCard() {
    final text = Theme.of(context).textTheme;
    final palette = AppPalette.of(context);
    final guideHeight = MediaQuery.sizeOf(context).height * 0.45;
    if (!_showGuide) {
      return Padding(
        padding: const EdgeInsets.only(left: 4), // with the button's own padding its icon stands on the page margin
        child: TextButton.icon(
          onPressed: () => setState(() => _showGuide = true),
          icon: const Icon(Icons.help_outline, size: 16),
          label: const Text("Show Layman's Guide & Explanations"),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: GlassmorphismCard(
        padding: const EdgeInsets.fromLTRB(16, 4, 4, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Text("📚 Advanced Analytics Layman's Guide", style: text.titleSmall),
                  ),
                ),
                IconButton(
                  tooltip: 'Close',
                  icon: Icon(Icons.close, size: 20, color: palette.muted),
                  onPressed: () => setState(() => _showGuide = false),
                ),
              ],
            ),
            // A long guide scrolls, so the tabs and their figures keep some room. With the phone on its side it
            // would be a slit that catches every swipe: there it is whole and the page scrolls.
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight:
                    guideHeight < MediaQuery.textScalerOf(context).scale(13) * 16 ? double.infinity : guideHeight,
              ),
              child: SingleChildScrollView(
                padding: const EdgeInsets.only(right: 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 8,
                  children: [
                    _buildGuideItem(
                      title: "📈 Trends Tab",
                      description: "Compares where each category's spending is heading this month (Projected) with its monthly average. A green percentage means less than usual, and red means more.",
                    ),
                    _buildGuideItem(
                      title: "⚖️ Compare Tab",
                      description: "Shows this month's expenses so far side by side with the same days of the previous month for each category. It highlights the exact increase/decrease.",
                    ),
                    _buildGuideItem(
                      title: "📅 YoY (Year-over-Year) Tab",
                      description: "Compares income and expenses for this specific month across the current year and past years; while the month is still running, every year counts only the same days. Helps you see seasonal patterns (like higher utility bills in summer).",
                    ),
                    _buildGuideItem(
                      title: "⏳ Category Timeline Tab",
                      description: "Displays a simple line graph of your spending in each category over the last 6 months, showing if your expenses are rising or falling over time.",
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildGuideItem({required String title, required String description}) {
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: text.titleSmall),
        Text(description, style: text.bodySmall),
      ],
    );
  }
}
