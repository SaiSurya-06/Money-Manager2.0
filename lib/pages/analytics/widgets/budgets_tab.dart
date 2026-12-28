import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fl_chart/fl_chart.dart';
import '../../../core/finance/ledger_rules.dart';
import '../../../core/utils/currency_formatter.dart';
import '../../../widgets/common/glassmorphism_card.dart';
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

    final isDark = Theme.of(context).brightness == Brightness.dark;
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

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Category Month-over-Month Delta Card
        Text(
          'Category Month-Over-Month Shifts, up to day ${now.day}',
          style: TextStyle(
            fontSize: 10, 
            color: isDark ? Colors.white38 : Colors.black38, 
            fontWeight: FontWeight.bold, 
            letterSpacing: 1.0
          ),
        ),
        const SizedBox(height: 8),
        GlassmorphismCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            children: [
              if (deltas.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 20),
                  child: Center(child: Text('Not enough data to show shifts.', style: TextStyle(color: Colors.grey))),
                )
              else
                ListView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: math.min(deltas.length, 5),
                  itemBuilder: (context, index) {
                    final item = deltas[index];
                    final diff = item['diff'] as double;
                    final pct = item['pct'] as double;
                    final isUp = diff > 0;

                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6.0),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(item['name'] as String, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                                const SizedBox(height: 2),
                                Text(
                                  '${CurrencyFormatter.format(item['prev'] as double, currency)} → ${CurrencyFormatter.format(item['current'] as double, currency)}',
                                  style: const TextStyle(fontSize: 10, color: Colors.grey),
                                ),
                              ],
                            ),
                          ),
                          Row(
                            children: [
                              Icon(
                                isUp ? Icons.arrow_upward : (diff == 0 ? Icons.remove : Icons.arrow_downward),
                                color: diff == 0 ? Colors.grey : (isUp ? AppColors.expense : Colors.green),
                                size: 14,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                '${diff == 0 ? '0.0%' : (item['prev'] as double) <= 0 ? 'New' : '${isUp ? '+' : ''}${pct.toStringAsFixed(1)}%'}' 
                                ' (${CurrencyFormatter.format(diff.abs(), currency)})',
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 12,
                                  color: diff == 0 ? Colors.grey : (isUp ? AppColors.expense : Colors.green),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    );
                  },
                ),
            ],
          ),
        ),

        const SizedBox(height: 16),

        // Budget Burn-Down Line Chart
        Text(
          'Budget Burn-Down Cumulative Pace',
          style: TextStyle(
            fontSize: 10, 
            color: isDark ? Colors.white38 : Colors.black38, 
            fontWeight: FontWeight.bold, 
            letterSpacing: 1.0
          ),
        ),
        const SizedBox(height: 8),
        GlassmorphismCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Cumulative Budget Usage (Relative % Scale)',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
              ),
              const SizedBox(height: 6),
              const Text(
                'Tracks average category spending percentage relative to individual budget limits.',
                style: TextStyle(color: Colors.grey, fontSize: 11),
              ),
              const SizedBox(height: 24),
              SizedBox(
                height: 200,
                child: LineChart(
                  LineChartData(
                    gridData: FlGridData(
                      show: true,
                      drawVerticalLine: false,
                      getDrawingHorizontalLine: (value) => FlLine(
                        color: isDark ? Colors.white12 : Colors.black.withValues(alpha: 0.04),
                        strokeWidth: 1,
                      ),
                    ),
                    titlesData: FlTitlesData(
                      leftTitles: AxisTitles(
                        sideTitles: SideTitles(
                          showTitles: true,
                          reservedSize: 36,
                          getTitlesWidget: (value, meta) {
                            if (!budgetAxisLabelShown(value, meta.appliedInterval)) return const SizedBox.shrink();
                            return Text('${value.toInt()}%', style: const TextStyle(fontSize: 10, color: Colors.grey));
                          },
                        ),
                      ),
                      rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                      topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                      bottomTitles: AxisTitles(
                        sideTitles: SideTitles(
                          showTitles: true,
                          getTitlesWidget: (value, meta) {
                            final idx = value.toInt();
                            if (idx > 0 && idx <= daysInMonth && idx % 5 == 0) {
                              return Text('Day $idx', style: const TextStyle(fontSize: 10, color: Colors.grey));
                            }
                            return const SizedBox.shrink();
                          },
                        ),
                      ),
                    ),
                    borderData: FlBorderData(show: false),
                    lineBarsData: [
                      // 1. Target linear trajectory
                      LineChartBarData(
                        spots: onTrackSpots,
                        isCurved: false,
                        color: Colors.grey.withValues(alpha: 0.4),
                        dashArray: [5, 5],
                        dotData: const FlDotData(show: false),
                      ),
                      // 2. Actual spending trajectory
                      LineChartBarData(
                        spots: actualSpots,
                        isCurved: true,
                        color: runningActualPct > 100.0 ? AppColors.expense : (isDark ? AppColors.income : AppColors.incomeLight),
                        barWidth: 3,
                        isStrokeCapRound: true,
                        dotData: const FlDotData(show: false),
                        belowBarData: BarAreaData(
                          show: true,
                          color: (runningActualPct > 100.0 ? AppColors.expense : (isDark ? AppColors.income : AppColors.incomeLight)).withValues(alpha: 0.08),
                        ),
                      ),
                      // 3. Projected pace trajectory
                      LineChartBarData(
                        spots: projectedSpots,
                        isCurved: false,
                        color: (isDark ? AppColors.goldHighlightDk : AppColors.gold).withValues(alpha: 0.4),
                        barWidth: 2,
                        dashArray: [5, 5],
                        dotData: const FlDotData(show: false),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  _buildChartLegendItem('Projected Pace', isDark ? AppColors.goldHighlightDk : AppColors.gold, isDashed: true),
                  const SizedBox(width: 16),
                  _buildChartLegendItem('Actual Spend', runningActualPct > 100.0 ? AppColors.expense : (isDark ? AppColors.income : AppColors.incomeLight)),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildChartLegendItem(String label, Color color, {bool isDashed = false}) {
    return Row(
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
          Container(
            width: 14,
            height: 3,
            decoration: BoxDecoration(
              color: color,
            ),
          ),
        const SizedBox(width: 6),
        Text(label, style: const TextStyle(fontSize: 10, color: Colors.grey)),
      ],
    );
  }
}
