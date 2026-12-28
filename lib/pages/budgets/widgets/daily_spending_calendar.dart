import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'financial_info.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../../core/analytics/daily_budget_calculator.dart';
import '../../../core/utils/currency_formatter.dart';
import '../../../core/utils/money.dart';
import '../../../models/category.dart';
import '../../../models/transaction.dart';
import '../../../providers/accounts_provider.dart';
import '../../../providers/auth_provider.dart';
import '../../../providers/budgets_provider.dart';
import '../../../providers/categories_provider.dart';
import '../../../providers/monthly_budget_summary_provider.dart';
import '../../../providers/transactions_provider.dart' hide DateTimeRange;
import '../../../widgets/common/empty_state.dart';
import '../../../widgets/common/glassmorphism_card.dart';
import '../../../widgets/common/icon_tile.dart';
import '../../../widgets/common/page_hero.dart';
import '../../../widgets/common/segment_track.dart';
import '../../../theme/app_theme.dart';
import '../../../widgets/common/glass_sheet.dart';

/// Spending categories offered as calendar filters for [month]: not the system
/// Total Budget, and an archived category only in a month it has entries.
List<Category> calendarFilterCategories(
    List<Category> categories, List<Transaction> transactions, DateTime month) {
  final usedThisMonth = {
    for (final t in transactions)
      if (t.date.year == month.year && t.date.month == month.month)
        t.categoryId,
  };
  return [
    for (final c in categories)
      if ((c.type == 'expense' || c.type == 'both') &&
          !((c.isSystem || c.isDefault) && c.name == 'Total Budget') &&
          (!c.isArchived || usedThisMonth.contains(c.id)))
        c,
  ];
}

/// Brings its own side margins. On the dashboard it is a section with a heading; elsewhere it starts with the page's
/// hero, the month and [lead].
class DailySpendingCalendar extends ConsumerStatefulWidget {
  const DailySpendingCalendar({super.key, this.dashboard = false, this.lead});

  final bool dashboard;

  /// The page's lead figure, under the month.
  final Widget? lead;

  @override
  ConsumerState<DailySpendingCalendar> createState() =>
      _DailySpendingCalendarState();
}

class _DailySpendingCalendarState extends ConsumerState<DailySpendingCalendar> {
  int? _selectedCategoryId;
  bool _isAgendaView = false;
  DateTime? _selectedDate;

  DateTime get _selectedMonthDate =>
      DateTime.parse('${ref.read(budgetsProvider).selectedMonth}-01');

  void _shiftMonth(int offset) {
    final current = _selectedMonthDate;
    final next = DateTime(current.year, current.month + offset);
    final month = DateFormat('yyyy-MM').format(next);
    setState(() => _selectedCategoryId = null);
    ref.read(selectMoneyMapMonthProvider)(month);
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final currency = ref.watch(
            authProvider.select((state) => state.profile?.preferredCurrency)) ??
        'INR';

    ref.watch(budgetsProvider.select((state) => state.selectedMonth));
    ref.listen(budgetsProvider.select((state) => state.selectedMonth),
        (previous, next) {
      setState(() {
        _selectedDate = null;
        _selectedCategoryId = null;
      });
    });
    final categories =
        ref.watch(categoriesProvider.select((state) => state.categories));
    final accounts =
        ref.watch(accountsProvider.select((state) => state.accounts));
    final transactions =
        ref.watch(transactionsProvider.select((state) => state.transactions));

    final accountMap = {for (var a in accounts) a.id: a.name};
    final categoryMap = {for (var c in categories) c.id: c.name};

    final summary =
        ref.watch(monthlyBudgetSummaryProvider(_selectedCategoryId));

    final viewToggle = MediaQuery.textScalerOf(context).scale(12) > 16
        ? Text('List view', style: text.labelMedium)
        : SegmentTrack([
            (
              label: 'Calendar',
              selected: !_isAgendaView,
              onTap: () => setState(() => _isAgendaView = false),
              color: null,
            ),
            (
              label: 'List',
              selected: _isAgendaView,
              onTap: () => setState(() => _isAgendaView = true),
              color: null,
            ),
          ]);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 1. Month Selector & View Toggle Header
        if (!widget.dashboard)
          PageHero(
            padding: const EdgeInsets.fromLTRB(16, 8, 0, 24), // the arrows stand under the bar's own icons
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    // The headline where the month has no figure to lead with.
                    Expanded(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          DateFormat('MMMM yyyy').format(_selectedMonthDate),
                          style: widget.lead == null ? text.headlineMedium : text.titleMedium,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Previous month',
                      onPressed: () => _shiftMonth(-1),
                      icon: const Icon(Icons.chevron_left),
                    ),
                    IconButton(
                      tooltip: 'Next month',
                      onPressed: () => _shiftMonth(1),
                      icon: const Icon(Icons.chevron_right),
                    ),
                  ],
                ),
                if (widget.lead != null)
                  Padding(padding: const EdgeInsets.only(top: 16, right: 16), child: widget.lead),
              ],
            ),
          ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: widget.dashboard
              ? Row(
                  children: [
                    Expanded(child: Text('Daily activity', style: text.titleMedium)),
                    ConstrainedBox(constraints: const BoxConstraints(maxWidth: 192), child: viewToggle),
                  ],
                )
              : viewToggle,
        ),

        const SizedBox(height: 8),

        // 2. Category Filter Chips Row
        _buildCategoryFilterRow(categories, transactions),

        const SizedBox(height: 8),

        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 3. Monthly Summary Card
              if (!widget.dashboard || _selectedCategoryId != null)
                _buildMonthlySummaryCard(summary, currency)
              else
                Text(
                  'Unused allowance or a deficit carries to the next day within this month.',
                  style: text.bodySmall,
                ),

              const SizedBox(height: 8),

              // 4. Calendar Grid or Agenda View
              if (_isAgendaView || MediaQuery.textScalerOf(context).scale(12) > 16)
                _buildAgendaView(summary, currency, accountMap, categoryMap)
              else
                _buildCalendarGridView(summary, currency, accountMap, categoryMap),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildCategoryFilterRow(
      List<Category> categories, List<Transaction> transactions) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        children: [
          ChoiceChip(
            label: const Text('All Categories'),
            showCheckmark: false,
            selected: _selectedCategoryId == null,
            onSelected: (selected) {
              if (selected) setState(() => _selectedCategoryId = null);
            },
          ),
          ...calendarFilterCategories(
                  categories, transactions, _selectedMonthDate)
              .map((cat) {
            final isSelected = _selectedCategoryId == cat.id;
            return Padding(
              padding: const EdgeInsets.only(left: 8),
              child: ChoiceChip(
                label: Text(cat.name),
                showCheckmark: false,
                selected: isSelected,
                onSelected: (selected) {
                  setState(() {
                    _selectedCategoryId = selected ? cat.id : null;
                  });
                },
              ),
            );
          }),
        ],
      ),
    );
  }

  Widget _buildMonthlySummaryCard(
    DailyBudgetMonthSummary summary,
    String currency,
  ) {
    final text = Theme.of(context).textTheme;
    final palette = AppPalette.of(context);
    final remaining = summary.remainingMinor;
    String format(int minor) => CurrencyFormatter.format(
          minor / 100,
          currency,
          locale: currency == 'INR' ? 'en_IN' : null,
        );
    final hasBudget = summary.totalBudgetMinor > 0;

    return GlassmorphismCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Monthly spending', style: text.titleSmall),
          if (!hasBudget)
            Text(
                'Set a monthly budget in Plan to see how much you can spend.',
                style: text.bodySmall),
          if (summary.currentDay == 0)
            Text('This month has yet to start.', style: text.bodySmall),
          const SizedBox(height: 8),
          FinancialGrid([
            if (hasBudget)
              FinancialValue(FinancialMetric.monthlyBudget, format(summary.totalBudgetMinor)),
            FinancialValue(FinancialMetric.eligibleSpending, format(summary.totalSpentMinor)),
            if (hasBudget)
              FinancialValue(
                remaining < 0 ? FinancialMetric.exceeded : FinancialMetric.remainingBudget,
                format(remaining.abs()),
                style: remaining < 0 ? text.titleMedium?.copyWith(color: palette.expense) : null,
              ),
          ]),
          if (hasBudget) ...[
            const SizedBox(height: 4),
            LinearProgressIndicator(
              value: (summary.totalSpentMinor / summary.totalBudgetMinor)
                  .clamp(0.0, 1.0),
              semanticsLabel: 'Monthly spending progress',
              semanticsValue:
                  '${format(summary.totalSpentMinor)} spent of ${format(summary.totalBudgetMinor)}',
              color: remaining < 0 ? palette.expense : null,
              borderRadius: BorderRadius.circular(4),
            ),
            const SizedBox(height: 12),
          ],
          // Without a budget there is no allowance to roll over, and a past
          // month has no today.
          if (summary.today case final today?
              when hasBudget && DateUtils.isSameDay(today.date, DateTime.now()))
            Text('Rollover into today: ${format(today.carriedInMinor)}', style: text.bodySmall),
          Text('Daily rollover stays within the selected month.', style: text.bodySmall),
        ],
      ),
    );
  }

  Widget _buildCalendarGridView(
    DailyBudgetMonthSummary summary,
    String currency,
    Map<int?, String> accountMap,
    Map<int?, String> categoryMap,
  ) {
    final firstDayOfWeek =
        DateTime(_selectedMonthDate.year, _selectedMonthDate.month, 1)
            .weekday; // 1 = Mon, 7 = Sun
    final offset = firstDayOfWeek - 1; // 0 to 6

    const weekDays = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];

    return GlassmorphismCard(
      padding: const EdgeInsets.fromLTRB(8, 16, 8, 8),
      child: Column(
        children: [
          // Weekday Headers
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: weekDays.map((d) {
              return Expanded(
                child: Center(child: Text(d, style: Theme.of(context).textTheme.labelSmall)),
              );
            }).toList(),
          ),
          const SizedBox(height: 8),

          // Calendar Grid
          GridView.builder(
            shrinkWrap: true,
            padding: EdgeInsets.zero,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: offset + summary.totalDays,
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 7,
              crossAxisSpacing: 4,
              mainAxisSpacing: 4,
              // A number, an amount and a dot; the dot does not shrink with smaller text.
              mainAxisExtent: math.max(56.0, MediaQuery.textScalerOf(context).scale(14) * 4),
            ),
            itemBuilder: (context, index) {
              if (index < offset) {
                return const SizedBox.shrink(); // Empty padding for first week
              }
              final dayIndex = index - offset;
              final day = summary.days[dayIndex];
              return _buildDayCell(
                  context,
                  day,
                  currency,
                  accountMap,
                  categoryMap,
                  CurrencyFormatter.formatCompactMinorUnits(
                      Money.fromMajorUnits(day.actualSpent, currency).minorUnits,
                      currency),
                  summary.totalBudgetMinor > 0);
            },
          ),
        ],
      ),
    );
  }

  Widget _buildDayCell(
    BuildContext context,
    DailyBudgetDay day,
    String currency,
    Map<int?, String> accountMap,
    Map<int?, String> categoryMap,
    String compactAmount,
    bool hasBudget,
  ) {
    final text = Theme.of(context).textTheme;
    final palette = AppPalette.of(context);

    // With no budget a day has no allowance to be under or over: amount only.
    final Color? mark;
    if (day.isFuture || !hasBudget) {
      mark = null;
    } else if (day.isAtBudget) {
      mark = AppColors.gold;
    } else if (day.isUnderBudget) {
      mark = palette.incomeMark;
    } else {
      mark = palette.expenseMark;
    }

    final isToday = DateUtils.isSameDay(day.date, DateTime.now());
    final status = _dayStatus(day, hasBudget);
    final isSelected = DateUtils.isSameDay(day.date, _selectedDate);
    return Semantics(
      selected: isSelected,
      button: true,
      label:
          '${DateFormat.yMMMd().format(day.date)}, $status, ${CurrencyFormatter.format(day.actualSpent, currency)} spent',
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () => _showDayDetail(
            context, day, currency, accountMap, categoryMap, hasBudget),
        child: Container(
          decoration: BoxDecoration(
            color: isSelected
                ? palette.goldTint
                : mark == null
                    ? null
                    : palette.well,
            borderRadius: BorderRadius.circular(8),
            border: isToday ? Border.all(color: palette.ink, width: 2) : null,
          ),
          // With its ring today comes to 4 as well, so its number stays on the line of the others.
          padding: EdgeInsets.all(isToday ? 2 : 4),
          child: Column(
            children: [
              Text(
                '${day.dayNumber}',
                style: (isToday ? text.titleSmall : text.bodyMedium)
                    ?.copyWith(color: day.isFuture ? palette.muted : null),
              ),
              if (!day.isFuture) ...[
                Semantics(
                  label:
                      'Spent ${CurrencyFormatter.format(day.actualSpent, currency)}',
                  excludeSemantics: true,
                  child: SizedBox(
                    height: MediaQuery.textScalerOf(context).scale(16), // the dots stay in line when an amount shrinks
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(compactAmount, style: text.labelSmall),
                    ),
                  ),
                ),
                if (mark != null)
                  Container(
                    width: 8,
                    height: 8,
                    margin: const EdgeInsets.only(top: 2),
                    decoration: BoxDecoration(shape: BoxShape.circle, color: mark),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  String _dayStatus(DailyBudgetDay day, bool hasBudget) {
    if (day.isFuture) return 'Future date';
    if (!hasBudget) return 'No budget';
    if (day.isOverBudget) return 'Over allowance';
    if (day.isAtBudget) return 'At allowance';
    return 'Under allowance';
  }

  Widget _buildAgendaView(
    DailyBudgetMonthSummary summary,
    String currency,
    Map<int?, String> accountMap,
    Map<int?, String> categoryMap,
  ) {
    final hasBudget = summary.totalBudgetMinor > 0;
    final palette = AppPalette.of(context);
    return GlassmorphismCard(
      padding: EdgeInsets.zero,
      child: ListView.separated(
        shrinkWrap: true,
        padding: EdgeInsets.zero,
        physics: const NeverScrollableScrollPhysics(),
        itemCount: summary.days.length,
        separatorBuilder: (context, index) => const Divider(height: 1, indent: 56),
        itemBuilder: (context, index) {
          final day = summary.days[index];
          final status = _dayStatus(day, hasBudget);
          final amount = CurrencyFormatter.format(day.actualSpent, currency);
          return ListTile(
            visualDensity: const VisualDensity(vertical: -4), // a month of rows
            selected: DateUtils.isSameDay(day.date, _selectedDate),
            leading: day.isFuture
                ? const Icon(Icons.schedule_outlined)
                : !hasBudget
                    ? const Icon(Icons.receipt_long_outlined)
                    : day.isOverBudget
                        ? Icon(Icons.trending_up, color: palette.expense)
                        : Icon(Icons.check_circle_outline, color: palette.income),
            title: Text(DateFormat('EEEE, MMM d').format(day.date), style: Theme.of(context).textTheme.titleSmall),
            subtitle: Text(day.isFuture ? status : '$amount spent · $status'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _showDayDetail(
                context, day, currency, accountMap, categoryMap, hasBudget),
          );
        },
      ),
    );
  }

  void _showDayDetail(
    BuildContext context,
    DailyBudgetDay day,
    String currency,
    Map<int?, String> accountMap,
    Map<int?, String> categoryMap,
    bool hasBudget,
  ) {
    if (widget.dashboard) setState(() => _selectedDate = day.date);
    showGlassSheet<void>(
      context: context,
      isScrollControlled: true,
      handle: false,
      builder: (context) {
        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: widget.dashboard ? 0.70 : 0.55,
          minChildSize: 0.35,
          maxChildSize: 0.85,
          builder: (context, scrollController) {
            final text = Theme.of(context).textTheme;
            final palette = AppPalette.of(context);
            return ListView(
              controller: scrollController,
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
              children: [
                const SheetHandle(),
                const SizedBox(height: 8),
                Text(DateFormat('EEEE, MMMM d, yyyy').format(day.date), style: text.titleLarge),
                const SizedBox(height: 4),
                Text(
                  day.isFuture ? 'Projected day' : 'Daily spending',
                  style: text.bodySmall,
                ),
                const SizedBox(height: 16),
                if (!day.isFuture && hasBudget) ...[
                  FinancialValue(
                    FinancialMetric.remainingDay,
                    CurrencyFormatter.format(
                        day.available - day.actualSpent, currency),
                    style: text.displaySmall?.copyWith(color: day.isOverBudget ? palette.expense : null),
                  ),
                  const SizedBox(height: 8),
                ],

                // Financial Breakdown Grid
                GlassmorphismCard(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                  child: Column(
                    children: [
                      if (hasBudget) ...[
                        _buildBreakdownRow(
                            day.isFuture
                                ? FinancialMetric.projected
                                : FinancialMetric.base,
                            CurrencyFormatter.format(
                                day.baseAllowance, currency)),
                        if (!day.isFuture)
                          _buildBreakdownRow(
                              FinancialMetric.rollover,
                              CurrencyFormatter.format(
                                  day.carriedIn, currency)),
                        _buildBreakdownRow(
                            day.isFuture
                                ? FinancialMetric.projected
                                : FinancialMetric.available,
                            label: day.isFuture ? 'Expected available' : null,
                            CurrencyFormatter.format(day.available, currency),
                            isBold: true),
                      ],
                      _buildBreakdownRow(
                          FinancialMetric.actual,
                          label: day.isFuture
                              ? 'Recorded eligible spending'
                              : null,
                          CurrencyFormatter.format(day.actualSpent, currency),
                          color: palette.expense),
                      if (!day.isFuture &&
                          hasBudget &&
                          day.date.day <
                              DateUtils.getDaysInMonth(
                                  day.date.year, day.date.month))
                        _buildBreakdownRow(
                          FinancialMetric.carry,
                          CurrencyFormatter.format(
                              day.carriedOut, currency),
                          isBold: true,
                          color: day.carriedOutMinor >= 0
                              ? palette.income
                              : palette.expense,
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 24),

                // Transaction List
                Text('Transactions (${day.transactions.length})', style: text.titleMedium),
                const SizedBox(height: 8),

                if (day.transactions.isEmpty)
                  const EmptyState('No budget-deductible expenses logged on this day.')
                else
                  ...day.transactions.map((tx) {
                    final accName = accountMap[tx.accountId] ?? 'Account';
                    final catName = categoryMap[tx.categoryId] ?? 'Category';
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Row(
                        children: [
                          IconTile(Icons.arrow_upward, color: palette.expense),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(tx.title, style: text.titleSmall),
                                Text('$catName • $accName', style: text.bodySmall),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            CurrencyFormatter.format(tx.amount, currency),
                            style: text.titleMedium?.copyWith(color: palette.expense),
                          ),
                        ],
                      ),
                    );
                  }),
              ],
            );
          },
        );
      },
    );
  }

  Widget _buildBreakdownRow(FinancialMetric metric, String value,
      {String? label, bool isBold = false, Color? color}) {
    final text = Theme.of(context).textTheme;
    final style = isBold ? text.titleSmall : text.bodyMedium;
    return SizedBox(
      width: double.infinity,
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          FinancialLabel(
            metric,
            label: label,
            style: isBold ? style : style?.copyWith(color: AppPalette.of(context).muted),
          ),
          Text(value, style: style?.copyWith(color: color)),
        ],
      ),
    );
  }
}
