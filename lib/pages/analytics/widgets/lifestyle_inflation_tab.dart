import '../../../core/finance/ledger_rules.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:fl_chart/fl_chart.dart';
import '../../../core/utils/currency_formatter.dart';
import '../../../core/utils/money.dart';
import '../../../core/utils/category_icon_helper.dart';
import '../../../widgets/common/glassmorphism_card.dart';
import '../../../providers/categories_provider.dart';
import '../../../providers/auth_provider.dart';
import '../../../providers/transactions_provider.dart' hide DateTimeRange;
import '../../../models/category.dart';
import '../../../models/transaction.dart';
import '../../../theme/app_theme.dart';

/// Spending of one category in [year]'s [month] (or in all of [year] with [wholeYear]), counting
/// only dates up to [now]'s day of the month (or year to date), so a part period is compared with
/// the same stretch of an earlier one (Audit v2 #69).
@visibleForTesting
double lifestyleSpendIn(Iterable<Transaction> transactions, int? categoryId, DateTime now, int year, int month,
    {required bool wholeYear}) =>
    lifestyleSpendByCategory(transactions, now, year, month, wholeYear: wholeYear)[categoryId] ?? 0.0;

/// [lifestyleSpendIn] for every category in one pass over the ledger, so a build (or a
/// keystroke in the search box) does not scan the ledger again for each category (AN-15).
@visibleForTesting
Map<int, double> lifestyleSpendByCategory(Iterable<Transaction> transactions, DateTime now, int year, int month,
    {required bool wholeYear}) {
  final totals = <int, double>{};
  for (final tx in transactions) {
    if (tx.type == 'expense' &&
        tx.date.year == year &&
        (wholeYear
            ? (tx.date.month < now.month || (tx.date.month == now.month && tx.date.day <= now.day))
            : tx.date.month == month && tx.date.day <= now.day)) {
      totals[tx.categoryId] = (totals[tx.categoryId] ?? 0.0) + tx.amount;
    }
  }
  return totals;
}

/// The baseline months of [months] that count: those whose compared days (the 1st up to [now]'s
/// day of the month) reach [firstRecord], the ledger's first entry. A month wholly before it is
/// not a month of no spending; with none left there is nothing to compare with (AN-04).
/// shortcut: a month the first entry falls inside still counts whole, so it reads low; compare
/// from that day if part months matter.
@visibleForTesting
List<DateTime> lifestyleBaselineMonths(List<DateTime> months, DateTime now, DateTime? firstRecord) {
  if (firstRecord == null) return const [];
  final first = DateTime(firstRecord.year, firstRecord.month, firstRecord.day);
  return months.where((m) {
    final lastDay = DateUtils.getDaysInMonth(m.year, m.month);
    return !first.isAfter(DateTime(m.year, m.month, now.day < lastDay ? now.day : lastDay));
  }).toList();
}

class LifestyleInflationTab extends ConsumerStatefulWidget {
  const LifestyleInflationTab({super.key});

  @override
  ConsumerState<LifestyleInflationTab> createState() => _LifestyleInflationTabState();
}

enum InflationTimeframe { monthly, yearly }
enum MonthlyBaseline { previousMonth, sameMonthLastYear, threeMonthAverage }

class CategoryInflationData {
  final Category category;
  final double currentSpend;
  final double baselineSpend;
  final double dollarChange;
  final double inflationRate; // Percentage

  CategoryInflationData({
    required this.category,
    required this.currentSpend,
    required this.baselineSpend,
    required this.dollarChange,
    required this.inflationRate,
  });
}

class _LifestyleInflationTabState extends ConsumerState<LifestyleInflationTab> {
  InflationTimeframe _timeframe = InflationTimeframe.monthly;
  MonthlyBaseline _monthlyBaseline = MonthlyBaseline.previousMonth;
  String _searchQuery = '';

  Color _parseCategoryColor(String colorStr) {
    final hex = '0xFF${colorStr.replaceAll("#", "")}';
    return Color(int.tryParse(hex) ?? 0xFFE53935);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final currency = ref.watch(authProvider).profile?.preferredCurrency ?? 'USD';
    final categories = ref.watch(categoriesProvider).categories;
    // The whole ledger: a date range would empty the baseline or this period (AN-02).
    final ledger = ref.watch(transactionsProvider.select((s) => s.transactions));
    final transactions = LedgerRules.categoryTransactions(ledger);

    final now = DateTime.now();
    // Baseline months before the ledger's first entry are left out, not read as no spending (AN-04).
    final baselineMonths = lifestyleBaselineMonths(
        _timeframe == InflationTimeframe.yearly
            ? [DateTime(now.year - 1, now.month)]
            : switch (_monthlyBaseline) {
                MonthlyBaseline.previousMonth => [DateTime(now.year, now.month - 1)],
                MonthlyBaseline.sameMonthLastYear => [DateTime(now.year - 1, now.month)],
                MonthlyBaseline.threeMonthAverage => [for (var i = 1; i <= 3; i++) DateTime(now.year, now.month - i)],
              },
        now,
        ledger.isEmpty ? null : ledger.map((tx) => tx.date).reduce((a, b) => a.isBefore(b) ? a : b));
    // The whole baseline is before the first entry: no rate, risk or creep to show.
    final hasHistory = baselineMonths.isNotEmpty;
    String rateText(double rate) => hasHistory ? '${rate >= 0 ? "+" : ""}${rate.toStringAsFixed(1)}%' : '—';

    // 1. Calculate Baseline and Current Spends based on Timeframe and Baseline selection
    double totalCurrentSpend = 0.0;
    double totalBaselineSpend = 0.0;
    final List<CategoryInflationData> itemBreakdown = [];

    final expenseCategories = categories.where((c) => c.type == 'expense' || c.type == 'both').toList();

    // Both sides cover the same stretch of the period: the days elapsed so far, so
    // a part-month is never set against a full month (Audit v2 #69). Each period is
    // summed once for all categories (AN-15).
    Map<int, double> spendIn(int year, int month, {required bool wholeYear}) =>
        lifestyleSpendByCategory(transactions, now, year, month, wholeYear: wholeYear);
    final monthly = _timeframe == InflationTimeframe.monthly;
    final currentByCategory = monthly ? spendIn(now.year, now.month, wholeYear: false) : spendIn(now.year, 0, wholeYear: true);
    // Yearly view: year to date against the same dates of the previous year.
    final baselineByMonth = monthly
        ? [for (final m in baselineMonths) spendIn(m.year, m.month, wholeYear: false)]
        : [spendIn(now.year - 1, 0, wholeYear: true)];

    for (var cat in expenseCategories) {
      if (cat.type == 'person') continue;
      final double currentSpend = currentByCategory[cat.id] ?? 0.0;
      double baselineSpend = 0.0;

      if (monthly) {
        // The average of the baseline months that have records (AN-04).
        for (final m in baselineByMonth) {
          baselineSpend += (m[cat.id] ?? 0.0) / baselineMonths.length;
        }
      } else {
        baselineSpend = baselineByMonth.first[cat.id] ?? 0.0;
      }

      final dollarChange = currentSpend - baselineSpend;
      double inflationRate = 0.0;
      if (baselineSpend > 0) {
        inflationRate = (dollarChange / baselineSpend) * 100.0;
      } else if (currentSpend > 0) {
        inflationRate = 100.0; // New spending started
      }

      totalCurrentSpend += currentSpend;
      totalBaselineSpend += baselineSpend;

      if (currentSpend > 0 || baselineSpend > 0) {
        itemBreakdown.add(CategoryInflationData(
          category: cat,
          currentSpend: currentSpend,
          baselineSpend: baselineSpend,
          dollarChange: dollarChange,
          inflationRate: inflationRate,
        ));
      }
    }

    // Sort categories by highest dollar increase first
    itemBreakdown.sort((a, b) => b.dollarChange.compareTo(a.dollarChange));

    final totalDollarChange = totalCurrentSpend - totalBaselineSpend;
    double overallInflationRate = 0.0;
    if (totalBaselineSpend > 0) {
      overallInflationRate = (totalDollarChange / totalBaselineSpend) * 100.0;
    } else if (totalCurrentSpend > 0) {
      overallInflationRate = 100.0;
    }

    final topInflatedCategory = hasHistory && itemBreakdown.isNotEmpty ? itemBreakdown.first : null;

    // Risk Rating
    String riskRating = 'Low';
    Color riskColor = Colors.green;
    final rateColor = !hasHistory ? Colors.grey : (overallInflationRate > 0 ? AppColors.expense : Colors.green);
    if (!hasHistory) {
      riskRating = 'Unknown';
      riskColor = Colors.grey;
    } else if (overallInflationRate > 25.0) {
      riskRating = 'Severe';
      riskColor = AppColors.expense;
    } else if (overallInflationRate > 15.0) {
      riskRating = 'High';
      riskColor = Colors.orange;
    } else if (overallInflationRate > 5.0) {
      riskRating = 'Moderate';
      riskColor = Colors.amber;
    }

    // Filter by search query
    final filteredBreakdown = itemBreakdown.where((item) =>
        item.category.name.toLowerCase().contains(_searchQuery.toLowerCase())
    ).toList();

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header title & info banner
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'LIFESTYLE INFLATION ANALYZER',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 1.2,
                      color: Colors.grey,
                    ),
                  ),
                  Text(
                    _timeframe == InflationTimeframe.monthly ? 'Monthly Creep Analysis' : 'Yearly Creep Analysis',
                    style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                  ),
                ],
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: riskColor.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: riskColor.withValues(alpha: 0.4)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      !hasHistory ? Icons.history : overallInflationRate > 0 ? Icons.local_fire_department : Icons.verified_user,
                      size: 14,
                      color: riskColor,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      'Risk: $riskRating',
                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: riskColor),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),

          // Controls Row: Timeframe switch & Baseline selection
          Row(
            children: [
              // Segmented Control for Timeframe
              Expanded(
                child: Container(
                  height: 40,
                  decoration: BoxDecoration(
                    color: isDark ? AppColors.dialogDark : Colors.grey.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  padding: const EdgeInsets.all(4),
                  child: Row(
                    children: [
                      Expanded(
                        child: GestureDetector(
                          onTap: () {
                            setState(() {
                              _timeframe = InflationTimeframe.monthly;
                            });
                          },
                          child: Container(
                            decoration: BoxDecoration(
                              color: _timeframe == InflationTimeframe.monthly
                                  ? AppColors.expense
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            alignment: Alignment.center,
                            child: Text(
                              'Monthly View',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                                color: _timeframe == InflationTimeframe.monthly ? Colors.white : (isDark ? Colors.white70 : Colors.black87),
                              ),
                            ),
                          ),
                        ),
                      ),
                      Expanded(
                        child: GestureDetector(
                          onTap: () {
                            setState(() {
                              _timeframe = InflationTimeframe.yearly;
                            });
                          },
                          child: Container(
                            decoration: BoxDecoration(
                              color: _timeframe == InflationTimeframe.yearly
                                  ? AppColors.expense
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            alignment: Alignment.center,
                            child: Text(
                              'Yearly View',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                                color: _timeframe == InflationTimeframe.yearly ? Colors.white : (isDark ? Colors.white70 : Colors.black87),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 12),
              if (_timeframe == InflationTimeframe.monthly)
                DropdownButtonHideUnderline(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      color: isDark ? AppColors.dialogDark : Colors.grey.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: isDark ? Colors.white10 : Colors.black12),
                    ),
                    child: DropdownButton<MonthlyBaseline>(
                      value: _monthlyBaseline,
                      isDense: true,
                      dropdownColor: isDark ? AppColors.insetDark : Colors.white,
                      style: TextStyle(fontSize: 12, color: isDark ? Colors.white : Colors.black87),
                      items: const [
                        DropdownMenuItem(
                          value: MonthlyBaseline.previousMonth,
                          child: Text('vs Prev Month'),
                        ),
                        DropdownMenuItem(
                          value: MonthlyBaseline.sameMonthLastYear,
                          child: Text('vs Same Month Last Year'),
                        ),
                        DropdownMenuItem(
                          value: MonthlyBaseline.threeMonthAverage,
                          child: Text('vs 3-Mo Average'),
                        ),
                      ],
                      onChanged: (val) {
                        if (val != null) {
                          setState(() {
                            _monthlyBaseline = val;
                          });
                        }
                      },
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 20),

          // Hero KPI Cards Grid (4 Cards)
          Row(
            children: [
              // Overall Inflation Rate KPI Card
              Expanded(
                child: GlassmorphismCard(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'OVERALL INFLATION',
                        style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.grey, letterSpacing: 0.8),
                      ),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          Icon(
                            !hasHistory ? Icons.history : overallInflationRate > 0 ? Icons.trending_up : Icons.trending_down,
                            color: rateColor,
                            size: 18,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            rateText(overallInflationRate),
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                              color: rateColor,
                              ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        !hasHistory ? 'Not enough history' : overallInflationRate > 0 ? 'Creep detected' : 'Spending lower so far',
                        style: const TextStyle(fontSize: 10, color: Colors.grey),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 12),

              // Spend Change KPI Card
              Expanded(
                child: GlassmorphismCard(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'NET SPEND DELTA',
                        style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.grey, letterSpacing: 0.8),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        !hasHistory ? '—' : '${totalDollarChange >= 0 ? "+" : ""}${CurrencyFormatter.format(totalDollarChange, currency)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                          color: !hasHistory ? Colors.grey : totalDollarChange > 0 ? AppColors.expense : Colors.green,
                          ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'vs baseline (${CurrencyFormatter.format(totalBaselineSpend, currency)})',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 10, color: Colors.grey),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),

          Row(
            children: [
              // Top Driver KPI Card
              Expanded(
                child: GlassmorphismCard(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'TOP CREEP DRIVER',
                        style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.grey, letterSpacing: 0.8),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        topInflatedCategory != null && topInflatedCategory.dollarChange > 0
                            ? topInflatedCategory.category.name
                            : 'None',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        topInflatedCategory != null && topInflatedCategory.dollarChange > 0
                            ? '+${CurrencyFormatter.format(topInflatedCategory.dollarChange, currency)} increase'
                            : 'No inflation driver',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 10, color: Colors.grey),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 12),

              // Current Period Total Spend
              Expanded(
                child: GlassmorphismCard(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'CURRENT PERIOD SPEND',
                        style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.grey, letterSpacing: 0.8),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        CurrencyFormatter.format(totalCurrentSpend, currency),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        _timeframe == InflationTimeframe.monthly ? DateFormat('MMMM yyyy').format(now) : '${now.year}',
                        style: const TextStyle(fontSize: 10, color: Colors.grey),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 24),

          // Visual FL Chart: Top 5 Categories Baseline vs Current
          if (itemBreakdown.isNotEmpty) ...[
            Text(
              'TOP CATEGORIES: BASELINE vs CURRENT',
              style: TextStyle(fontSize: 10, color: isDark ? Colors.white38 : Colors.black38, fontWeight: FontWeight.bold, letterSpacing: 1.0),
            ),
            const SizedBox(height: 8),
            GlassmorphismCard(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('Spending Comparison', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                      Row(
                        children: [
                          _buildLegendDot(Colors.grey.withValues(alpha: 0.5), 'Baseline'),
                          const SizedBox(width: 12),
                          _buildLegendDot(AppColors.expense, 'Current'),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),
                  SizedBox(
                    height: 200,
                    child: BarChart(
                      BarChartData(
                        alignment: BarChartAlignment.spaceAround,
                        maxY: (itemBreakdown.take(5).map((e) => mathMax(e.currentSpend, e.baselineSpend)).fold(0.0, (m, v) => v > m ? v : m)) * 1.2,
                        barTouchData: BarTouchData(
                          touchTooltipData: BarTouchTooltipData(
                            getTooltipItem: (group, groupIndex, rod, rodIndex) {
                              final catData = itemBreakdown.take(5).toList()[groupIndex];
                              final isBaseline = rodIndex == 0;
                              return BarTooltipItem(
                                '${catData.category.name}\n${isBaseline ? "Baseline" : "Current"}: ${CurrencyFormatter.format(rod.toY, currency)}',
                                TextStyle(color: isDark ? Colors.white : Colors.black, fontWeight: FontWeight.bold, fontSize: 11),
                              );
                            },
                          ),
                        ),
                        titlesData: FlTitlesData(
                          show: true,
                          topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                          rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                          leftTitles: AxisTitles(
                            axisNameWidget: Text(
                              'Amount',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
                                color: isDark ? Colors.white54 : Colors.black54,
                              ),
                            ),
                            axisNameSize: 14,
                            sideTitles: SideTitles(
                              showTitles: true,
                              reservedSize: 40,
                              getTitlesWidget: (value, meta) {
                                if (value < 0) return const SizedBox();
                                // In the user's currency; rupees use K, L and Cr (AN-14).
                                return Text(
                                  CurrencyFormatter.formatCompactMinorUnits(
                                      Money.fromMajorUnits(value, currency).minorUnits, currency),
                                  style: TextStyle(
                                    fontSize: 10,
                                    color: isDark ? Colors.white54 : Colors.black54,
                                  ),
                                );
                              },
                            ),
                          ),
                          bottomTitles: AxisTitles(
                            axisNameWidget: Padding(
                              padding: const EdgeInsets.only(top: 2.0),
                              child: Text(
                                'Categories',
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold,
                                  color: isDark ? Colors.white54 : Colors.black54,
                                ),
                              ),
                            ),
                            axisNameSize: 16,
                            sideTitles: SideTitles(
                              showTitles: true,
                              reservedSize: 20,
                              getTitlesWidget: (value, meta) {
                                final idx = value.toInt();
                                final top5 = itemBreakdown.take(5).toList();
                                if (idx >= 0 && idx < top5.length) {
                                  final name = top5[idx].category.name;
                                  return Padding(
                                    padding: const EdgeInsets.only(top: 4.0),
                                    child: Text(
                                      name.length > 7 ? '${name.substring(0, 6)}…' : name,
                                      style: TextStyle(fontSize: 10, color: isDark ? Colors.white70 : Colors.black87, fontWeight: FontWeight.bold),
                                    ),
                                  );
                                }
                                return const SizedBox.shrink();
                              },
                            ),
                          ),
                        ),
                        gridData: FlGridData(
                          show: true,
                          drawVerticalLine: false,
                          drawHorizontalLine: true,
                          getDrawingHorizontalLine: (value) => FlLine(
                            color: isDark ? Colors.white.withValues(alpha: 0.05) : Colors.black.withValues(alpha: 0.05),
                            strokeWidth: 1,
                            dashArray: [4, 4],
                          ),
                        ),
                        borderData: FlBorderData(
                          show: true,
                          border: Border(
                            bottom: BorderSide(color: isDark ? Colors.white24 : Colors.black26, width: 1),
                            left: BorderSide(color: isDark ? Colors.white24 : Colors.black26, width: 1),
                          ),
                        ),
                        barGroups: itemBreakdown.take(5).toList().asMap().entries.map((entry) {
                          final idx = entry.key;
                          final data = entry.value;
                          return BarChartGroupData(
                            x: idx,
                            barRods: [
                              BarChartRodData(
                                toY: data.baselineSpend,
                                color: isDark ? Colors.white24 : Colors.black12,
                                width: 12,
                                borderRadius: BorderRadius.circular(4),
                              ),
                              BarChartRodData(
                                toY: data.currentSpend,
                                color: AppColors.expense,
                                width: 12,
                                borderRadius: BorderRadius.circular(4),
                              ),
                            ],
                          );
                        }).toList(),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 24),
          ],

          // Category Breakdown List Header & Search
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'CATEGORY BREAKDOWN (${filteredBreakdown.length})',
                style: TextStyle(fontSize: 10, color: isDark ? Colors.white38 : Colors.black38, fontWeight: FontWeight.bold, letterSpacing: 1.0),
              ),
            ],
          ),
          const SizedBox(height: 8),

          // Search Field
          Container(
            height: 40,
            decoration: BoxDecoration(
              color: isDark ? AppColors.dialogDark : Colors.grey.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(12),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: TextField(
              onChanged: (val) {
                setState(() {
                  _searchQuery = val;
                });
              },
              style: const TextStyle(fontSize: 12),
              decoration: const InputDecoration(
                icon: Icon(Icons.search, size: 18, color: Colors.grey),
                hintText: 'Search categories...',
                border: InputBorder.none,
                isDense: true,
              ),
            ),
          ),
          const SizedBox(height: 12),

          // Category Inflation Cards List
          if (filteredBreakdown.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 24.0),
              child: Center(
                child: Text('No categories with spending data found.', style: TextStyle(color: Colors.grey)),
              ),
            )
          else
            ListView.separated(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: filteredBreakdown.length,
              separatorBuilder: (context, index) => const SizedBox(height: 10),
              itemBuilder: (context, index) {
                final item = filteredBreakdown[index];
                final catColor = _parseCategoryColor(item.category.color);
                final isInflated = hasHistory && item.dollarChange > 0;
                final isDeflated = hasHistory && item.dollarChange < 0;

                return GlassmorphismCard(
                  padding: const EdgeInsets.all(14),
                  child: Row(
                    children: [
                      CircleAvatar(
                        radius: 20,
                        backgroundColor: catColor.withValues(alpha: 0.15),
                        child: Icon(
                          CategoryIconHelper.getIcon(item.category.icon),
                          color: catColor,
                          size: 20,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  item.category.name,
                                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                                ),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: isInflated
                                        ? AppColors.expense.withValues(alpha: 0.15)
                                        : (isDeflated ? (isDark ? AppColors.income : AppColors.incomeLight).withValues(alpha: 0.15) : Colors.grey.withValues(alpha: 0.15)),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Text(
                                    rateText(item.inflationRate),
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.bold,
                                      color: isInflated
                                          ? AppColors.expense
                                          : (isDeflated ? (isDark ? AppColors.income : AppColors.incomeLight) : Colors.grey),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  'Current: ${CurrencyFormatter.format(item.currentSpend, currency)}',
                                  style: const TextStyle(fontSize: 11, color: Colors.grey),
                                ),
                                Text(
                                  'Baseline: ${CurrencyFormatter.format(item.baselineSpend, currency)}',
                                  style: const TextStyle(fontSize: 11, color: Colors.grey),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            // Delta change bar
                            Row(
                              children: [
                                Expanded(
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(4),
                                    child: LinearProgressIndicator(
                                      value: (!hasHistory ? 0.0 : item.baselineSpend > 0 ? (item.currentSpend / (item.baselineSpend * 1.5)) : 1.0).clamp(0.0, 1.0),
                                      backgroundColor: isDark ? Colors.white10 : Colors.black12,
                                      valueColor: AlwaysStoppedAnimation<Color>(
                                        isInflated ? AppColors.expense : (isDark ? AppColors.income : AppColors.incomeLight),
                                      ),
                                      minHeight: 4,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  !hasHistory ? '—' : '${isInflated ? "+" : ""}${CurrencyFormatter.format(item.dollarChange, currency)}',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                    color: isInflated ? AppColors.expense : (isDeflated ? (isDark ? AppColors.income : AppColors.incomeLight) : Colors.grey),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          const SizedBox(height: 24),

          // Lifestyle creep notes (fixed wording chosen by the percentage)
          GlassmorphismCard(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Row(
                  children: [
                    Icon(Icons.auto_awesome, color: Colors.amber, size: 18),
                    SizedBox(width: 8),
                    Text(
                      'Lifestyle Creep Notes',
                      style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  hasHistory
                      ? _generateAIRecommendation(overallInflationRate, topInflatedCategory, currency)
                      : 'Not enough history yet: your records start after this baseline period, so there is nothing to compare your spending with.',
                  style: TextStyle(fontSize: 12, height: 1.4, color: isDark ? Colors.white70 : Colors.black87),
                ),
              ],
            ),
          ),
          const SizedBox(height: 30),
        ],
      ),
    );
  }

  double mathMax(double a, double b) => a > b ? a : b;

  Widget _buildLegendDot(Color color, String label) {
    return Row(
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 4),
        Text(label, style: const TextStyle(fontSize: 10, color: Colors.grey)),
      ],
    );
  }

  String _generateAIRecommendation(double inflationRate, CategoryInflationData? topDriver, String currency) {
    if (inflationRate > 20.0) {
      final driverName = topDriver?.category.name ?? 'discretionary items';
      final driverAmount = topDriver != null ? CurrencyFormatter.format(topDriver.dollarChange, currency) : '';
      return '⚠️ High Lifestyle Inflation Alert! Your spending grew by ${inflationRate.toStringAsFixed(1)}% compared to your baseline. The primary driver is "$driverName" with an extra $driverAmount in spending. Consider capping budgets for non-essential categories to protect your monthly savings buffer.';
    } else if (inflationRate > 5.0) {
      return '⚡ Moderate Creep Notice: Your lifestyle expenses have grown by ${inflationRate.toStringAsFixed(1)}%. Reviewing subscription fees and recurring dining expenses can easily bring your spending back inline with historical baselines.';
    } else {
      return '🎉 Excellent Expense Control! Your spending is well within or below your historical baseline (${inflationRate.toStringAsFixed(1)}% change). You are effectively preventing lifestyle creep!';
    }
  }
}
