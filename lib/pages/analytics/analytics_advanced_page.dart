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
import '../../widgets/common/glassmorphism_card.dart';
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

  Widget _loadError(String what) => Center(
        // Scrolls when the guide card leaves little room (small screens, large text).
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text('Could not load $what.', style: const TextStyle(color: Colors.grey)),
            const SizedBox(height: 8),
            TextButton(
              onPressed: () => setState(() {
                _loadCompare();
                _loadYoY();
                _loadTimeline();
              }),
              child: const Text('Retry'),
            ),
          ]),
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
        final isDark = Theme.of(context).brightness == Brightness.dark;
        return AlertDialog(
          backgroundColor: isDark ? const Color(0xFF1A1A2E) : Colors.white,
          title: const Text('Analytics Insights'),
          content: SizedBox(
            width: double.maxFinite,
            child: ListView.builder(
              shrinkWrap: true,
              itemCount: analyticsState.aiRecommendations.length,
              itemBuilder: (context, index) {
                final rec = analyticsState.aiRecommendations[index];
                final color = rec.type == 'warning' ? const Color(0xFFFF9800)
                    : rec.type == 'saving' ? const Color(0xFF4CAF50)
                    : const Color(0xFF1E88E5);
                return Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: color.withValues(alpha: 0.2)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            rec.type == 'warning' ? Icons.warning_amber_rounded
                                : rec.type == 'saving' ? Icons.savings
                                : Icons.info_outline,
                            color: color,
                            size: 16,
                          ),
                          const SizedBox(width: 6),
                          Expanded(child: Text(rec.title, style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: color))),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(rec.description, style: TextStyle(fontSize: 11, color: isDark ? Colors.white70 : Colors.black54)),
                    ],
                  ),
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
    final isDark = Theme.of(context).brightness == Brightness.dark;
    ref.listen(transactionsProvider.select((s) => s.transactions), (_, __) {
      setState(() {
        _loadCompare();
        _loadYoY();
        _loadTimeline();
      });
    });

    final tabs = ['Trends', 'Compare', 'YoY', 'Category Timeline'];

    return Scaffold(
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
            // Layman Guide Card
            _buildGuideCard(isDark),

            // Tabs
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: List.generate(tabs.length, (i) {
                  final isSelected = _selectedTab == i;
                  return Expanded(
                    child: GestureDetector(
                      onTap: () => setState(() => _selectedTab = i),
                      child: Container(
                        margin: const EdgeInsets.symmetric(horizontal: 3),
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        decoration: BoxDecoration(
                          color: isSelected ? AppColors.expense : Colors.transparent,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: isSelected ? AppColors.expense : Colors.grey.withValues(alpha: 0.2),
                          ),
                        ),
                        child: Text(
                          tabs[i],
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                            color: isSelected ? Colors.white : (isDark ? Colors.white54 : Colors.black38),
                          ),
                        ),
                      ),
                    ),
                  );
                }),
              ),
            ),
            const SizedBox(height: 12),

            // Tab Content
            Expanded(
              child: _selectedTab == 0
                  ? _buildTrendsTab(analyticsState, currency, isDark)
                  : _selectedTab == 1
                      ? _buildCompareTab(currency, isDark)
                      : _selectedTab == 2
                          ? _buildYoYTab(currency, isDark)
                          : _buildCategoryTimelineTab(currency, isDark),
            ),
          ],
        ),
      )),
    );
  }

  Widget _buildTrendsTab(AnalyticsState state, String currency, bool isDark) {
    // Every category is listed, so check whether any row would be drawn (AN-11).
    if (state.categoryTrends.every((t) => t.monthlyAverage <= 0 && t.currentMonthSpend <= 0)) {
      return const Center(child: Text('No trend data available.', style: TextStyle(color: Colors.grey)));
    }

    return ListView.builder(
      padding: const EdgeInsets.all(16),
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
        final badgeColor = isNew ? const Color(0xFF1E88E5) : (isOver ? AppColors.expense : const Color(0xFF4CAF50));

        return Container(
          margin: const EdgeInsets.only(bottom: 10),
          child: GlassmorphismCard(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(trend.categoryName, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: badgeColor.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        isNew ? 'New' : '${isOver ? '+' : ''}${diffPct.toStringAsFixed(1)}%',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          color: badgeColor,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    _trendMetric('Monthly Avg', CurrencyFormatter.format(trend.monthlyAverage, currency), isDark),
                    _trendMetric('Current', CurrencyFormatter.format(trend.currentMonthSpend, currency), isDark),
                    _trendMetric('3-Mo Rolling', CurrencyFormatter.format(trend.threeMonthRollingAverage, currency), isDark),
                    _trendMetric('Projected', CurrencyFormatter.format(trend.projectedMonthEnd, currency), isDark),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _trendMetric(String label, String value, bool isDark) {
    return Column(
      children: [
        Text(label, style: TextStyle(fontSize: 10, color: isDark ? Colors.white38 : Colors.black26)),
        const SizedBox(height: 2),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(value, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: isDark ? Colors.white70 : Colors.black87)),
        ),
      ],
    );
  }

  Widget _buildCompareTab(String currency, bool isDark) {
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
          padding: const EdgeInsets.all(16),
          children: [
            Row(
              children: [
                // Both stop at today's day of the month (AN-03).
                _legendDot(const Color(0xFF1E88E5), 'This month so far', isDark),
                const SizedBox(width: 16),
                _legendDot(Colors.grey, 'Same days last month', isDark),
              ],
            ),
            const SizedBox(height: 16),
            if (entries.isEmpty)
              const Center(child: Text('No data for comparison.', style: TextStyle(color: Colors.grey)))
            else
              ...entries.map((e) {
                final cur = e.value['current']!;
                final prev = e.value['previous']!;
                final diff = cur - prev;

                return Container(
                  margin: const EdgeInsets.only(bottom: 12),
                  child: GlassmorphismCard(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(e.key, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text('Current', style: TextStyle(fontSize: 10, color: isDark ? Colors.white38 : Colors.black26)),
                                  Text(CurrencyFormatter.format(cur, currency), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                                ],
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                              decoration: BoxDecoration(
                                color: (diff > 0 ? AppColors.expense : const Color(0xFF4CAF50)).withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                '${diff > 0 ? '+' : ''}${CurrencyFormatter.format(diff, currency)}',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.bold,
                                  color: diff > 0 ? AppColors.expense : const Color(0xFF4CAF50),
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  Text('Previous', style: TextStyle(fontSize: 10, color: isDark ? Colors.white38 : Colors.black26)),
                                  Text(CurrencyFormatter.format(prev, currency), style: TextStyle(fontSize: 13, color: isDark ? Colors.white54 : Colors.black38)),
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

  Widget _buildYoYTab(String currency, bool isDark) {
    final months = [
      'January', 'February', 'March', 'April', 'May', 'June',
      'July', 'August', 'September', 'October', 'November', 'December'
    ];

    return Column(
      children: [
        // Month Selector Header
        Padding(
          padding: const EdgeInsets.only(left: 16, right: 16, top: 12, bottom: 8),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'YoY Month:',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
              ),
              DropdownButton<int>(
                value: _selectedYoYMonth,
                dropdownColor: isDark ? AppColors.dialogDark : Colors.white,
                underline: const SizedBox(),
                style: TextStyle(
                  color: isDark ? Colors.white : Colors.black87,
                  fontWeight: FontWeight.bold,
                  fontSize: 13,
                  ),
                items: List.generate(12, (index) {
                  return DropdownMenuItem<int>(
                    value: index + 1,
                    child: Text(months[index]),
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
            ],
          ),
        ),
        const Divider(height: 1),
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
                return const Center(
                  child: Text('No YoY data available for this month.', style: TextStyle(color: Colors.grey)),
                );
              }

              return ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  // Bar chart for YoY
                  GlassmorphismCard(
                    padding: const EdgeInsets.all(16),
                    child: SizedBox(
                      height: 200,
                      child: BarChart(
                        BarChartData(
                          alignment: BarChartAlignment.spaceAround,
                          barGroups: yoyData.asMap().entries.map((e) {
                            final idx = e.key;
                            final data = e.value;
                            return BarChartGroupData(
                              x: idx,
                              barRods: [
                                BarChartRodData(
                                  toY: data['income'] as double,
                                  color: const Color(0xFF4CAF50),
                                  width: 16,
                                  borderRadius: const BorderRadius.vertical(top: Radius.circular(4)),
                                ),
                                BarChartRodData(
                                  toY: data['expenses'] as double,
                                  color: AppColors.expense,
                                  width: 16,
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
                                getTitlesWidget: (val, meta) {
                                  final idx = val.toInt();
                                  if (idx < yoyData.length) {
                                    // Fix: Show the year instead of repeating the month name!
                                    return Text(
                                      yoyData[idx]['year'] as String,
                                      style: TextStyle(
                                        fontSize: 10,
                                        fontWeight: FontWeight.bold,
                                        color: isDark ? Colors.white70 : Colors.black87,
                                        ),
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
                          borderData: FlBorderData(show: false),
                          gridData: const FlGridData(show: false),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      _legendDot(const Color(0xFF4CAF50), 'Income', isDark),
                      const SizedBox(width: 16),
                      _legendDot(AppColors.expense, 'Expenses', isDark),
                    ],
                  ),
                  const SizedBox(height: 20),

                  // Detail cards
                  ...yoyData.reversed.map((data) { // Reversed to show latest year first in list details
                    final income = data['income'] as double;
                    final expenses = data['expenses'] as double;
                    final net = data['net'] as double;

                    return Container(
                      margin: const EdgeInsets.only(bottom: 12),
                      child: GlassmorphismCard(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              yoyCardTitle(data['month'] as int, data['year'] as String, DateTime.now()),
                              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                            ),
                            const SizedBox(height: 10),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                _yoyMetric('Income', CurrencyFormatter.format(income, currency), const Color(0xFF4CAF50)),
                                _yoyMetric('Expenses', CurrencyFormatter.format(expenses, currency), AppColors.expense),
                                _yoyMetric('Net', CurrencyFormatter.format(net, currency), net >= 0 ? const Color(0xFF4CAF50) : AppColors.expense),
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
          ),
        ),
      ],
    );
  }

  Widget _yoyMetric(String label, String value, Color color) {
    return Column(
      children: [
        Text(label, style: const TextStyle(fontSize: 10, color: Colors.grey)),
        const SizedBox(height: 2),
        FittedBox(fit: BoxFit.scaleDown, child: Text(value, style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: color))),
      ],
    );
  }

  Widget _buildCategoryTimelineTab(String currency, bool isDark) {
    return FutureBuilder<List<Map<String, dynamic>>>(
      future: _timelineFuture,
      builder: (context, snapshot) {
        if (snapshot.hasError) return _loadError('the category timeline');
        if (!snapshot.hasData) return const Center(child: CircularProgressIndicator());
        final rawData = snapshot.data!;

        if (rawData.isEmpty) return const Center(child: Text('No category timeline data.', style: TextStyle(color: Colors.grey)));

        // Group by category
        final Map<String, List<Map<String, dynamic>>> byCategory = {};
        for (var row in rawData) {
          final name = row['name'] as String;
          byCategory.putIfAbsent(name, () => []).add(row);
        }

        // Get all months
        final months = rawData.map((r) => r['month'] as String).toSet().toList()..sort();

        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            ...byCategory.entries.map((entry) {
              final catName = entry.key;
              final catData = entry.value;
              final colorHex = catData.first['color'] as String;
              final hex = '0xFF$colorHex';
              final catColor = Color(int.tryParse(hex) ?? 0xFF757575);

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

              return Container(
                margin: const EdgeInsets.only(bottom: 16),
                child: GlassmorphismCard(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(width: 4, height: 18, decoration: BoxDecoration(color: catColor, borderRadius: BorderRadius.circular(2))),
                          const SizedBox(width: 8),
                          Text(catName, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                        ],
                      ),
                      const SizedBox(height: 12),
                      SizedBox(
                        height: 100,
                        child: spots.length >= 2
                            ? LineChart(
                                LineChartData(
                                  gridData: const FlGridData(show: false),
                                  titlesData: FlTitlesData(
                                    show: true,
                                    leftTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                                    rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                                    topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                                    bottomTitles: AxisTitles(
                                      sideTitles: SideTitles(
                                        showTitles: true,
                                        // One label per month; a fractional step repeated each month's name (AN-10).
                                        interval: 1,
                                        getTitlesWidget: (val, meta) {
                                          final idx = val.toInt();
                                          if (idx < months.length) {
                                            final m = DateTime.parse('${months[idx]}-01');
                                            return Text(DateFormat('MMM').format(m), style: const TextStyle(fontSize: 10));
                                          }
                                          return const Text('');
                                        },
                                      ),
                                    ),
                                  ),
                                  borderData: FlBorderData(show: false),
                                  lineBarsData: [
                                    LineChartBarData(
                                      spots: spots,
                                      isCurved: true,
                                      color: catColor,
                                      barWidth: 2,
                                      isStrokeCapRound: true,
                                      dotData: FlDotData(
                                        show: true,
                                        getDotPainter: (spot, percent, barData, index) =>
                                            FlDotCirclePainter(radius: 3, color: catColor),
                                      ),
                                      belowBarData: BarAreaData(
                                        show: true,
                                        gradient: LinearGradient(
                                          colors: [catColor.withValues(alpha: 0.15), catColor.withValues(alpha: 0.0)],
                                          begin: Alignment.topCenter,
                                          end: Alignment.bottomCenter,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              )
                            : const Center(child: Text('Need at least 2 data points')),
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

  Widget _legendDot(Color color, String label, bool isDark) {
    return Row(
      children: [
        Container(width: 8, height: 8, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
        const SizedBox(width: 4),
        Text(label, style: TextStyle(fontSize: 10, color: isDark ? Colors.white54 : Colors.black38)),
      ],
    );
  }

  Widget _buildGuideCard(bool isDark) {
    if (!_showGuide) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 12.0, left: 16.0, right: 16.0),
        child: InkWell(
          onTap: () => setState(() => _showGuide = true),
          borderRadius: BorderRadius.circular(12),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: isDark ? Colors.white.withValues(alpha: 0.05) : Colors.black.withValues(alpha: 0.04),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: isDark ? Colors.white12 : Colors.black12,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.help_outline, size: 16, color: AppColors.expense),
                const SizedBox(width: 6),
                Text(
                  "Show Layman's Guide & Explanations",
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    color: isDark ? Colors.white70 : Colors.black87,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 16.0, left: 16.0, right: 16.0),
      child: GlassmorphismCard(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                // Flexible so the title wraps instead of overflowing at large text sizes.
                Expanded(
                  child: Row(
                    children: [
                      const Icon(Icons.lightbulb_outline, color: Colors.amber, size: 20),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          "📚 Advanced Analytics Layman's Guide",
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 13,
                            color: isDark ? Colors.white : AppColors.inkDark,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(tooltip: 'Close', 
                  icon: const Icon(Icons.close, size: 16),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(),
                  onPressed: () => setState(() => _showGuide = false),
                  color: isDark ? Colors.white60 : Colors.black54,
                ),
              ],
            ),
            const SizedBox(height: 12),
            _buildGuideItem(
              title: "📈 Trends Tab",
              description: "Compares where each category's spending is heading this month (Projected) with its monthly average. A green percentage means less than usual, and red means more.",
              isDark: isDark,
            ),
            const SizedBox(height: 8),
            _buildGuideItem(
              title: "⚖️ Compare Tab",
              description: "Shows this month's expenses so far side by side with the same days of the previous month for each category. It highlights the exact increase/decrease.",
              isDark: isDark,
            ),
            const SizedBox(height: 8),
            _buildGuideItem(
              title: "📅 YoY (Year-over-Year) Tab",
              description: "Compares income and expenses for this specific month across the current year and past years; while the month is still running, every year counts only the same days. Helps you see seasonal patterns (like higher utility bills in summer).",
              isDark: isDark,
            ),
            const SizedBox(height: 8),
            _buildGuideItem(
              title: "⏳ Category Timeline Tab",
              description: "Displays a simple line graph of your spending in each category over the last 6 months, showing if your expenses are rising or falling over time.",
              isDark: isDark,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildGuideItem({required String title, required String description, required bool isDark}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: TextStyle(
            fontWeight: FontWeight.bold,
            fontSize: 11,
            color: isDark ? Colors.white70 : Colors.black87,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          description,
          style: TextStyle(
            fontSize: 10,
            color: isDark ? Colors.grey[400] : const Color(0xFF555566),
            height: 1.3,
          ),
        ),
      ],
    );
  }
}
