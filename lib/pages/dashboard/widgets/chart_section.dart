import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fl_chart/fl_chart.dart';
import '../../../widgets/common/empty_state.dart';
import '../../../widgets/common/glassmorphism_card.dart';
import '../../../widgets/common/segment_track.dart';
import '../../../widgets/common/skeleton_loader.dart';
import '../../../providers/analytics_provider.dart';
import '../../../providers/auth_provider.dart';
import '../../../core/utils/currency_formatter.dart';
import '../../../core/utils/money.dart';
import '../../../theme/app_theme.dart';

/// Axis limits that always contain the whole line, also when every value is negative (#106).
@visibleForTesting
({double min, double max}) netWorthChartBounds(double minY, double maxY) {
  if (minY == maxY) {
    return minY < 0 ? (min: minY * 1.5, max: 0) : (min: 0, max: maxY > 0 ? maxY * 1.5 : 100);
  }
  final pad = (maxY - minY) * 0.1;
  return (min: minY < 0 ? minY - pad : 0, max: maxY + pad);
}

/// About four labels over the plotted range. The range reaches down to zero for positive
/// balances, so the spacing comes from it and not from the spread of the data (Audit v2 #106).
double netWorthChartInterval(({double min, double max}) bounds) {
  final range = bounds.max - bounds.min;
  return range > 4 ? (range / 4).roundToDouble() : 1.0;
}

/// Y-axis text in the user's currency; rupees use K, L and Cr (AN-14). fl_chart labels the axis
/// min, max and every multiple of [interval]. On a narrow range far from zero two gridlines can
/// round to the same compact text, so the whole axis then shows the largest unit whose tenth fits
/// in [interval], with a decimal only when the unit is wider than [interval].
@visibleForTesting
String chartAxisLabel(double value, ({double min, double max}) bounds, double interval, String currency) {
  String compact(double v) =>
      CurrencyFormatter.formatCompactMinorUnits(Money.fromMajorUnits(v, currency).minorUnits, currency);
  final grid = [
    for (var k = (bounds.min / interval).ceil(); k * interval <= bounds.max; k++) compact(k * interval),
  ];
  if (grid.toSet().length == grid.length) return compact(value);
  // The units formatCompactMinorUnits uses.
  final units = currency.toUpperCase() == 'INR'
      ? const [(10000000, 'Cr'), (100000, 'L'), (1000, 'K'), (1, '')]
      : const [(1000000000, 'B'), (1000000, 'M'), (1000, 'K'), (1, '')];
  final (unit, suffix) = units.firstWhere((u) => u.$1 / 10 <= interval);
  final amount = (value.abs() / unit).toStringAsFixed(unit <= interval ? 0 : 1);
  return '${value < 0 ? '-' : ''}${CurrencyFormatter.getSymbol(currency)}$amount$suffix';
}

/// fl_chart also labels the two ends of an axis. An end this close to a gridline would print over that line's label.
@visibleForTesting
bool axisEndIsCrowded(double value, ({double min, double max}) bounds, double interval) {
  final past = value / interval % 1; // 0 on a gridline
  return (value == bounds.max && past > 0.01 && past < 0.8) || (value == bounds.min && past > 0.2 && past < 0.99);
}

class ChartSection extends ConsumerStatefulWidget {
  final List<MonthlyComparison> monthlyData;
  final List<CategorySpending> categoryData;
  final List<CategorySpending> incomeCategoryData;
  final List<CategorySpending> personCategoryData;
  final List<CategorySpending> personIncomeCategoryData;
  final List<NetWorthPoint> netWorthData;
  final bool isLoading;

  const ChartSection({
    super.key,
    required this.monthlyData,
    required this.categoryData,
    required this.incomeCategoryData,
    required this.personCategoryData,
    required this.personIncomeCategoryData,
    required this.netWorthData,
    required this.isLoading,
  });

  @override
  ConsumerState<ChartSection> createState() => _ChartSectionState();
}

class _ChartSectionState extends ConsumerState<ChartSection> {
  int _activeTab = 0; // 0: Net Worth, 1: Income vs Exp, 2: Categories
  bool _isIncomePie = false;
  bool _showDataList = false;
  final _tableScroll = ScrollController();
  final _personsScroll = ScrollController();

  @override
  void dispose() {
    _tableScroll.dispose();
    _personsScroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.isLoading) {
      return const GlassmorphismCard(
        child: SkeletonLoader(height: 224, borderRadius: 12),
      );
    }

    return GlassmorphismCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Chart Tabs selector and Accessibility view toggle
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Wrap(
                  spacing: 8,
                  children: [
                    _buildTabSelector(0, 'Account net worth'),
                    _buildTabSelector(1, 'Monthly'),
                    _buildTabSelector(2, 'Categories'),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              IconButton(
                icon: Icon(
                  _showDataList ? Icons.show_chart : Icons.accessibility_new,
                  color: AppPalette.of(context).muted,
                  size: 20,
                ),
                onPressed: () => setState(() => _showDataList = !_showDataList),
                tooltip: _showDataList ? 'Show Chart' : 'Show Data Table (Accessible)',
              ),
            ],
          ),
          
          const SizedBox(height: 16),
          
          // Chart / Data Table Container
          AspectRatio(
            aspectRatio: 1.5,
            child: _showDataList ? _buildAccessibleDataList() : _buildActiveChart(),
          ),
        ],
      ),
    );
  }

  Widget _buildTabSelector(int index, String label) => ChoiceChip(
        label: Text(label),
        showCheckmark: false,
        selected: _activeTab == index,
        onSelected: (_) => setState(() => _activeTab = index),
      );

  /// Axis text, an axis name and a legend entry.
  TextStyle? get _axisStyle => Theme.of(context).textTheme.labelSmall;

  /// Room for axis text grows with the phone's text size.
  double _room(double size) => MediaQuery.textScalerOf(context).scale(size);

  /// A hairline at every label of the amount axis.
  FlGridData _grid(double interval) => FlGridData(
        drawVerticalLine: false,
        horizontalInterval: interval,
        getDrawingHorizontalLine: (_) => FlLine(color: AppPalette.of(context).line, strokeWidth: 1),
      );

  FlBorderData get _baseline => FlBorderData(
        border: Border(bottom: BorderSide(color: AppPalette.of(context).muted.withValues(alpha: 0.5))),
      );

  Widget _buildActiveChart() {
    switch (_activeTab) {
      case 0:
        return _buildLineChart();
      case 1:
        return _buildBarChart();
      case 2:
        return _buildPieChart();
      default:
        return const SizedBox();
    }
  }

  // 1. Net Worth Trend (Line Chart)
  Widget _buildLineChart() {
    if (widget.netWorthData.isEmpty) {
      return const EmptyState('No transaction history available.');
    }

    final palette = AppPalette.of(context);
    final authState = ref.read(authProvider);
    final currency = authState.profile?.preferredCurrency ?? 'USD';
    
    // Map data points
    final List<FlSpot> spots = [];
    double minY = double.infinity;
    double maxY = -double.infinity;
    for (int i = 0; i < widget.netWorthData.length; i++) {
      final amt = widget.netWorthData[i].amount;
      if (amt < minY) minY = amt;
      if (amt > maxY) maxY = amt;
      spots.add(FlSpot(i.toDouble(), amt));
    }
    if (minY == double.infinity) minY = 0;
    if (maxY == -double.infinity) maxY = 100;
    final bounds = netWorthChartBounds(minY, maxY);

    final yInterval = netWorthChartInterval(bounds);

    return Column(
      children: [
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(right: 8), // half of the last date
            child: LineChart(
              LineChartData(
                minY: bounds.min,
                maxY: bounds.max + yInterval * 0.02, // past the top label, or it gets no gridline
                gridData: _grid(yInterval),
                titlesData: FlTitlesData(
                  show: true,
                  topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                  rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                  leftTitles: AxisTitles(
                    axisNameWidget: Text(
                      'Account net worth',
                      style: _axisStyle,
                    ),
                    axisNameSize: _room(16),
                    sideTitles: SideTitles(
                      showTitles: true,
                      reservedSize: _room(56),
                      interval: yInterval,
                      getTitlesWidget: (value, meta) {
                        final bounds = (min: meta.min, max: meta.max);
                        if (axisEndIsCrowded(value, bounds, meta.appliedInterval)) return const SizedBox();
                        return SideTitleWidget(
                          axisSide: meta.axisSide,
                          child: Text(
                            chartAxisLabel(value, bounds, meta.appliedInterval, currency),
                            style: _axisStyle,
                          ),
                        );
                      },
                    ),
                  ),
                  bottomTitles: AxisTitles(
                    axisNameWidget: Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        'Timeline (Date)',
                        style: _axisStyle,
                      ),
                    ),
                    axisNameSize: _room(20),
                    sideTitles: SideTitles(
                      showTitles: true,
                      reservedSize: _room(24),
                      interval: mathMax(1.0, (spots.length / 5 * _room(1)).floorToDouble()),
                      getTitlesWidget: (value, meta) {
                        final idx = value.toInt();
                        if (idx < 0 ||
                            idx >= widget.netWorthData.length ||
                            axisEndIsCrowded(value, (min: meta.min, max: meta.max), meta.appliedInterval)) {
                          return const SizedBox();
                        }
                        final date = widget.netWorthData[idx].date;
                        return Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            '${date.day}/${date.month}',
                            style: _axisStyle,
                          ),
                        );
                      },
                    ),
                  ),
                ),
                borderData: _baseline,
                lineBarsData: [
                  LineChartBarData(
                    spots: spots,
                    isCurved: true,
                    preventCurveOverShooting: true, // the line must not show a balance that never was
                    color: palette.gold,
                    barWidth: 2,
                    isStrokeCapRound: true,
                    dotData: FlDotData(
                      show: spots.length <= 15,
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
                lineTouchData: LineTouchData(
                  touchTooltipData: LineTouchTooltipData(
                    getTooltipColor: (_) => palette.raised,
                    tooltipBorder: BorderSide(color: palette.line),
                    getTooltipItems: (touchedSpots) {
                      return touchedSpots.map((spot) {
                        final amount = spot.y;
                        final date = widget.netWorthData[spot.x.toInt()].date;
                        final dateStr = '${date.day}/${date.month}/${date.year}';
                        return LineTooltipItem(
                          'Account net worth\n$dateStr\n${CurrencyFormatter.format(amount, currency)}',
                          Theme.of(context).textTheme.labelMedium!.copyWith(color: palette.ink),
                        );
                      }).toList();
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  // 2. Monthly Income vs Expenses (Bar Chart)
  Widget _buildBarChart() {
    if (widget.monthlyData.isEmpty) {
      return const EmptyState('No comparison data.');
    }

    final palette = AppPalette.of(context);
    final authState = ref.read(authProvider);
    final currency = authState.profile?.preferredCurrency ?? 'USD';

    final incomeColor = palette.incomeMark;
    final expenseColor = palette.expenseMark;

    double maxVal = 0.0;
    for (var d in widget.monthlyData) {
      if (d.income > maxVal) maxVal = d.income;
      if (d.expense > maxVal) maxVal = d.expense;
    }
    if (maxVal == 0) maxVal = 100;
    final yInterval = mathMax(1.0, (maxVal / 4).roundToDouble());

    final barGroups = List.generate(widget.monthlyData.length, (i) {
      final data = widget.monthlyData[i];
      return BarChartGroupData(
        x: i,
        barRods: [
          BarChartRodData(
            toY: data.income,
            color: incomeColor,
            width: 8,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(4)),
          ),
          BarChartRodData(
            toY: data.expense,
            color: expenseColor,
            width: 8,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(4)),
          ),
        ],
      );
    });

    return Column(
      children: [
        // Legend Header Row
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(width: 8, height: 8, decoration: BoxDecoration(color: incomeColor, shape: BoxShape.circle)),
              const SizedBox(width: 4),
              Text('Income', style: _axisStyle),
              const SizedBox(width: 16),
              Container(width: 8, height: 8, decoration: BoxDecoration(color: expenseColor, shape: BoxShape.circle)),
              const SizedBox(width: 4),
              Text('Expenses', style: _axisStyle),
            ],
          ),
        ),
        Expanded(
          child: BarChart(
            BarChartData(
              maxY: maxVal * 1.15,
              barGroups: barGroups,
              gridData: _grid(yInterval),
              titlesData: FlTitlesData(
                show: true,
                topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                leftTitles: AxisTitles(
                  axisNameWidget: Text(
                    'Amount',
                    style: _axisStyle,
                  ),
                  axisNameSize: _room(16),
                  sideTitles: SideTitles(
                    showTitles: true,
                    reservedSize: _room(56),
                    interval: yInterval,
                    getTitlesWidget: (value, meta) {
                      final bounds = (min: meta.min, max: meta.max);
                      if (axisEndIsCrowded(value, bounds, meta.appliedInterval)) return const SizedBox();
                      return SideTitleWidget(
                        axisSide: meta.axisSide,
                        child: Text(
                          chartAxisLabel(value, bounds, meta.appliedInterval, currency),
                          style: _axisStyle,
                        ),
                      );
                    },
                  ),
                ),
                bottomTitles: AxisTitles(
                  axisNameWidget: Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      'Month',
                      style: _axisStyle,
                    ),
                  ),
                  axisNameSize: _room(20),
                  sideTitles: SideTitles(
                    showTitles: true,
                    reservedSize: _room(24),
                    getTitlesWidget: (value, meta) {
                      final idx = value.toInt();
                      if (idx < 0 || idx >= widget.monthlyData.length) {
                        return const SizedBox();
                      }
                      return Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          widget.monthlyData[idx].month,
                          style: _axisStyle,
                        ),
                      );
                    },
                  ),
                ),
              ),
              borderData: _baseline,
              barTouchData: BarTouchData(
                touchTooltipData: BarTouchTooltipData(
                  getTooltipColor: (_) => palette.raised,
                  tooltipBorder: BorderSide(color: palette.line),
                  getTooltipItem: (group, groupIndex, rod, rodIndex) {
                    final valType = rodIndex == 0 ? 'Income' : 'Expense';
                    return BarTooltipItem(
                      '$valType\n${CurrencyFormatter.format(rod.toY, currency)}',
                      Theme.of(context).textTheme.labelMedium!.copyWith(color: palette.ink),
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  // 3. Category Spending (Donut Chart)
  Widget _buildPieChart() {
    final palette = AppPalette.of(context);
    final activeCategories = _isIncomePie ? widget.incomeCategoryData : widget.categoryData;
    final activePersons = _isIncomePie ? widget.personIncomeCategoryData : widget.personCategoryData;
    // An empty half only needs room for its sentence.
    int share(List<Object> own, List<Object> other) => own.isNotEmpty && other.isEmpty ? 2 : 1;

    return Column(
      children: [
        // Income vs Expense Segmented Control for Categories
        SegmentTrack([
          (
            label: 'Expenses',
            selected: !_isIncomePie,
            color: palette.expense,
            onTap: () => setState(() => _isIncomePie = false),
          ),
          (
            label: 'Income',
            selected: _isIncomePie,
            color: palette.income,
            onTap: () => setState(() => _isIncomePie = true),
          ),
        ]),
        const SizedBox(height: 16),

        // The two pie charts side by side
        Expanded(
          child: Row(
            children: [
              // 1. Categories Pie Chart
              Expanded(
                flex: share(activeCategories, activePersons),
                child: _half('Categories', activeCategories, 'No data', _buildSinglePie),
              ),
              const VerticalDivider(width: 16),
              // 2. Persons Pie Chart
              Expanded(
                flex: share(activePersons, activeCategories),
                child: _half('Persons', activePersons, 'No P2P data', _buildSinglePie),
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// One titled half of the categories tab.
  Widget _half(String title, List<CategorySpending> data, String empty, Widget Function(List<CategorySpending>) build) {
    final text = Theme.of(context).textTheme;
    return Column(
      children: [
        Text(title, style: text.labelMedium),
        const SizedBox(height: 4),
        Expanded(child: data.isEmpty ? Center(child: Text(empty, style: text.bodySmall)) : build(data)),
      ],
    );
  }

  Color _sliceColor(CategorySpending item) =>
      Color(int.tryParse('0xFF${item.colorHex.replaceAll("#", "")}') ?? 0xFF757575);

  Widget _buildSinglePie(List<CategorySpending> data) {
    return Row(
      children: [
        // Pie Chart Circle
        SizedBox(
          width: 64,
          child: PieChart(
            PieChartData(
              sections: List.generate(data.length, (i) {
                final item = data[i];
                final showTitle = item.percentage > 15.0;
                return PieChartSectionData(
                  color: _sliceColor(item),
                  value: item.amount,
                  title: showTitle ? '${item.percentage.toStringAsFixed(0)}%' : '',
                  radius: 20,
                  titleStyle: _axisStyle?.copyWith(fontWeight: FontWeight.w600, color: Colors.white),
                );
              }),
              sectionsSpace: 2,
              centerSpaceRadius: 12,
              borderData: FlBorderData(show: false),
            ),
          ),
        ),
        const SizedBox(width: 8),
        // Legends with a scroll view to prevent overflow
        Expanded(
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (final item in data.take(4))
                  Row(
                    children: [
                      Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(color: _sliceColor(item), shape: BoxShape.circle),
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          item.categoryName,
                          overflow: TextOverflow.ellipsis,
                          style: _axisStyle?.copyWith(color: AppPalette.of(context).ink),
                        ),
                      ),
                      const SizedBox(width: 4),
                      Text('${item.percentage.toStringAsFixed(0)}%', style: _axisStyle),
                    ],
                  ),
                if (data.length > 4) Text('+ ${data.length - 4} more', style: _axisStyle),
              ],
            ),
          ),
        ),
      ],
    );
  }

  /// The rows of a data table; its scrollbar stays, so that a cut-off row does not look like the last one.
  Widget _rows(ScrollController controller, int count, IndexedWidgetBuilder row) => Scrollbar(
        controller: controller,
        thumbVisibility: true,
        child: ListView.builder(
          controller: controller,
          padding: const EdgeInsets.only(right: 8), // the scrollbar's own strip
          itemCount: count,
          itemBuilder: row,
        ),
      );

  Widget _buildAccessibleDataList() {
    final text = Theme.of(context).textTheme;
    final palette = AppPalette.of(context);
    final authState = ref.read(authProvider);
    final currency = authState.profile?.preferredCurrency ?? 'USD';

    if (_activeTab == 0) {
      if (widget.netWorthData.isEmpty) {
        return const EmptyState('No net worth history available.');
      }
      return _rows(_tableScroll, widget.netWorthData.length, (context, idx) {
        final point = widget.netWorthData[idx];
        final dateStr = '${point.date.day}/${point.date.month}/${point.date.year}';
        return ListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          title: Text('Date: $dateStr', style: text.bodyMedium),
          trailing: Text(CurrencyFormatter.format(point.amount, currency), style: text.titleSmall),
        );
      });
    } else if (_activeTab == 1) {
      if (widget.monthlyData.isEmpty) {
        return const EmptyState('No comparison data.');
      }
      return _rows(_tableScroll, widget.monthlyData.length, (context, idx) {
        final data = widget.monthlyData[idx];
        return ListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          title: Text(data.month, style: text.titleSmall),
          subtitle: Text('Income: ${CurrencyFormatter.format(data.income, currency)}',
              style: text.bodyMedium?.copyWith(color: palette.income)),
          trailing: Text('Expense: ${CurrencyFormatter.format(data.expense, currency)}',
              style: text.bodyMedium?.copyWith(color: palette.expense)),
        );
      });
    } else {
      final activeCategories = _isIncomePie ? widget.incomeCategoryData : widget.categoryData;
      final activePersons = _isIncomePie ? widget.personIncomeCategoryData : widget.personCategoryData;

      return Row(
        children: [
          Expanded(child: _half('Categories', activeCategories, 'No data', (data) => _shareList(data, _tableScroll))),
          const VerticalDivider(width: 16),
          Expanded(child: _half('Persons', activePersons, 'No data', (data) => _shareList(data, _personsScroll))),
        ],
      );
    }
  }

  Widget _shareList(List<CategorySpending> data, ScrollController controller) {
    final text = Theme.of(context).textTheme;
    return _rows(controller, data.length, (context, idx) {
      final item = data[idx];
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          children: [
            Expanded(
              child: Text(
                item.categoryName,
                overflow: TextOverflow.ellipsis,
                style: text.bodySmall?.copyWith(color: AppPalette.of(context).ink),
              ),
            ),
            Text('${item.percentage.toStringAsFixed(0)}%', style: text.bodySmall),
          ],
        ),
      );
    });
  }

  // Math utils
  double mathMax(double a, double b) => a > b ? a : b;
}
