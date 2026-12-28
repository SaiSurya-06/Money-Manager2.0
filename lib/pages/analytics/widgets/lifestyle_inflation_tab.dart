import '../../../core/finance/ledger_rules.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:fl_chart/fl_chart.dart';
import '../../../core/utils/currency_formatter.dart';
import '../../../core/utils/money.dart';
import '../../../core/utils/category_icon_helper.dart';
import '../../../widgets/common/empty_state.dart';
import '../../../widgets/common/glassmorphism_card.dart';
import '../../../widgets/common/icon_tile.dart';
import '../../../widgets/common/menu_text.dart';
import '../../../widgets/common/page_hero.dart';
import '../../../widgets/common/segment_track.dart';
import '../../../widgets/common/status_pill.dart';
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
    final text = Theme.of(context).textTheme;
    final palette = AppPalette.of(context);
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
    Color? riskColor = palette.income;
    final rateColor = !hasHistory ? palette.muted : (overallInflationRate > 0 ? palette.expense : palette.income);
    if (!hasHistory) {
      riskRating = 'Unknown';
      riskColor = null;
    } else if (overallInflationRate > 25.0) {
      riskRating = 'Severe';
      riskColor = palette.expense;
    } else if (overallInflationRate > 15.0) {
      riskRating = 'High';
      riskColor = palette.gold;
    } else if (overallInflationRate > 5.0) {
      riskRating = 'Moderate';
      riskColor = palette.gold;
    }

    // Filter by search query
    final filteredBreakdown = itemBreakdown.where((item) =>
        item.category.name.toLowerCase().contains(_searchQuery.toLowerCase())
    ).toList();

    final baselineColor = palette.muted.withValues(alpha: 0.5);
    final scaler = MediaQuery.textScalerOf(context); // room for axis text grows with the phone's text size

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        PageHero(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('LIFESTYLE INFLATION ANALYZER', style: text.labelMedium),
              Text(
                _timeframe == InflationTimeframe.monthly ? 'Monthly Creep Analysis' : 'Yearly Creep Analysis',
                style: text.titleMedium,
              ),
              const SizedBox(height: 16),

              // Timeframe switch & Baseline selection
              SegmentTrack([
                (
                  label: 'Monthly View',
                  selected: _timeframe == InflationTimeframe.monthly,
                  color: null,
                  onTap: () {
                    setState(() {
                      _timeframe = InflationTimeframe.monthly;
                    });
                  },
                ),
                (
                  label: 'Yearly View',
                  selected: _timeframe == InflationTimeframe.yearly,
                  color: null,
                  onTap: () {
                    setState(() {
                      _timeframe = InflationTimeframe.yearly;
                    });
                  },
                ),
              ]),
              if (_timeframe == InflationTimeframe.monthly) ...[
                const SizedBox(height: 8),
                DropdownButtonFormField<MonthlyBaseline>(
                  value: _monthlyBaseline,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  ),
                  style: text.dropdown,
                  items: const [
                    DropdownMenuItem(
                      value: MonthlyBaseline.previousMonth,
                      child: MenuText('vs Prev Month'),
                    ),
                    DropdownMenuItem(
                      value: MonthlyBaseline.sameMonthLastYear,
                      child: MenuText('vs Same Month Last Year'),
                    ),
                    DropdownMenuItem(
                      value: MonthlyBaseline.threeMonthAverage,
                      child: MenuText('vs 3-Mo Average'),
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
              ],
              const SizedBox(height: 24),

              // Overall Inflation Rate leads
              Text('OVERALL INFLATION', style: text.labelMedium),
              const SizedBox(height: 4),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  children: [
                    Icon(
                      !hasHistory ? Icons.history : overallInflationRate > 0 ? Icons.trending_up : Icons.trending_down,
                      color: rateColor,
                      size: 32,
                    ),
                    const SizedBox(width: 8),
                    Text(rateText(overallInflationRate), style: text.displayMedium?.copyWith(color: rateColor)),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  StatusPill(
                    'Risk: $riskRating',
                    icon: !hasHistory
                        ? Icons.history
                        : overallInflationRate > 0 ? Icons.local_fire_department : Icons.verified_user,
                    color: riskColor,
                  ),
                  Text(
                    !hasHistory
                        ? 'Not enough history'
                        : overallInflationRate > 0 ? 'Creep detected' : 'Spending lower so far',
                    style: text.bodySmall,
                  ),
                ],
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // The figures behind the rate
              GlassmorphismCard(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                child: Column(
                  children: [
                    // Spend Change
                    _buildStatRow(
                      'NET SPEND DELTA',
                      !hasHistory
                          ? '—'
                          : '${totalDollarChange >= 0 ? "+" : ""}${CurrencyFormatter.format(totalDollarChange, currency)}',
                      'vs baseline (${CurrencyFormatter.format(totalBaselineSpend, currency)})',
                      color: !hasHistory ? palette.muted : totalDollarChange > 0 ? palette.expense : palette.income,
                    ),
                    const Divider(),
                    // Top Driver
                    _buildStatRow(
                      'TOP CREEP DRIVER',
                      topInflatedCategory != null && topInflatedCategory.dollarChange > 0
                          ? topInflatedCategory.category.name
                          : 'None',
                      topInflatedCategory != null && topInflatedCategory.dollarChange > 0
                          ? '+${CurrencyFormatter.format(topInflatedCategory.dollarChange, currency)} increase'
                          : 'No inflation driver',
                      isName: true,
                    ),
                    const Divider(),
                    // Current Period Total Spend
                    _buildStatRow(
                      'CURRENT PERIOD SPEND',
                      CurrencyFormatter.format(totalCurrentSpend, currency),
                      _timeframe == InflationTimeframe.monthly ? DateFormat('MMMM yyyy').format(now) : '${now.year}',
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 24),

              // Visual FL Chart: Top 5 Categories Baseline vs Current
              if (itemBreakdown.isNotEmpty) ...[
                Text('TOP CATEGORIES: BASELINE vs CURRENT', style: text.titleMedium),
                const SizedBox(height: 8),
                GlassmorphismCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        spacing: 12,
                        children: [
                          Expanded(child: Text('Spending Comparison', style: text.titleSmall)),
                          _buildLegendDot(baselineColor, 'Baseline'),
                          _buildLegendDot(AppColors.gold, 'Current'),
                        ],
                      ),
                      const SizedBox(height: 16),
                      SizedBox(
                        height: 200,
                        child: BarChart(
                          BarChartData(
                            alignment: BarChartAlignment.spaceAround,
                            maxY: (itemBreakdown
                                    .take(5)
                                    .map((e) => mathMax(e.currentSpend, e.baselineSpend))
                                    .fold(0.0, (m, v) => v > m ? v : m)) *
                                1.2,
                            barTouchData: BarTouchData(
                              touchTooltipData: BarTouchTooltipData(
                                getTooltipColor: (_) => palette.raised,
                                tooltipBorder: BorderSide(color: palette.line),
                                getTooltipItem: (group, groupIndex, rod, rodIndex) {
                                  final catData = itemBreakdown.take(5).toList()[groupIndex];
                                  final isBaseline = rodIndex == 0;
                                  return BarTooltipItem(
                                    '${catData.category.name}\n${isBaseline ? "Baseline" : "Current"}: '
                                    '${CurrencyFormatter.format(rod.toY, currency)}',
                                    text.labelMedium!.copyWith(color: palette.ink),
                                  );
                                },
                              ),
                            ),
                            titlesData: FlTitlesData(
                              show: true,
                              topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                              rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                              leftTitles: AxisTitles(
                                axisNameWidget: Text('Amount', style: text.labelSmall),
                                axisNameSize: scaler.scale(16),
                                sideTitles: SideTitles(
                                  showTitles: true,
                                  reservedSize: scaler.scale(56),
                                  getTitlesWidget: (value, meta) {
                                    // The top end has a label only where it also has a gridline.
                                    final past = value / meta.appliedInterval % 1;
                                    final loose = value == meta.max && past > 0.01 && past < 0.99;
                                    if (value < 0 || loose) return const SizedBox();
                                    // In the user's currency; rupees use K, L and Cr (AN-14).
                                    return SideTitleWidget(
                                      axisSide: meta.axisSide,
                                      child: Text(
                                        CurrencyFormatter.formatCompactMinorUnits(
                                            Money.fromMajorUnits(value, currency).minorUnits, currency),
                                        style: text.labelSmall,
                                      ),
                                    );
                                  },
                                ),
                              ),
                              bottomTitles: AxisTitles(
                                axisNameWidget: Padding(
                                  padding: const EdgeInsets.only(top: 4),
                                  child: Text('Categories', style: text.labelSmall),
                                ),
                                axisNameSize: scaler.scale(20),
                                sideTitles: SideTitles(
                                  showTitles: true,
                                  reservedSize: scaler.scale(24),
                                  getTitlesWidget: (value, meta) {
                                    final idx = value.toInt();
                                    final top5 = itemBreakdown.take(5).toList();
                                    if (idx >= 0 && idx < top5.length) {
                                      return Padding(
                                        padding: const EdgeInsets.only(top: 4),
                                        child: SizedBox(
                                          width: meta.parentAxisSize / top5.length - 4,
                                          child: Text(
                                            top5[idx].category.name,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            textAlign: TextAlign.center,
                                            style: text.labelSmall,
                                          ),
                                        ),
                                      );
                                    }
                                    return const SizedBox.shrink();
                                  },
                                ),
                              ),
                            ),
                            gridData: FlGridData(
                              drawVerticalLine: false,
                              getDrawingHorizontalLine: (_) => FlLine(color: palette.line, strokeWidth: 1),
                            ),
                            borderData: FlBorderData(
                              border: Border(bottom: BorderSide(color: palette.muted.withValues(alpha: 0.5))),
                            ),
                            barGroups: itemBreakdown.take(5).toList().asMap().entries.map((entry) {
                              final idx = entry.key;
                              final data = entry.value;
                              return BarChartGroupData(
                                x: idx,
                                barRods: [
                                  BarChartRodData(
                                    toY: data.baselineSpend,
                                    color: baselineColor,
                                    width: 12,
                                    borderRadius: const BorderRadius.vertical(top: Radius.circular(4)),
                                  ),
                                  BarChartRodData(
                                    toY: data.currentSpend,
                                    color: AppColors.gold,
                                    width: 12,
                                    borderRadius: const BorderRadius.vertical(top: Radius.circular(4)),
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
              Text('CATEGORY BREAKDOWN (${filteredBreakdown.length})', style: text.titleMedium),
              const SizedBox(height: 8),
              TextField(
                onChanged: (val) {
                  setState(() {
                    _searchQuery = val;
                  });
                },
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search),
                  hintText: 'Search categories...',
                  contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                ),
              ),
              const SizedBox(height: 8),

              // Category Inflation Cards List
              if (filteredBreakdown.isEmpty)
                const EmptyState('No categories with spending data found.', icon: Icons.search_off)
              else
                ListView.separated(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  padding: EdgeInsets.zero,
                  itemCount: filteredBreakdown.length,
                  separatorBuilder: (context, index) => const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    final item = filteredBreakdown[index];
                    final catColor = _parseCategoryColor(item.category.color);
                    final isInflated = hasHistory && item.dollarChange > 0;
                    final isDeflated = hasHistory && item.dollarChange < 0;
                    final changeColor = isInflated ? palette.expense : (isDeflated ? palette.income : palette.muted);

                    return GlassmorphismCard(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          IconTile(CategoryIconHelper.getIcon(item.category.icon), color: catColor),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        item.category.name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: text.titleSmall,
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Text(
                                      !hasHistory
                                          ? '—'
                                          : '${isInflated ? "+" : ""}${CurrencyFormatter.format(item.dollarChange, currency)}',
                                      style: text.titleSmall?.copyWith(color: changeColor),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        'Current: ${CurrencyFormatter.format(item.currentSpend, currency)}',
                                        style: text.bodySmall,
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Text(
                                      rateText(item.inflationRate),
                                      style: text.labelMedium?.copyWith(color: changeColor),
                                    ),
                                  ],
                                ),
                                Text(
                                  'Baseline: ${CurrencyFormatter.format(item.baselineSpend, currency)}',
                                  style: text.bodySmall,
                                ),
                                const SizedBox(height: 8),
                                // Delta change bar
                                LinearProgressIndicator(
                                  value: (!hasHistory
                                          ? 0.0
                                          : item.baselineSpend > 0 ? (item.currentSpend / (item.baselineSpend * 1.5)) : 1.0)
                                      .clamp(0.0, 1.0),
                                  color: isInflated ? palette.expense : AppColors.gold,
                                  borderRadius: BorderRadius.circular(4),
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
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.auto_awesome, color: palette.gold, size: 20),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Lifestyle Creep Notes', style: text.titleSmall),
                          const SizedBox(height: 4),
                          Text(
                            hasHistory
                                ? _generateAIRecommendation(overallInflationRate, topInflatedCategory, currency)
                                : 'Not enough history yet: your records start after this baseline period, so there is nothing to compare your spending with.',
                            style: text.bodyMedium?.copyWith(color: palette.muted),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// One of the figures behind the rate: what it is on the left, the figure on the right. A long figure shrinks, because
  /// a cut-off amount reads as a smaller one; a long name is cut.
  Widget _buildStatRow(String label, String value, String caption, {Color? color, bool isName = false}) {
    final text = Theme.of(context).textTheme;
    final style = text.titleMedium?.copyWith(color: color);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Row(
        spacing: 16,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: text.labelMedium),
                Text(caption, style: text.bodySmall),
              ],
            ),
          ),
          Expanded(
            child: isName
                ? Text(value, maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.end, style: style)
                : FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerRight,
                    child: Text(value, style: style),
                  ),
          ),
        ],
      ),
    );
  }

  double mathMax(double a, double b) => a > b ? a : b;

  Widget _buildLegendDot(Color color, String label) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 4),
        Text(label, style: Theme.of(context).textTheme.labelSmall),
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
