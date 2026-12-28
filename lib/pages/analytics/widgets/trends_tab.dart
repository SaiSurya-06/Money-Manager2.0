import '../../../core/finance/ledger_rules.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:fl_chart/fl_chart.dart';
import '../../../core/utils/category_icon_helper.dart';
import '../../../core/utils/currency_formatter.dart';
import '../../../widgets/common/empty_state.dart';
import '../../../widgets/common/glassmorphism_card.dart';
import '../../../widgets/common/icon_tile.dart';
import '../../../widgets/common/menu_text.dart';
import '../../../widgets/common/page_hero.dart';
import '../../../providers/categories_provider.dart';
import '../../../providers/auth_provider.dart';
import '../trend_analytics_page.dart';
import '../../../theme/app_theme.dart';

class TrendsTab extends ConsumerStatefulWidget {
  const TrendsTab({super.key});

  @override
  ConsumerState<TrendsTab> createState() => _TrendsTabState();
}

class _TrendsTabState extends ConsumerState<TrendsTab> {
  int? _selectedTrendsCategoryId;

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
    final derivedValues = ref.watch(derivedAnalyticsProvider);
    final transactions = LedgerRules.categoryTransactions(derivedValues.filteredTransactions);

    final expenseCategories = categories.where((c) => c.type == 'expense' || c.type == 'both').toList();
    if (expenseCategories.isEmpty) {
      return const PageHero(child: EmptyState('No expense categories found.', icon: Icons.trending_up));
    }

    _selectedTrendsCategoryId ??= expenseCategories.first.id;

    final selectedCategory = expenseCategories.firstWhere(
      (c) => c.id == _selectedTrendsCategoryId,
      orElse: () => expenseCategories.first,
    );

    final now = DateTime.now();
    final List<MapEntry<String, double>> last6MonthsSpend = [];
    for (int i = 5; i >= 0; i--) {
      final date = DateTime(now.year, now.month - i, 1);
      final label = DateFormat('MMM').format(date);

      // Year and month, not a formatted date per row: that cost grew with the ledger (AN-15).
      final monthSpend = transactions.where((tx) =>
          tx.type == 'expense' &&
          tx.categoryId == selectedCategory.id &&
          tx.date.year == date.year &&
          tx.date.month == date.month
      ).fold(0.0, (sum, tx) => sum + tx.amount);

      last6MonthsSpend.add(MapEntry(label, monthSpend));
    }

    final List<FlSpot> spots = [];
    for (int i = 0; i < last6MonthsSpend.length; i++) {
      spots.add(FlSpot(i.toDouble(), last6MonthsSpend[i].value));
    }

    final maxSpend = last6MonthsSpend.fold(0.0, (m, entry) => entry.value > m ? entry.value : m);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        PageHero(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('SELECT CATEGORY FOR TRENDS', style: text.labelMedium),
              const SizedBox(height: 8),
              DropdownButtonFormField<int>(
                value: (expenseCategories.any((cat) => cat.id == _selectedTrendsCategoryId))
                    ? _selectedTrendsCategoryId
                    : (expenseCategories.isNotEmpty ? expenseCategories.first.id : null),
                isExpanded: true,
                decoration: const InputDecoration(
                  contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                ),
                style: text.dropdown,
                items: expenseCategories.map((cat) {
                  return DropdownMenuItem<int>(
                    value: cat.id,
                    child: MenuText(cat.name),
                  );
                }).toList(),
                onChanged: (val) {
                  if (val != null) {
                    setState(() {
                      _selectedTrendsCategoryId = val;
                    });
                  }
                },
              ),
              const SizedBox(height: 24),
              Text('Recent Month', style: text.labelMedium),
              const SizedBox(height: 4),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(CurrencyFormatter.format(last6MonthsSpend.last.value, currency), style: text.displayMedium),
              ),
              const SizedBox(height: 16),
              Text('6-Month Peak', style: text.labelMedium),
              const SizedBox(height: 4),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(CurrencyFormatter.format(maxSpend, currency), style: text.titleMedium),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('6-MONTH SPENDING TIMELINE', style: text.titleMedium),
              const SizedBox(height: 8),
              GlassmorphismCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        IconTile(
                          CategoryIconHelper.getIcon(selectedCategory.icon),
                          color: _parseCategoryColor(selectedCategory.color),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Spending Trend: ${selectedCategory.name}', style: text.titleSmall),
                              Text('Long-term monthly trend lines over the last 6 months.', style: text.bodySmall),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 24),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12), // half of the first and the last month
                      child: SizedBox(
                        height: 200,
                        child: LineChart(
                          LineChartData(
                            // The line below is zero, or the lowest month would look like one without spending.
                            minY: 0,
                            maxY: maxSpend > 0 ? maxSpend * 1.1 : 1,
                            gridData: FlGridData(
                              show: true,
                              drawVerticalLine: false,
                              getDrawingHorizontalLine: (value) => FlLine(color: palette.line, strokeWidth: 1),
                            ),
                            titlesData: FlTitlesData(
                              leftTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                              rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                              topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                              bottomTitles: AxisTitles(
                                sideTitles: SideTitles(
                                  showTitles: true,
                                  reservedSize: MediaQuery.textScalerOf(context).scale(24),
                                  // One label per month; a fractional step repeated each month's name (AN-10).
                                  interval: 1,
                                  getTitlesWidget: (value, meta) {
                                    final index = value.toInt();
                                    if (index >= 0 && index < last6MonthsSpend.length) {
                                      return Padding(
                                        padding: const EdgeInsets.only(top: 8),
                                        child: Text(last6MonthsSpend[index].key, style: text.labelSmall),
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
                                      CurrencyFormatter.format(spot.y, currency),
                                      text.labelMedium!.copyWith(color: palette.ink),
                                    ),
                                ],
                              ),
                            ),
                            lineBarsData: [
                              LineChartBarData(
                                spots: spots,
                                isCurved: true,
                                preventCurveOverShooting: true, // the line must not dip below the lowest month
                                color: palette.gold,
                                barWidth: 2,
                                isStrokeCapRound: true,
                                dotData: FlDotData(
                                  show: true,
                                  getDotPainter: (spot, percent, barData, index) => FlDotCirclePainter(
                                    radius: 4,
                                    color: palette.gold,
                                    strokeWidth: 2,
                                    strokeColor: palette.raised,
                                  ),
                                ),
                                belowBarData: BarAreaData(
                                  show: true,
                                  gradient: LinearGradient(
                                    colors: [
                                      AppColors.gold.withValues(alpha: 0.2),
                                      AppColors.gold.withValues(alpha: 0),
                                    ],
                                    begin: Alignment.topCenter,
                                    end: Alignment.bottomCenter,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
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
}
