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
import '../../../widgets/common/glassmorphism_card.dart';
import '../../../theme/app_theme.dart';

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

class DailySpendingCalendar extends ConsumerStatefulWidget {
  const DailySpendingCalendar({super.key, this.dashboard = false});

  final bool dashboard;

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
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final textColor = isDark ? Colors.white : Colors.black87;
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

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 1. Month Selector & View Toggle Header
        _buildMonthHeader(
            textColor, MediaQuery.textScalerOf(context).scale(12) > 16),

        const SizedBox(height: 12),

        // 2. Category Filter Chips Row
        _buildCategoryFilterRow(categories, transactions),

        const SizedBox(height: 8),

        // 3. Monthly Summary Card
        if (!widget.dashboard || _selectedCategoryId != null)
          _buildMonthlySummaryCard(summary, currency, textColor)
        else
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: Text(
                'Unused allowance or a deficit carries to the next day within this month.'),
          ),

        const SizedBox(height: 8),

        // 4. Calendar Grid or Agenda View
        if (_isAgendaView || MediaQuery.textScalerOf(context).scale(12) > 16)
          _buildAgendaView(summary, currency, isDark, accountMap, categoryMap)
        else
          _buildCalendarGridView(
              summary, currency, isDark, textColor, accountMap, categoryMap),
      ],
    );
  }

  Widget _buildMonthHeader(Color textColor, bool useLargeTextList) {
    final monthTitle = DateFormat('MMMM yyyy').format(_selectedMonthDate);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!widget.dashboard)
          Row(
            children: [
              IconButton(
                icon: const Icon(Icons.chevron_left),
                onPressed: () => _shiftMonth(-1),
                tooltip: 'Previous month',
              ),
              Expanded(
                child: Text(monthTitle,
                    style: TextStyle(
                      color: textColor,
                      fontWeight: FontWeight.bold,
                      fontSize: 18,
                    )),
              ),
              IconButton(
                icon: const Icon(Icons.chevron_right),
                onPressed: () => _shiftMonth(1),
                tooltip: 'Next month',
              ),
            ],
          ),
        if (useLargeTextList)
          const Text('List view')
        else
          Wrap(
            spacing: 8,
            children: [
              ChoiceChip(
                  label: const Text('Calendar'),
                  selected: !_isAgendaView,
                  onSelected: (_) => setState(() => _isAgendaView = false)),
              ChoiceChip(
                  label: const Text('List'),
                  selected: _isAgendaView,
                  onSelected: (_) => setState(() => _isAgendaView = true)),
            ],
          ),
      ],
    );
  }

  Widget _buildCategoryFilterRow(
      List<Category> categories, List<Transaction> transactions) {
    final colors = Theme.of(context).colorScheme;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          ChoiceChip(
            label: const Text('All Categories'),
            selected: _selectedCategoryId == null,
            onSelected: (selected) {
              if (selected) setState(() => _selectedCategoryId = null);
            },
            selectedColor: colors.primaryContainer,
            labelStyle: TextStyle(
              fontSize: 12,
              fontWeight: _selectedCategoryId == null
                  ? FontWeight.bold
                  : FontWeight.normal,
              color: _selectedCategoryId == null
                  ? colors.onPrimaryContainer
                  : null,
            ),
          ),
          const SizedBox(width: 8),
          ...calendarFilterCategories(
                  categories, transactions, _selectedMonthDate)
              .map((cat) {
            final isSelected = _selectedCategoryId == cat.id;
            return Padding(
              padding: const EdgeInsets.only(right: 8.0),
              child: ChoiceChip(
                label: Text(cat.name),
                selected: isSelected,
                onSelected: (selected) {
                  setState(() {
                    _selectedCategoryId = selected ? cat.id : null;
                  });
                },
                selectedColor: colors.primaryContainer,
                labelStyle: TextStyle(
                  fontSize: 12,
                  fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                  color: isSelected ? colors.onPrimaryContainer : null,
                ),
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
    Color textColor,
  ) {
    final remaining = summary.remainingMinor;
    String format(int minor) => CurrencyFormatter.format(
          minor / 100,
          currency,
          locale: currency == 'INR' ? 'en_IN' : null,
        );
    final hasBudget = summary.totalBudgetMinor > 0;

    return GlassmorphismCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Monthly spending',
              style: Theme.of(context).textTheme.titleMedium),
          if (!hasBudget)
            const Text(
                'Set a monthly budget in Plan to see how much you can spend.'),
          if (summary.currentDay == 0)
            const Text('This month has yet to start.'),
          const SizedBox(height: 12),
          Wrap(
            spacing: 20,
            runSpacing: 12,
            children: [
              if (hasBudget)
                _buildSummaryMetric(FinancialMetric.monthlyBudget,
                    format(summary.totalBudgetMinor), textColor),
              _buildSummaryMetric(FinancialMetric.eligibleSpending,
                  format(summary.totalSpentMinor), textColor),
              if (hasBudget)
                _buildSummaryMetric(
                    remaining < 0
                        ? FinancialMetric.exceeded
                        : FinancialMetric.remainingBudget,
                    format(remaining.abs()),
                    remaining < 0
                        ? Theme.of(context).colorScheme.error
                        : textColor),
            ],
          ),
          const SizedBox(height: 12),
          if (hasBudget) ...[
            LinearProgressIndicator(
              value: (summary.totalSpentMinor / summary.totalBudgetMinor)
                  .clamp(0.0, 1.0),
              semanticsLabel: 'Monthly spending progress',
              semanticsValue:
                  '${format(summary.totalSpentMinor)} spent of ${format(summary.totalBudgetMinor)}',
              color: remaining < 0
                  ? Theme.of(context).colorScheme.error
                  : (Theme.of(context).brightness == Brightness.dark
                      ? AppColors.gold
                      : const Color(0xFF7A5A00)),
            ),
            const SizedBox(height: 10),
          ],
          // Without a budget there is no allowance to roll over, and a past
          // month has no today.
          if (summary.today case final today?
              when hasBudget && DateUtils.isSameDay(today.date, DateTime.now()))
            Text('Rollover into today: ${format(today.carriedInMinor)}'),
          const Text('Daily rollover stays within the selected month.'),
        ],
      ),
    );
  }

  Widget _buildSummaryMetric(
      FinancialMetric metric, String value, Color color) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FinancialLabel(metric),
        const SizedBox(height: 4),
        Text(value,
            style: TextStyle(fontWeight: FontWeight.bold, color: color)),
      ],
    );
  }

  Widget _buildCalendarGridView(
    DailyBudgetMonthSummary summary,
    String currency,
    bool isDark,
    Color textColor,
    Map<int?, String> accountMap,
    Map<int?, String> categoryMap,
  ) {
    final firstDayOfWeek =
        DateTime(_selectedMonthDate.year, _selectedMonthDate.month, 1)
            .weekday; // 1 = Mon, 7 = Sun
    final offset = firstDayOfWeek - 1; // 0 to 6

    const weekDays = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];

    return Column(
      children: [
        // Weekday Headers
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceAround,
          children: weekDays.map((d) {
            return Expanded(
              child: Center(
                child: Text(
                  d,
                  style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 11,
                      color: Colors.grey),
                ),
              ),
            );
          }).toList(),
        ),
        const SizedBox(height: 8),

        // Calendar Grid
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: offset + summary.totalDays,
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 7,
            crossAxisSpacing: 6,
            mainAxisSpacing: 6,
            childAspectRatio: 0.85,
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
                isDark,
                textColor,
                accountMap,
                categoryMap,
                CurrencyFormatter.formatCompactMinorUnits(
                    Money.fromMajorUnits(day.actualSpent, currency).minorUnits,
                    currency),
                summary.totalBudgetMinor > 0);
          },
        ),
      ],
    );
  }

  Widget _buildDayCell(
    BuildContext context,
    DailyBudgetDay day,
    String currency,
    bool isDark,
    Color textColor,
    Map<int?, String> accountMap,
    Map<int?, String> categoryMap,
    String compactAmount,
    bool hasBudget,
  ) {
    final Color cellColor;
    final Color badgeColor;

    // With no budget a day has no allowance to be under or over: amount only.
    if (day.isFuture || !hasBudget) {
      cellColor = isDark
          ? Colors.white.withValues(alpha: 0.04)
          : Colors.black.withValues(alpha: 0.03);
      badgeColor = day.isFuture ? Colors.grey : textColor;
    } else if (day.isAtBudget) {
      badgeColor = Theme.of(context).colorScheme.primary;
      cellColor = badgeColor.withValues(alpha: 0.12);
    } else if (day.isUnderBudget) {
      cellColor = const Color(0xFF43A047).withValues(alpha: 0.12);
      badgeColor = const Color(0xFF43A047);
    } else {
      cellColor = AppColors.expense.withValues(alpha: 0.12);
      badgeColor = AppColors.expense;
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
        borderRadius: BorderRadius.circular(10),
        onTap: () => _showDayDetail(
            context, day, currency, isDark, accountMap, categoryMap, hasBudget),
        child: Container(
          decoration: BoxDecoration(
            color: cellColor,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: isSelected || isToday
                  ? Theme.of(context).colorScheme.primary
                  : Colors.transparent,
              width: isSelected || isToday ? 2 : 1,
            ),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    '${day.dayNumber}',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                      color: day.isFuture ? Colors.grey : textColor,
                    ),
                  ),
                  if (!day.isFuture && hasBudget)
                    Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: badgeColor,
                      ),
                    ),
                ],
              ),
              if (!day.isFuture) ...[
                Semantics(
                  label:
                      'Spent ${CurrencyFormatter.format(day.actualSpent, currency)}',
                  excludeSemantics: true,
                  child: Text(
                    compactAmount,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                      color: badgeColor,
                    ),
                  ),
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
    bool isDark,
    Map<int?, String> accountMap,
    Map<int?, String> categoryMap,
  ) {
    final hasBudget = summary.totalBudgetMinor > 0;
    return ListView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: summary.days.length,
      itemBuilder: (context, index) {
        final day = summary.days[index];
        final status = _dayStatus(day, hasBudget);
        final amount = CurrencyFormatter.format(day.actualSpent, currency);
        return ListTile(
          selected: DateUtils.isSameDay(day.date, _selectedDate),
          leading: Icon(day.isFuture
              ? Icons.schedule_outlined
              : !hasBudget
                  ? Icons.receipt_long_outlined
                  : day.isOverBudget
                      ? Icons.trending_up
                      : Icons.check_circle_outline),
          title: Text(DateFormat('EEEE, MMM d').format(day.date)),
          subtitle: Text(day.isFuture ? status : '$amount spent · $status'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => _showDayDetail(
              context, day, currency, isDark, accountMap, categoryMap, hasBudget),
        );
      },
    );
  }

  void _showDayDetail(
    BuildContext context,
    DailyBudgetDay day,
    String currency,
    bool isDark,
    Map<int?, String> accountMap,
    Map<int?, String> categoryMap,
    bool hasBudget,
  ) {
    if (widget.dashboard) setState(() => _selectedDate = day.date);
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: false,
      backgroundColor: isDark ? AppColors.dialogDark : Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (context) {
        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: widget.dashboard ? 0.70 : 0.55,
          minChildSize: 0.35,
          maxChildSize: 0.85,
          builder: (context, scrollController) {
            return Padding(
              padding:
                  const EdgeInsets.symmetric(horizontal: 20.0, vertical: 16.0),
              child: ListView(
                controller: scrollController,
                children: [
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: Colors.grey.withValues(alpha: 0.3),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    DateFormat('EEEE, MMMM d, yyyy').format(day.date),
                    style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    day.isFuture ? 'Projected day' : 'Daily spending',
                    style: const TextStyle(color: Colors.grey, fontSize: 12),
                  ),
                  const SizedBox(height: 16),

                  // Financial Breakdown Grid
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: isDark
                          ? AppColors.insetDark
                          : const Color(0xFFF7F7F9),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Column(
                      children: [
                        if (hasBudget) ...[
                          _buildBreakdownRow(
                              day.isFuture
                                  ? FinancialMetric.projected
                                  : FinancialMetric.base,
                              CurrencyFormatter.format(
                                  day.baseAllowance, currency)),
                          if (!day.isFuture) ...[
                            const Divider(height: 14),
                            _buildBreakdownRow(
                                FinancialMetric.rollover,
                                CurrencyFormatter.format(
                                    day.carriedIn, currency)),
                          ],
                          const Divider(height: 14),
                          _buildBreakdownRow(
                              day.isFuture
                                  ? FinancialMetric.projected
                                  : FinancialMetric.available,
                              label: day.isFuture ? 'Expected available' : null,
                              CurrencyFormatter.format(day.available, currency),
                              isBold: true),
                          const Divider(height: 14),
                        ],
                        _buildBreakdownRow(
                            FinancialMetric.actual,
                            label: day.isFuture
                                ? 'Recorded eligible spending'
                                : null,
                            CurrencyFormatter.format(day.actualSpent, currency),
                            color: AppColors.expense),
                        if (!day.isFuture && hasBudget) ...[
                          const Divider(height: 14),
                          _buildBreakdownRow(
                            FinancialMetric.remainingDay,
                            CurrencyFormatter.format(
                                day.available - day.actualSpent, currency),
                          ),
                          if (day.date.day <
                              DateUtils.getDaysInMonth(
                                  day.date.year, day.date.month)) ...[
                            const Divider(height: 14),
                            _buildBreakdownRow(
                              FinancialMetric.carry,
                              CurrencyFormatter.format(
                                  day.carriedOut, currency),
                              isBold: true,
                              color: day.carriedOutMinor >= 0
                                  ? const Color(0xFF43A047)
                                  : AppColors.expense,
                            ),
                          ],
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),

                  // Transaction List
                  Text(
                    'Transactions (${day.transactions.length})',
                    style: const TextStyle(
                        fontSize: 14, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 10),

                  if (day.transactions.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 20.0),
                      child: Center(
                        child: Text(
                          'No budget-deductible expenses logged on this day.',
                          style: TextStyle(color: Colors.grey, fontSize: 12),
                        ),
                      ),
                    )
                  else
                    ...day.transactions.map((tx) {
                      final accName = accountMap[tx.accountId] ?? 'Account';
                      final catName = categoryMap[tx.categoryId] ?? 'Category';
                      return Container(
                        margin: const EdgeInsets.only(bottom: 8),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 8),
                        decoration: BoxDecoration(
                          color:
                              isDark ? AppColors.insetDark : Colors.white,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                              color: Colors.grey.withValues(alpha: 0.15)),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.arrow_downward,
                                color: AppColors.expense, size: 16),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(tx.title,
                                      style: const TextStyle(
                                          fontWeight: FontWeight.bold,
                                          fontSize: 12)),
                                  Text('$catName • $accName',
                                      style: const TextStyle(
                                          fontSize: 10, color: Colors.grey)),
                                ],
                              ),
                            ),
                            Text(
                              CurrencyFormatter.format(tx.amount, currency),
                              style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 12,
                                  color: AppColors.expense),
                            ),
                          ],
                        ),
                      );
                    }),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildBreakdownRow(FinancialMetric metric, String value,
      {String? label, bool isBold = false, Color? color}) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Expanded(
          child: FinancialLabel(
            metric,
            label: label,
            style: TextStyle(
                fontSize: 12,
                fontWeight: isBold ? FontWeight.bold : FontWeight.normal),
          ),
        ),
        const SizedBox(width: 8),
        Flexible(
            child: Text(
          value,
          style: TextStyle(
            fontSize: 12,
            fontWeight: isBold ? FontWeight.bold : FontWeight.normal,
            color: color,
            ),
        )),
      ],
    );
  }
}
