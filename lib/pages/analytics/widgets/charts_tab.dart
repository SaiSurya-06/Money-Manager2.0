import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/finance/ledger_rules.dart';
import '../../../core/utils/currency_formatter.dart';
import '../../../models/transaction.dart';
import '../../../widgets/common/glassmorphism_card.dart';
import '../../../widgets/common/page_hero.dart';
import '../../../providers/auth_provider.dart';
import '../trend_analytics_page.dart';
import 'chart_data.dart';
import '../../../theme/app_theme.dart';

/// Each weekday's spending this month divided by how many times that weekday has come from the
/// 1st to [now], Monday first, so five small entries on a Monday are not read as one small
/// Monday. Entries dated after today have not happened yet (AN-12).
@visibleForTesting
List<double> weekdayDailyAverages(Iterable<Transaction> rows, DateTime now) {
  final totals = List<double>.filled(7, 0.0);
  final days = List<int>.filled(7, 0);
  for (var d = 1; d <= now.day; d++) {
    days[DateTime(now.year, now.month, d).weekday - 1]++;
  }
  for (final tx in rows) {
    if (tx.type == 'expense' && tx.date.year == now.year && tx.date.month == now.month && tx.date.day <= now.day) {
      totals[tx.date.weekday - 1] += tx.amount;
    }
  }
  return List<double>.generate(7, (i) => days[i] > 0 ? totals[i] / days[i] : 0.0);
}

class ChartsTab extends ConsumerWidget {
  const ChartsTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final derivedValues = ref.watch(derivedAnalyticsProvider);
    final authState = ref.watch(authProvider);

    final text = Theme.of(context).textTheme;
    final palette = AppPalette.of(context);
    final currency = authState.profile?.preferredCurrency ?? 'USD';

    // One row per real movement: split parents count once, parts only fill categories (NEW-026).
    final transactions = LedgerRules.totalTransactions(derivedValues.thisMonthTxs);
    final categoryTxs = LedgerRules.categoryTransactions(derivedValues.thisMonthTxs);
    final categoryMap = derivedValues.categoryMap;
    // The waterfall follows the money in spendable accounts, not net worth (which includes card debt and more).
    final cashBalance = derivedValues.cashBalance;
    final monthlyIncome = derivedValues.monthlyIncome;

    // 1. Average spend per weekday, over the days so far (AN-12)
    final now = DateTime.now();
    final weekdayAverages = weekdayDailyAverages(transactions, now);

    // 2. One cell per real date of this month
    final heatmap = heatmapWeeks(transactions, now);
    final maxHeat = heatmap.expand((w) => w).fold(1.0, (m, cell) => cell.amount > m ? cell.amount : m);
    final maxWeekday = weekdayAverages.fold(0.0, (m, v) => v > m ? v : m);

    // 3. Cash Flow Waterfall Data Setup: the spendable accounts on the 1st (Audit v2 #106, AN-12)
    final startingBalance = derivedValues.cashAtMonthStart;
    final Map<String, double> categorySpends = {};
    for (var tx in categoryTxs) {
      if (tx.type == 'expense') {
        final name = categoryMap[tx.categoryId]?.name ?? 'Other';
        categorySpends[name] = (categorySpends[name] ?? 0.0) + tx.amount;
      }
    }
    final sortedCats = topWithOther(categorySpends.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value)));

    // Construct waterfall steps list
    final List<Map<String, dynamic>> waterfallSteps = [];
    waterfallSteps.add({
      'label': 'Start Bal.',
      'amount': startingBalance,
      'runningBalance': startingBalance,
      'isTotal': true,
      'color': AppColors.gold,
    });
    waterfallSteps.add({
      'label': 'Income (+)',
      'amount': monthlyIncome,
      'runningBalance': startingBalance + monthlyIncome,
      'isTotal': false,
      'color': palette.incomeMark,
    });

    double currentBal = startingBalance + monthlyIncome;
    if (sortedCats.isNotEmpty) {
      for (int i = 0; i < sortedCats.length; i++) {
        final amt = sortedCats[i].value;
        currentBal -= amt;
        waterfallSteps.add({
          'label': sortedCats[i].key,
          'amount': -amt,
          'runningBalance': currentBal,
          'isTotal': false,
          'color': palette.expenseMark,
        });
      }
    }
    // Card bills and goal moves left the spendable accounts without being spending, and card
    // purchases are spending that never left them: one step brings the steps to the end (AN-12).
    final otherMoves = cashBalance - currentBal;
    if (otherMoves.abs() >= 0.005) {
      waterfallSteps.add({
        'label': 'Cards & goals',
        'amount': otherMoves,
        'runningBalance': cashBalance,
        'isTotal': false,
        'color': palette.muted,
      });
    }
    waterfallSteps.add({
      'label': 'End Bal.',
      'amount': cashBalance,
      'runningBalance': cashBalance,
      'isTotal': true,
      'color': AppColors.gold,
    });

    // Calculate scaling limits for waterfall bars
    double minLimit = 0.0;
    double maxLimit = 0.0;
    for (var step in waterfallSteps) {
      final isTot = step['isTotal'] as bool;
      final bal = step['runningBalance'] as double;
      final amt = step['amount'] as double;
      final start = isTot ? 0.0 : (bal - amt);
      minLimit = math.min(minLimit, math.min(start, bal));
      maxLimit = math.max(maxLimit, math.max(start, bal));
    }
    final double range = (maxLimit - minLimit) > 0 ? (maxLimit - minLimit) : 1.0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Cash Flow Waterfall Step-Graph
        PageHero(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Cash Flow Waterfall', style: text.labelMedium),
              const SizedBox(height: 4),
              Text('Monthly Net Wealth Waterfall', style: text.headlineMedium),
              const SizedBox(height: 4),
              Text(
                'Your spendable accounts from the 1st: income in, spending by category out, and one step for card bills, card spending and goal moves.',
                style: text.bodySmall,
              ),
              const SizedBox(height: 16),

              // Render waterfall bars list
              ...waterfallSteps.map((step) {
                final isTot = step['isTotal'] as bool;
                final amt = step['amount'] as double;
                final bal = step['runningBalance'] as double;
                
                final double startVal = isTot ? 0.0 : (bal - amt);
                final double endVal = bal;
                
                final double minVal = math.min(startVal, endVal);
                final double maxVal = math.max(startVal, endVal);
                
                final double leftOffsetPct = (minVal - minLimit) / range;
                final double widthPct = (maxVal - minVal) / range;

                return _buildWaterfallBar(
                  context,
                  label: step['label'] as String,
                  amount: amt,
                  runningBalance: bal,
                  isTotal: isTot,
                  isResult: step == waterfallSteps.last,
                  color: step['color'] as Color,
                  leftOffsetPct: leftOffsetPct,
                  widthPct: widthPct,
                  currency: currency,
                );
              }),
            ],
          ),
        ),

        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Heatmap Calendar Grid Card
              Text('Daily Spending Heatmap', style: text.titleMedium),
              const SizedBox(height: 8),
              GlassmorphismCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Activity Calendar (This Month)', style: text.titleSmall),
                    const SizedBox(height: 16),
                    // As wide as a phone, or a month would not fit on a wide screen's height.
                    Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 400),
                        child: Table(
                          children: [
                            TableRow(
                              children: ['M', 'T', 'W', 'T', 'F', 'S', 'S'].map((day) {
                                return Center(
                                  child: Padding(
                                    padding: const EdgeInsets.only(bottom: 8),
                                    child: Text(day, style: text.labelSmall),
                                  ),
                                );
                              }).toList(),
                            ),
                            for (int w = 0; w < heatmap.length; w++)
                              TableRow(
                                children: List.generate(7, (d) {
                                  final cell = heatmap[w][d];
                                  final val = cell.amount;
                                  final double opacity = val > 0 ? (val / maxHeat).clamp(0.15, 0.95) : 0.0;
                                  final isToday = cell.day == now.day;
                                  return Tooltip(
                                    message: cell.day == null ? '' : (val > 0 ? 'Spend: ${CurrencyFormatter.format(val, currency)}' : 'No spending'),
                                    child: AspectRatio(
                                      aspectRatio: 1,
                                      child: Container(
                                        margin: const EdgeInsets.all(2),
                                        alignment: Alignment.center,
                                        decoration: BoxDecoration(
                                          color: AppColors.gold.withValues(alpha: opacity),
                                          borderRadius: BorderRadius.circular(8),
                                          border: isToday ? Border.all(color: palette.ink, width: 2) : null,
                                        ),
                                        child: Text(
                                          cell.day?.toString() ?? '',
                                          style: (isToday ? text.titleSmall : text.bodyMedium)?.copyWith(
                                            color: val <= 0
                                                ? palette.muted
                                                : (opacity > 0.55 ? AppColors.darkBackground : palette.ink),
                                          ),
                                        ),
                                      ),
                                    ),
                                  );
                                }),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 24),

              // Weekday Averages Chart Card
              Text('Average Spend by Weekday', style: text.titleMedium),
              const SizedBox(height: 8),
              GlassmorphismCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Weekly Spend Distributions', style: text.titleSmall),
                    const SizedBox(height: 8),
                    _buildWeekdayAverageRow(context, 'Mon', weekdayAverages[0], maxWeekday, currency),
                    _buildWeekdayAverageRow(context, 'Tue', weekdayAverages[1], maxWeekday, currency),
                    _buildWeekdayAverageRow(context, 'Wed', weekdayAverages[2], maxWeekday, currency),
                    _buildWeekdayAverageRow(context, 'Thu', weekdayAverages[3], maxWeekday, currency),
                    _buildWeekdayAverageRow(context, 'Fri', weekdayAverages[4], maxWeekday, currency),
                    _buildWeekdayAverageRow(context, 'Sat', weekdayAverages[5], maxWeekday, currency),
                    _buildWeekdayAverageRow(context, 'Sun', weekdayAverages[6], maxWeekday, currency),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildWeekdayAverageRow(BuildContext context, String label, double amount, double largest, String currency) {
    final text = Theme.of(context).textTheme;
    final scaler = MediaQuery.textScalerOf(context);
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(
        children: [
          SizedBox(width: scaler.scale(32), child: Text(label, style: text.labelMedium)),
          const SizedBox(width: 8),
          Expanded(
            child: Container(
              height: 8,
              alignment: Alignment.centerLeft,
              decoration: BoxDecoration(
                color: AppPalette.of(context).line,
                borderRadius: BorderRadius.circular(4),
              ),
              child: amount > 0 
                  ? FractionallySizedBox(
                      widthFactor: barFraction(amount, largest),
                      child: Container(
                        decoration: BoxDecoration(
                          color: AppColors.gold.withValues(alpha: amount == largest ? 1 : 0.6),
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
          ),
          const SizedBox(width: 12),
          SizedBox(
            width: 88,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerRight,
              child: Text(CurrencyFormatter.format(amount, currency), style: text.labelLarge),
            ),
          ),
        ],
      ),
    );
  }

  /// One step: its name and the balance after it, over a bar on the full width.
  Widget _buildWaterfallBar(
    BuildContext context, {
    required String label,
    required double amount,
    required double runningBalance,
    required bool isTotal,
    required bool isResult,
    required Color color,
    required double leftOffsetPct,
    required double widthPct,
    required String currency,
  }) {
    final text = Theme.of(context).textTheme;
    final bar = BorderRadius.circular(4);
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: isTotal ? text.titleSmall : text.bodyMedium,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 16),
              Text(
                CurrencyFormatter.format(runningBalance, currency),
                style: isResult ? text.titleLarge : (isTotal ? text.titleSmall : text.labelLarge),
              ),
            ],
          ),
          LayoutBuilder(
            builder: (context, constraints) {
              final totalWidth = constraints.maxWidth;
              final width = (widthPct * totalWidth).clamp(2.0, totalWidth); // ensure at least a sliver is visible
              final left = math.min(leftOffsetPct * totalWidth, totalWidth - width);

              return Stack(
                children: [
                  Container(
                    height: 8,
                    margin: const EdgeInsets.symmetric(vertical: 4),
                    decoration: BoxDecoration(color: AppPalette.of(context).well, borderRadius: bar),
                  ),
                  Positioned(
                    left: left,
                    width: width,
                    child: Tooltip(
                      message: 'Change: ${amount >= 0 ? '+' : ''}${CurrencyFormatter.format(amount, currency)}\nBalance: ${CurrencyFormatter.format(runningBalance, currency)}',
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4), // easier to hit than the bar
                        child: Container(height: 8, decoration: BoxDecoration(color: color, borderRadius: bar)),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}
