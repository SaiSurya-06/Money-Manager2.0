import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../../core/utils/currency_formatter.dart';
import '../../../widgets/common/glassmorphism_card.dart';
import '../../../widgets/common/page_hero.dart';
import '../../../providers/analytics_provider.dart';
import '../../../providers/auth_provider.dart';
import '../../dashboard/widgets/summary_cards.dart' show healthScoreBand;
import '../trend_analytics_page.dart';
import '../../../theme/app_theme.dart';

/// The line and colour under Safe to Spend Today ([left]), worded as on the Money Map: [capped] when spending
/// recorded for later this month leaves less than today's own allowance. Zero is not good news, so only a
/// figure above zero is green.
({String subtitle, Color? color}) safeTodayNote(double left, {required bool hasLimit, required bool capped}) {
  if (!hasLimit) return (subtitle: 'Set a budget or plan to see this', color: null);
  if (left > 0) return (subtitle: 'Keep budget compliance', color: Colors.green);
  if (left < 0 && capped) {
    return (subtitle: 'Spending recorded for later this month uses the rest of this month’s budget', color: AppColors.expense);
  }
  return (subtitle: 'Nothing left to spend today', color: left < 0 ? AppColors.expense : null);
}

class OverviewTab extends ConsumerStatefulWidget {
  const OverviewTab({super.key});

  @override
  ConsumerState<OverviewTab> createState() => _OverviewTabState();
}

class _OverviewTabState extends ConsumerState<OverviewTab> {
  bool _showGuide = true;

  @override
  Widget build(BuildContext context) {
    final derivedValues = ref.watch(derivedAnalyticsProvider);
    final safeToday = safeTodayNote(derivedValues.safeToSpendToday,
        hasLimit: derivedValues.hasSpendingLimit, capped: derivedValues.safeToSpendCapped);
    final analyticsState = ref.watch(analyticsProvider);
    final authState = ref.watch(authProvider);

    final currency = authState.profile?.preferredCurrency ?? 'USD';
    final text = Theme.of(context).textTheme;
    final palette = AppPalette.of(context);
    // The dashboard's bands, so a score has the same colour on both screens (MISS-4).
    final band = palette.state(healthScoreBand(derivedValues.healthScore).color);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Health Score wrapped in Semantics
        PageHero(
          child: Semantics(
            label: 'Financial Health Score Card',
            hint: 'Shows your financial health score out of 100 based on savings, budgets, stability, and anomalies.',
            child: Row(
              children: [
                SizedBox.square(
                  dimension: 96,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      CircularProgressIndicator(
                        value: (derivedValues.healthScore ?? 0) / 100.0,
                        strokeWidth: 8,
                        strokeAlign: CircularProgressIndicator.strokeAlignInside,
                        backgroundColor: palette.line,
                        valueColor: AlwaysStoppedAnimation<Color>(band),
                      ),
                      Center(
                        child: Text(
                          derivedValues.healthScore?.toStringAsFixed(0) ?? '--',
                          style: text.displaySmall,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Financial Health Score', style: text.titleLarge),
                      const SizedBox(height: 4),
                      Text(
                        derivedValues.healthScore == null
                            ? 'The health score is unavailable right now.'
                            : 'Based on Savings Rate, Budget Compliance (${derivedValues.budgetCompliance.toStringAsFixed(0)}%), DTI, Stability, and Anomalies.',
                        style: text.bodySmall,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),

        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildGuideCard(),

              // Burn Rate Dashboard Grid wrapped in Semantics
              Semantics(
                label: 'Burn Rate and Runway Dashboard Grid',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Burn Rate & Runway', style: text.titleMedium),
                    const SizedBox(height: 8),
                    _pair(
                      _buildValueCard(
                        title: 'Daily Burn Rate',
                        value: '${CurrencyFormatter.format(derivedValues.dailyBurnRate, currency)}/day',
                        subtitle: 'Daily average, last 30 days',
                      ),
                      _buildValueCard(
                        title: 'Projected Balance',
                        value: CurrencyFormatter.format(derivedValues.projectedMonthEndBalance, currency),
                        subtitle: 'Month-end estimate',
                      ),
                    ),
                    const SizedBox(height: 8),
                    _pair(
                      _buildValueCard(
                        title: 'Estimated Runway',
                        value: derivedValues.runwayDays.isInfinite ? '∞' : '${derivedValues.runwayDays.toStringAsFixed(0)} Days',
                        subtitle: 'Runway if income stops',
                      ),
                      _buildValueCard(
                        title: 'Safe to Spend Today',
                        value: CurrencyFormatter.format(derivedValues.safeToSpendToday, currency),
                        subtitle: safeToday.subtitle,
                        highlightColor: palette.state(safeToday.color),
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 24),

              // Velocity speedometer / Momentum Card
              Semantics(
                label: 'Spending Velocity and Momentum Card',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Spending Velocity (Momentum)', style: text.titleMedium),
                    const SizedBox(height: 8),
                    GlassmorphismCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                child: _buildFigure(
                                  'Spending Velocity',
                                  '${derivedValues.velocity >= 0 ? '+' : ''}${CurrencyFormatter.format(derivedValues.velocity, currency)}',
                                  color: derivedValues.velocity > 0 ? palette.expense : palette.income,
                                  style: text.titleMedium, // the longer of the two still fits its half
                                ),
                              ),
                              const SizedBox(width: 16),
                              Expanded(
                                child: _buildFigure(
                                  'Acceleration',
                                  '${derivedValues.acceleration >= 0 ? '+' : ''}${CurrencyFormatter.format(derivedValues.acceleration, currency)}/mo²',
                                  color: derivedValues.acceleration > 0 ? palette.expense : palette.income,
                                  style: text.titleMedium,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 16),
                          Row(
                            children: [
                              Icon(
                                derivedValues.acceleration > 0 ? Icons.speed : Icons.thumb_up_alt_outlined,
                                color: derivedValues.acceleration > 0 ? palette.expense : palette.income,
                                size: 16,
                              ),
                              const SizedBox(width: 8),
                              Expanded(child: Text(derivedValues.velocityTrendText, style: text.bodyMedium)),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),

              // Period Comparison (This Month vs Last Month) Card
              const SizedBox(height: 24),
              Semantics(
                label: 'Period Comparison Card',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Period Comparison', style: text.titleMedium),
                    const SizedBox(height: 8),
                    GlassmorphismCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('This Month vs Last Month', style: text.titleSmall),
                          // The same days of both months, not part of this one against all of the last (AN-03).
                          Text('Up to day ${DateTime.now().day} of each month', style: text.bodySmall),
                          const SizedBox(height: 16),
                          _buildCompareRow(
                            label: 'Income',
                            thisMonth: derivedValues.thisMonthSoFar.income,
                            lastMonth: derivedValues.lastMonthSoFar.income,
                            currency: currency,
                            isPositiveGood: true,
                          ),
                          const SizedBox(height: 16),
                          _buildCompareRow(
                            label: 'Expenses',
                            thisMonth: derivedValues.thisMonthSoFar.expense,
                            lastMonth: derivedValues.lastMonthSoFar.expense,
                            currency: currency,
                            isPositiveGood: false,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),

              // YoY Comparison Card
              const SizedBox(height: 24),
              Semantics(
                label: 'Year-Over-Year Comparison Card',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Year-Over-Year Comparison', style: text.titleMedium),
                    const SizedBox(height: 8),
                    GlassmorphismCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Spending for ${DateFormat('MMMM').format(DateTime.now())}, up to day ${DateTime.now().day}',
                            style: text.titleSmall,
                          ),
                          const SizedBox(height: 16),
                          _buildYoYRow(
                            label: '${DateTime.now().year}',
                            amount: derivedValues.spendThisYearMonth,
                            maxAmount: [derivedValues.spendThisYearMonth, derivedValues.spendLastYearMonth, derivedValues.spendTwoYearsAgoMonth].reduce((a, b) => a > b ? a : b),
                            currency: currency,
                            color: AppColors.gold,
                          ),
                          const SizedBox(height: 8),
                          _buildYoYRow(
                            label: '${DateTime.now().year - 1}',
                            amount: derivedValues.spendLastYearMonth,
                            maxAmount: [derivedValues.spendThisYearMonth, derivedValues.spendLastYearMonth, derivedValues.spendTwoYearsAgoMonth].reduce((a, b) => a > b ? a : b),
                            currency: currency,
                            color: palette.muted,
                          ),
                          const SizedBox(height: 8),
                          _buildYoYRow(
                            label: '${DateTime.now().year - 2}',
                            amount: derivedValues.spendTwoYearsAgoMonth,
                            maxAmount: [derivedValues.spendThisYearMonth, derivedValues.spendLastYearMonth, derivedValues.spendTwoYearsAgoMonth].reduce((a, b) => a > b ? a : b),
                            currency: currency,
                            color: palette.muted.withValues(alpha: 0.6),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),

              // AI Advisory Recommendations Card List
              if (analyticsState.aiRecommendations.isNotEmpty) ...[
                const SizedBox(height: 24),
                Text('AI Advisory Recommendations', style: text.titleMedium),
                const SizedBox(height: 8),
                ...analyticsState.aiRecommendations.map((rec) {
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: GlassmorphismCard(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(
                            rec.type == 'warning' ? Icons.warning_amber_rounded : Icons.lightbulb_outline,
                            color: rec.type == 'warning' ? palette.expense : palette.gold,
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
                      ),
                    ),
                  );
                }),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildGuideCard() {
    final text = Theme.of(context).textTheme;
    final palette = AppPalette.of(context);
    if (!_showGuide) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: TextButton.icon(
          onPressed: () => setState(() => _showGuide = true),
          icon: const Icon(Icons.help_outline, size: 16),
          label: const Text("Show Layman's Guide & Explanation"),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 24),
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
                    child: Text("💡 Guide: How does this work?", style: text.titleSmall),
                  ),
                ),
                IconButton(
                  tooltip: 'Close',
                  icon: Icon(Icons.close, size: 20, color: palette.muted),
                  onPressed: () => setState(() => _showGuide = false),
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 8,
                children: [
                  _buildGuideItem(
                    title: "🏆 Financial Health Score",
                    description: "A single score (0-100) representing your overall financial safety. It grades you based on how much you save (Savings Rate), staying under budget (Compliance), debt level (Debt-to-Income), and stability of your income.",
                  ),
                  _buildGuideItem(
                    title: "🔥 Daily Burn Rate",
                    description: "The average amount you spent each day over the last 30 days (or since your first entry, if that is more recent). Think of it as how fast your cash is \"burning\" away.",
                  ),
                  _buildGuideItem(
                    title: "✈️ Cash Runway",
                    description: "How many days your current money will last if you keep spending at your current daily rate and had no new income.",
                  ),
                  _buildGuideItem(
                    title: "🛡️ Safe-to-Spend Today",
                    description: "An estimate of what you can spend today without exceeding your remaining budget limits for the month. It recalculates daily.",
                  ),
                  _buildGuideItem(
                    title: "🎲 Projections & Simulations (Projections Tab)",
                    description: "To estimate if you will hit your savings goals, the app runs 1,000 simulations (Monte Carlo paths) based on your past spending habits. It shows the mathematical probability of hitting your target on time.",
                  ),
                ],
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

  /// A label with its amount below; a long amount shrinks instead of breaking across lines.
  Widget _buildFigure(String label, String value, {Color? color, TextStyle? style}) {
    final text = Theme.of(context).textTheme;
    final figure = (style ?? text.titleLarge)!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: text.labelMedium),
        const SizedBox(height: 4),
        SizedBox(
          height: MediaQuery.textScalerOf(context).scale(figure.fontSize!) * figure.height!, // two figures stay level
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(value, softWrap: false, style: figure.copyWith(color: color)),
          ),
        ),
      ],
    );
  }

  /// Two cards side by side, as high as the higher one.
  Widget _pair(Widget left, Widget right) => IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [Expanded(child: left), const SizedBox(width: 8), Expanded(child: right)],
        ),
      );

  Widget _buildValueCard({
    required String title,
    required String value,
    required String subtitle,
    Color? highlightColor,
  }) {
    return GlassmorphismCard(
      width: double.infinity,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildFigure(title, value, color: highlightColor),
          const SizedBox(height: 4),
          Text(subtitle, style: Theme.of(context).textTheme.bodySmall),
        ],
      ),
    );
  }

  Widget _buildCompareRow({
    required String label,
    required double thisMonth,
    required double lastMonth,
    required String currency,
    required bool isPositiveGood,
  }) {
    final diff = thisMonth - lastMonth;
    final pct = lastMonth > 0 ? (diff / lastMonth * 100) : 0.0;
    final isIncrease = diff > 0;
    final isGood = (isIncrease && isPositiveGood) || (!isIncrease && !isPositiveGood);
    final text = Theme.of(context).textTheme;
    final palette = AppPalette.of(context);
    final color = diff == 0 ? palette.muted : (isGood ? palette.income : palette.expense);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(child: Text(label, style: text.titleSmall)),
            Text(
              '${isIncrease ? '+' : ''}${pct.toStringAsFixed(1)}%',
              style: text.titleSmall?.copyWith(color: color),
            ),
            const SizedBox(width: 4),
            Icon(
              isIncrease ? Icons.arrow_upward : (diff == 0 ? Icons.remove : Icons.arrow_downward),
              color: color,
              size: 16,
            ),
          ],
        ),
        const SizedBox(height: 4),
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('This Month', style: text.bodySmall),
                  Text(CurrencyFormatter.format(thisMonth, currency), style: text.labelLarge),
                ],
              ),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text('Last Month', style: text.bodySmall),
                  Text(CurrencyFormatter.format(lastMonth, currency), style: text.labelLarge),
                ],
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildYoYRow({
    required String label,
    required double amount,
    required double maxAmount,
    required String currency,
    required Color color,
  }) {
    final pct = maxAmount > 0 ? (amount / maxAmount).clamp(0.02, 1.0) : 0.02;
    final text = Theme.of(context).textTheme;
    return Row(
      children: [
        SizedBox(width: 40, child: Text(label, style: text.labelMedium)),
        Expanded(
          child: Container(
            height: 8,
            alignment: Alignment.centerLeft,
            decoration: BoxDecoration(
              color: AppPalette.of(context).line,
              borderRadius: BorderRadius.circular(4),
            ),
            child: FractionallySizedBox(
              widthFactor: pct,
              child: Container(
                decoration: BoxDecoration(
                  color: color,
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
            ),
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
    );
  }
}
