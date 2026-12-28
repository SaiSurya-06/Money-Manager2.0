import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fl_chart/fl_chart.dart';
import '../../../core/finance/ledger_rules.dart';
import '../../../core/utils/currency_formatter.dart';
import '../../../widgets/common/glassmorphism_card.dart';
import '../../../widgets/common/page_hero.dart';
import '../../../core/analytics/analyzers/budget_analyzer.dart';
import '../../../models/budget.dart';
import '../../../providers/transactions_provider.dart' hide DateTimeRange;
import '../../../providers/auth_provider.dart';
import '../trend_analytics_page.dart';
import '../../../theme/app_theme.dart';

/// Whether the y-axis label at [value] is drawn. fl_chart also labels the axis ends, and an end off the
/// [interval] grid (154%) would sit on top of the gridline label next to it (150%), so only grid values show.
@visibleForTesting
bool budgetAxisLabelShown(double value, double interval) {
  final steps = value / interval;
  return (steps - steps.round()).abs() < 1e-6;
}

class BudgetsTab extends ConsumerWidget {
  const BudgetsTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final derivedValues = ref.watch(derivedAnalyticsProvider);
    // The burn-down compares this month's spending with this month's budgets, whichever
    // month the Money Map is browsing, and leaves out entries excluded from budgets (Audit v2 #64).
    final budgets = ref.watch(currentMonthBudgetsProvider).valueOrNull?.budgets ?? const <Budget>[];
    final ledger = ref.watch(transactionsProvider.select((s) => s.transactions));

    final text = Theme.of(context).textTheme;
    final palette = AppPalette.of(context);
    final scaler = MediaQuery.textScalerOf(context); // room for axis text grows with the phone's text size
    final currency = ref.watch(authProvider).profile?.preferredCurrency ?? 'USD';

    final categoryMap = derivedValues.categoryMap;
    final daysInMonth = derivedValues.daysInMonth;

    final now = DateTime.now();
    final currentYear = now.year;
    final currentMonth = now.month;

    // Calculate category spends for MoM Delta (current vs last month), from the whole ledger:
    // the date range would empty either month (AN-02). Both stop at today's day of the month,
    // so part of this month is not set against all of the last (AN-03).
    final thisMonthTxs = LedgerRules.categoryTransactions(ledger).where((tx) =>
        tx.date.year == currentYear && tx.date.month == currentMonth && tx.date.day <= now.day).toList();

    final prevMonth = currentMonth == 1 ? 12 : currentMonth - 1;
    final prevYear = currentMonth == 1 ? currentYear - 1 : currentYear;

    final prevMonthTxs = LedgerRules.categoryTransactions(ledger).where((tx) =>
        tx.date.year == prevYear && tx.date.month == prevMonth && tx.date.day <= now.day).toList();

    final Map<int, double> thisMonthCatSpend = {};
    for (var tx in thisMonthTxs) {
      if (tx.type == 'expense') {
        thisMonthCatSpend[tx.categoryId] = (thisMonthCatSpend[tx.categoryId] ?? 0.0) + tx.amount;
      }
    }

    final Map<int, double> prevMonthCatSpend = {};
    for (var tx in prevMonthTxs) {
      if (tx.type == 'expense') {
        prevMonthCatSpend[tx.categoryId] = (prevMonthCatSpend[tx.categoryId] ?? 0.0) + tx.amount;
      }
    }

    // Set of all category IDs touched
    final allTouchedCats = {...thisMonthCatSpend.keys, ...prevMonthCatSpend.keys};

    final List<Map<String, dynamic>> deltas = [];
    for (var catId in allTouchedCats) {
      final catName = categoryMap[catId]?.name ?? 'Other';
      final currentSpend = thisMonthCatSpend[catId] ?? 0.0;
      final prevSpend = prevMonthCatSpend[catId] ?? 0.0;
      final diffVal = currentSpend - prevSpend;
      double pct = 0.0;
      if (prevSpend > 0) {
        pct = (diffVal / prevSpend) * 100.0;
      }
      deltas.add({
        'name': catName,
        'current': currentSpend,
        'prev': prevSpend,
        'diff': diffVal,
        'pct': pct,
      });
    }
    // Sort highest increase/decrease first
    deltas.sort((a, b) => (b['diff'] as double).abs().compareTo((a['diff'] as double).abs()));

    // Cumulative budget burn-down lines data preparation
    // Relative to category budgets instead of absolute numbers
    final List<FlSpot> actualSpots = [];
    final List<FlSpot> onTrackSpots = [];
    final List<FlSpot> projectedSpots = [];

    final categoriesWithBudgets = budgets.where((b) => b.limitAmount > 0).toList();
    final int todayDay = now.day;
    final int numCats = categoriesWithBudgets.length;

    // Calculate category-specific daily burn rates
    final Map<int, double> catDailyBurn = {};
    final monthKey = now.toIso8601String().substring(0, 7);
    final Map<int, Map<int, int>> spentByDay = {
      for (var b in categoriesWithBudgets) b.categoryId: budgetSpentByDay(ledger, b.categoryId, monthKey),
    };
    for (var b in categoriesWithBudgets) {
      final totalSpent = spentByDay[b.categoryId]!.values.fold(0, (a, c) => a + c) / 100;
      catDailyBurn[b.categoryId] = todayDay > 0 ? (totalSpent / todayDay) : 0.0;
    }

    for (int day = 1; day <= daysInMonth; day++) {
      // 1. Linear "On Track" line: 0% to 100%
      onTrackSpots.add(FlSpot(day.toDouble(), (day / daysInMonth) * 100.0));

      // 2. Actual percentage cumulative spend (only up to today)
      if (day <= todayDay) {
        double totalPctSpent = 0.0;
        for (var b in categoriesWithBudgets) {
          final spentToDay = spentByDay[b.categoryId]!.entries
              .where((e) => e.key <= day)
              .fold(0, (sum, e) => sum + e.value) / 100;
          totalPctSpent += (spentToDay / b.limitAmount) * 100.0;
        }
        final double avgPctSpent = numCats > 0 ? (totalPctSpent / numCats) : 0.0;
        actualSpots.add(FlSpot(day.toDouble(), avgPctSpent));
      }

      // 3. Projected cumulative pace line
      double totalProjPctSpent = 0.0;
      for (var b in categoriesWithBudgets) {
        final dailyBurn = catDailyBurn[b.categoryId] ?? 0.0;
        final projSpent = dailyBurn * day;
        totalProjPctSpent += (projSpent / b.limitAmount) * 100.0;
      }
      final double avgProjPctSpent = numCats > 0 ? (totalProjPctSpent / numCats) : 0.0;
      projectedSpots.add(FlSpot(day.toDouble(), avgProjPctSpent));
    }

    double runningActualPct = 0.0;
    if (actualSpots.isNotEmpty) {
      runningActualPct = actualSpots.last.y;
    }

    final actualColor = runningActualPct > 100.0 ? palette.expense : palette.gold;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Category Month-over-Month Delta: the biggest shift leads
        PageHero(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Category Month-Over-Month Shifts, up to day ${now.day}',
                style: deltas.isEmpty ? text.headlineMedium : text.labelMedium,
              ),
              const SizedBox(height: 8),
              if (deltas.isEmpty)
                Text('Not enough data to show shifts.', style: text.bodyMedium?.copyWith(color: palette.muted))
              else
                _buildLeadShift(context, deltas.first, currency),
            ],
          ),
        ),

        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (deltas.length > 1) ...[
                GlassmorphismCard(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  child: ListView.builder(
                    shrinkWrap: true,
                    padding: EdgeInsets.zero,
                    physics: const NeverScrollableScrollPhysics(),
                    itemCount: math.min(deltas.length, 5) - 1,
                    itemBuilder: (context, index) => _buildShiftRow(context, deltas[index + 1], currency),
                  ),
                ),
                const SizedBox(height: 24),
              ],

              // Budget Burn-Down Line Chart
              Text('Budget Burn-Down Cumulative Pace', style: text.titleMedium),
              const SizedBox(height: 8),
              GlassmorphismCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Cumulative Budget Usage (Relative % Scale)', style: text.titleSmall),
                    const SizedBox(height: 4),
                    Text(
                      'Tracks average category spending percentage relative to individual budget limits.',
                      style: text.bodySmall,
                    ),
                    const SizedBox(height: 24),
                    SizedBox(
                      height: 200,
                      child: Padding(
                        padding: const EdgeInsets.only(right: 8), // half of the last day
                        child: LineChart(
                          LineChartData(
                            gridData: FlGridData(
                              show: true,
                              drawVerticalLine: false,
                              getDrawingHorizontalLine: (value) => FlLine(color: palette.line, strokeWidth: 1),
                            ),
                            titlesData: FlTitlesData(
                              leftTitles: AxisTitles(
                                sideTitles: SideTitles(
                                  showTitles: true,
                                  reservedSize: scaler.scale(40),
                                  getTitlesWidget: (value, meta) {
                                    if (!budgetAxisLabelShown(value, meta.appliedInterval)) return const SizedBox.shrink();
                                    return SideTitleWidget(
                                      axisSide: meta.axisSide,
                                      child: Text('${value.toInt()}%', style: text.labelSmall),
                                    );
                                  },
                                ),
                              ),
                              rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                              topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                              bottomTitles: AxisTitles(
                                sideTitles: SideTitles(
                                  showTitles: true,
                                  reservedSize: scaler.scale(24),
                                  getTitlesWidget: (value, meta) {
                                    final idx = value.toInt();
                                    // Large text leaves room for every other label only.
                                    if (idx > 0 && idx <= daysInMonth && idx % (scaler.scale(1) > 1.1 ? 10 : 5) == 0) {
                                      return Padding(
                                        padding: const EdgeInsets.only(top: 4),
                                        child: Text('Day $idx', style: text.labelSmall),
                                      );
                                    }
                                    return const SizedBox.shrink();
                                  },
                                ),
                              ),
                            ),
                            borderData: FlBorderData(
                              border: Border(bottom: BorderSide(color: palette.muted.withValues(alpha: 0.5))),
                            ),
                            lineTouchData: LineTouchData(
                              touchTooltipData: LineTouchTooltipData(
                                getTooltipColor: (_) => palette.raised,
                                tooltipBorder: BorderSide(color: palette.line),
                                getTooltipItems: (spots) => [
                                  for (final spot in spots)
                                    LineTooltipItem(
                                      '${const ['On Track', 'Actual Spend', 'Projected Pace'][spot.barIndex]} ${spot.y.toStringAsFixed(1)}%',
                                      text.labelMedium!.copyWith(color: palette.ink),
                                    ),
                                ],
                              ),
                            ),
                            lineBarsData: [
                              // 1. Target linear trajectory
                              LineChartBarData(
                                spots: onTrackSpots,
                                isCurved: false,
                                color: palette.ink.withValues(alpha: 0.35),
                                barWidth: 1,
                                dotData: const FlDotData(show: false),
                              ),
                              // 2. Actual spending trajectory
                              LineChartBarData(
                                spots: actualSpots,
                                isCurved: true,
                                preventCurveOverShooting: true, // a running total never falls
                                color: actualColor,
                                barWidth: 2,
                                isStrokeCapRound: true,
                                dotData: const FlDotData(show: false),
                                belowBarData: BarAreaData(
                                  show: true,
                                  color: actualColor.withValues(alpha: 0.08),
                                ),
                              ),
                              // 3. Projected pace trajectory
                              LineChartBarData(
                                spots: projectedSpots,
                                isCurved: false,
                                color: palette.muted,
                                barWidth: 2,
                                dashArray: [5, 5],
                                dotData: const FlDotData(show: false),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Center(
                      child: Wrap(
                        alignment: WrapAlignment.center,
                        spacing: 16,
                        runSpacing: 4,
                        children: [
                          _buildChartLegendItem('Projected Pace', palette.muted, text.labelSmall, isDashed: true),
                          _buildChartLegendItem('Actual Spend', actualColor, text.labelSmall),
                          _buildChartLegendItem('On Track', palette.ink.withValues(alpha: 0.35), text.labelSmall),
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

  /// More spending than last month is worse, less is better.
  Color _shiftColor(double diff, AppPalette palette) =>
      diff == 0 ? palette.muted : (diff > 0 ? palette.expense : palette.income);

  IconData _shiftIcon(double diff) =>
      diff > 0 ? Icons.arrow_upward : (diff == 0 ? Icons.remove : Icons.arrow_downward);

  String _shiftPercent(Map<String, dynamic> item) {
    final diff = item['diff'] as double;
    if (diff == 0) return '0.0%';
    if ((item['prev'] as double) <= 0) return 'New';
    return '${diff > 0 ? '+' : ''}${(item['pct'] as double).toStringAsFixed(1)}%';
  }

  String _shiftAmounts(Map<String, dynamic> item, String currency) =>
      '${CurrencyFormatter.format(item['prev'] as double, currency)} → '
      '${CurrencyFormatter.format(item['current'] as double, currency)}';

  Widget _buildLeadShift(BuildContext context, Map<String, dynamic> item, String currency) {
    final text = Theme.of(context).textTheme;
    final palette = AppPalette.of(context);
    final diff = item['diff'] as double;
    final color = _shiftColor(diff, palette);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(item['name'] as String, style: text.titleLarge),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Row(
            children: [
              Icon(_shiftIcon(diff), color: color, size: 32),
              const SizedBox(width: 4),
              Text.rich(
                TextSpan(
                  // The shifts are ranked by amount, and a category new this month reads +0.0%.
                  text: CurrencyFormatter.format(diff.abs(), currency),
                  style: text.displayMedium?.copyWith(color: color),
                  children: [
                    TextSpan(text: ' ${_shiftPercent(item)}', style: text.headlineMedium?.copyWith(color: color)),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 4),
        Text(_shiftAmounts(item, currency), style: text.labelLarge?.copyWith(color: palette.muted)),
      ],
    );
  }

  Widget _buildShiftRow(BuildContext context, Map<String, dynamic> item, String currency) {
    final text = Theme.of(context).textTheme;
    final palette = AppPalette.of(context);
    final diff = item['diff'] as double;
    final color = _shiftColor(diff, palette);

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(item['name'] as String, style: text.titleSmall),
                Text(_shiftAmounts(item, currency), style: text.bodySmall),
              ],
            ),
          ),
          const SizedBox(width: 8),
          MergeSemantics(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Row(
                  children: [
                    Icon(_shiftIcon(diff), color: color, size: 16),
                    const SizedBox(width: 4),
                    Text(
                      CurrencyFormatter.format(diff.abs(), currency),
                      style: text.titleSmall?.copyWith(color: color),
                    ),
                  ],
                ),
                Text('(${_shiftPercent(item)})', style: text.bodySmall),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildChartLegendItem(String label, Color color, TextStyle? style, {bool isDashed = false}) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (isDashed)
          Row(
            children: [
              Container(width: 4, height: 2, color: color),
              const SizedBox(width: 2),
              Container(width: 4, height: 2, color: color),
              const SizedBox(width: 2),
              Container(width: 4, height: 2, color: color),
            ],
          )
        else
          Container(width: 16, height: 2, color: color),
        const SizedBox(width: 8),
        Text(label, style: style),
      ],
    );
  }
}
