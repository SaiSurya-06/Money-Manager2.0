import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/finance/ledger_rules.dart';
import '../../../core/utils/currency_formatter.dart';
import '../../../models/transaction.dart';
import '../../../widgets/common/glassmorphism_card.dart';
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

    final isDark = Theme.of(context).brightness == Brightness.dark;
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
      'color': isDark ? Colors.white70 : Colors.black87,
    });
    waterfallSteps.add({
      'label': 'Income (+)',
      'amount': monthlyIncome,
      'runningBalance': startingBalance + monthlyIncome,
      'isTotal': false,
      'color': isDark ? AppColors.income : AppColors.incomeLight,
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
          'color': AppColors.expense,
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
        'color': Colors.blueGrey,
      });
    }
    waterfallSteps.add({
      'label': 'End Bal.',
      'amount': cashBalance,
      'runningBalance': cashBalance,
      'isTotal': true,
      'color': isDark ? AppColors.goldHighlightDk : AppColors.gold,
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
        Text(
          'Cash Flow Waterfall',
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
                'Monthly Net Wealth Waterfall',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
              ),
              const SizedBox(height: 4),
              Text(
                'Your spendable accounts from the 1st: income in, spending by category out, and one step for card bills, card spending and goal moves.',
                style: TextStyle(color: isDark ? Colors.white60 : Colors.black54, fontSize: 11),
              ),
              const SizedBox(height: 24),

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
                  label: step['label'] as String,
                  amount: amt,
                  runningBalance: bal,
                  isTotal: isTot,
                  color: step['color'] as Color,
                  leftOffsetPct: leftOffsetPct,
                  widthPct: widthPct,
                  currency: currency,
                  isDark: isDark,
                );
              }),
            ],
          ),
        ),

        const SizedBox(height: 16),

        // Heatmap Calendar Grid Card
        Text(
          'Daily Spending Heatmap',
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
                'Activity Calendar (This Month)',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
              ),
              const SizedBox(height: 16),
              Table(
                children: [
                  TableRow(
                    children: ['M', 'T', 'W', 'T', 'F', 'S', 'S'].map((day) {
                      return Center(
                        child: Padding(
                          padding: const EdgeInsets.only(bottom: 8.0),
                          child: Text(
                            day,
                            style: const TextStyle(fontSize: 10, color: Colors.grey, fontWeight: FontWeight.bold),
                          ),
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
                        return Tooltip(
                          message: cell.day == null ? '' : (val > 0 ? 'Spend: ${CurrencyFormatter.format(val, currency)}' : 'No spending'),
                          child: Container(
                            height: 28,
                            margin: const EdgeInsets.all(2.0),
                            decoration: BoxDecoration(
                              color: val > 0 
                                  ? AppColors.expense.withValues(alpha: opacity)
                                  : (isDark ? Colors.white.withValues(alpha: 0.04) : Colors.black.withValues(alpha: 0.02)),
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(
                                color: isDark ? Colors.white10 : Colors.black.withValues(alpha: 0.05),
                                width: 0.5,
                              ),
                            ),
                            child: Center(
                              child: Text(
                                cell.day?.toString() ?? '',
                                style: TextStyle(
                                  fontSize: 10,
                                  color: val > 0 ? Colors.white : Colors.grey,
                                  fontWeight: val > 0 ? FontWeight.bold : FontWeight.normal,
                                ),
                              ),
                            ),
                          ),
                        );
                      }),
                    ),
                ],
              ),
            ],
          ),
        ),

        const SizedBox(height: 16),

        // Weekday Averages Chart Card
        Text(
          'Average Spend by Weekday',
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
                'Weekly Spend Distributions',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
              ),
              const SizedBox(height: 16),
              _buildWeekdayAverageRow('Mon', weekdayAverages[0], maxWeekday, currency, isDark),
              _buildWeekdayAverageRow('Tue', weekdayAverages[1], maxWeekday, currency, isDark),
              _buildWeekdayAverageRow('Wed', weekdayAverages[2], maxWeekday, currency, isDark),
              _buildWeekdayAverageRow('Thu', weekdayAverages[3], maxWeekday, currency, isDark),
              _buildWeekdayAverageRow('Fri', weekdayAverages[4], maxWeekday, currency, isDark),
              _buildWeekdayAverageRow('Sat', weekdayAverages[5], maxWeekday, currency, isDark),
              _buildWeekdayAverageRow('Sun', weekdayAverages[6], maxWeekday, currency, isDark),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildWeekdayAverageRow(String label, double amount, double largest, String currency, bool isDark) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6.0),
      child: Row(
        children: [
          SizedBox(width: 36, child: Text(label, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600))),
          Expanded(
            child: Container(
              height: 14,
              alignment: Alignment.centerLeft,
              decoration: BoxDecoration(
                color: isDark ? Colors.white.withValues(alpha: 0.04) : Colors.black.withValues(alpha: 0.02),
                borderRadius: BorderRadius.circular(4),
              ),
              child: amount > 0 
                  ? FractionallySizedBox(
                      widthFactor: barFraction(amount, largest),
                      child: Container(
                        decoration: BoxDecoration(
                          gradient: const LinearGradient(
                            colors: [AppColors.expense, Color(0xFFFF7043)],
                          ),
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
          ),
          const SizedBox(width: 12),
          SizedBox(
            width: 70,
            child: Text(
              CurrencyFormatter.format(amount, currency),
              style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
              textAlign: TextAlign.end,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildWaterfallBar({
    required String label,
    required double amount,
    required double runningBalance,
    required bool isTotal,
    required Color color,
    required double leftOffsetPct,
    required double widthPct,
    required String currency,
    required bool isDark,
  }) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final totalWidth = constraints.maxWidth - 150; // subtract label and values width
        final left = leftOffsetPct * totalWidth;
        final width = (widthPct * totalWidth).clamp(2.0, totalWidth); // ensure at least a sliver is visible
        
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 6.0),
          child: Row(
            children: [
              SizedBox(
                width: 70, 
                child: Text(
                  label, 
                  style: TextStyle(
                    fontWeight: isTotal ? FontWeight.bold : FontWeight.w500,
                    fontSize: 11,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Container(
                  height: 16,
                  alignment: Alignment.centerLeft,
                  child: Stack(
                    children: [
                      Container(
                        height: 16,
                        decoration: BoxDecoration(
                          color: isDark ? Colors.white.withValues(alpha: 0.02) : Colors.black.withValues(alpha: 0.01),
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                      Positioned(
                        left: left,
                        width: width,
                        child: Tooltip(
                          message: 'Change: ${amount >= 0 ? '+' : ''}${CurrencyFormatter.format(amount, currency)}\nBalance: ${CurrencyFormatter.format(runningBalance, currency)}',
                          child: Container(
                            height: 16,
                            decoration: BoxDecoration(
                              color: color,
                              borderRadius: BorderRadius.circular(4),
                              boxShadow: [
                                BoxShadow(
                                  color: color.withValues(alpha: 0.3),
                                  blurRadius: 4,
                                  offset: const Offset(0, 2),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(
                width: 70,
                child: Text(
                  CurrencyFormatter.format(runningBalance, currency),
                  style: TextStyle(
                    fontWeight: isTotal ? FontWeight.bold : FontWeight.w600,
                    fontSize: 11,
                    ),
                  textAlign: TextAlign.end,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
