import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../../../core/finance/period_totals.dart';
import '../../../models/transaction.dart';
import '../../../widgets/common/glassmorphism_card.dart';
import '../../transactions/transaction_form.dart';
import '../../../core/utils/currency_formatter.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../providers/auth_provider.dart';
import '../../../theme/app_theme.dart';
import '../../../widgets/common/glass_sheet.dart';
import '../../../widgets/common/icon_tile.dart';
import '../../../widgets/common/month_row.dart';

/// 0 for a day without spending, otherwise 1 to 5 by share of the month's busiest day.
@visibleForTesting
int calendarSpendLevel(double expenses, double busiestDay) {
  if (expenses <= 0 || busiestDay <= 0) return 0;
  final share = expenses / busiestDay;
  if (share <= 0.1) return 1;
  if (share <= 0.3) return 2;
  if (share <= 0.55) return 3;
  if (share <= 0.8) return 4;
  return 5;
}

class CalendarWidget extends ConsumerStatefulWidget {
  final List<Transaction> transactions;
  final bool isReadOnly;
  final String? currencyOverride;
  final void Function(Transaction)? onTransactionTap;

  const CalendarWidget({
    super.key,
    required this.transactions,
    this.isReadOnly = false,
    this.currencyOverride,
    this.onTransactionTap,
  });

  @override
  ConsumerState<CalendarWidget> createState() => _CalendarWidgetState();
}

class _CalendarWidgetState extends ConsumerState<CalendarWidget> {
  late DateTime _focusedMonth;
  final Map<String, double> _dailyExpenses = {};
  final Map<String, double> _dailyIncome = {};
  final Map<String, List<Transaction>> _dailyTransactions = {};

  @override
  void initState() {
    super.initState();
    _focusedMonth = DateTime.now();
    _extractTransactionDates();
  }

  @override
  void didUpdateWidget(covariant CalendarWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.transactions != widget.transactions) {
      _extractTransactionDates();
    }
  }

  void _extractTransactionDates() {
    _dailyExpenses.clear();
    _dailyIncome.clear();
    _dailyTransactions.clear();

    // Split parts only allocate categories; the parent is the entry. Daily totals
    // leave out card payments and transfers like the dashboard does (Audit v2 #36).
    for (var tx in widget.transactions) {
      if (tx.parentId != null) continue;
      final key = tx.date.toIso8601String().substring(0, 10);
      _dailyTransactions.putIfAbsent(key, () => []).add(tx);
    }
    PeriodTotals.byDay(widget.transactions).forEach((key, t) {
      if (t.expenseMinor != 0) _dailyExpenses[key] = t.expenseMinor / 100;
      if (t.incomeMinor != 0) _dailyIncome[key] = t.incomeMinor / 100;
    });
  }

  int _getDaysInMonth(DateTime date) {
    return DateTime(date.year, date.month + 1, 0).day;
  }

  int _getStartWeekday(DateTime date) {
    // weekday is 1 for Mon, 7 for Sun. We normalize to 0 for Mon, 6 for Sun.
    return DateTime(date.year, date.month, 1).weekday - 1;
  }

  void _previousMonth() {
    setState(() {
      _focusedMonth = DateTime(_focusedMonth.year, _focusedMonth.month - 1);
    });
  }

  void _nextMonth() {
    setState(() {
      _focusedMonth = DateTime(_focusedMonth.year, _focusedMonth.month + 1);
    });
  }

  void _onDayTap(DateTime date) {
    // The per-day map is already built from the ledger, so a tap reads one entry (#116).
    final dayTxs = List<Transaction>.of(
        _dailyTransactions[date.toIso8601String().substring(0, 10)] ?? const []);

    _showDayTransactionsBottomSheet(date, dayTxs);
  }

  void _showDayTransactionsBottomSheet(DateTime date, List<Transaction> txs) {
    final currency = widget.currencyOverride ?? ref.read(authProvider).profile?.preferredCurrency ?? 'USD';
    final text = Theme.of(context).textTheme;
    final palette = AppPalette.of(context);

    // Pre-calculate income & expense totals for this day
    final dayTotals = PeriodTotals.byDay(txs).values.fold(PeriodTotals.zero,
        (a, b) => PeriodTotals(a.incomeMinor + b.incomeMinor, a.expenseMinor + b.expenseMinor));
    final double dayIncome = dayTotals.incomeMinor / 100;
    final double dayExpenses = dayTotals.expenseMinor / 100;
    final double dayNet = dayIncome - dayExpenses;

    showGlassSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            return Container(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
              constraints: BoxConstraints(
                maxHeight: MediaQuery.of(context).size.height * 0.80,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // ── Header Row ──────────────────────────────────────────
                  Row(
                    children: [
                      Expanded(child: Text(DateFormat('MMMM dd, yyyy').format(date), style: text.titleLarge)),
                      if (!widget.isReadOnly)
                        IconButton(
                          tooltip: 'Add transaction',
                          onPressed: () {
                            Navigator.pop(context);
                            _openTransactionForm(date);
                          },
                          icon: Icon(Icons.add_circle, color: palette.gold, size: 32),
                        ),
                    ],
                  ),

                  // ── Day Summary Strip ────────────────────────────────────
                  if (txs.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    GlassmorphismCard(
                      child: Row(
                        children: [
                          _dayTotal(Icons.arrow_downward, 'INCOME', '+${CurrencyFormatter.format(dayIncome, currency)}',
                              palette.income),
                          const SizedBox(width: 16),
                          _dayTotal(Icons.arrow_upward, 'EXPENSE', '-${CurrencyFormatter.format(dayExpenses, currency)}',
                              palette.expense),
                          const SizedBox(width: 16),
                          _dayTotal(
                            dayNet >= 0 ? Icons.trending_up : Icons.trending_down,
                            'NET',
                            '${dayNet >= 0 ? '+' : ''}${CurrencyFormatter.format(dayNet, currency)}',
                            dayNet >= 0 ? palette.income : palette.expense,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                  ],

                  // ── Transaction List ─────────────────────────────────────
                  if (txs.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 40),
                      child: Center(
                        child: Text(
                          'No transactions logged for this day.',
                          style: text.bodyMedium?.copyWith(color: palette.muted),
                        ),
                      ),
                    )
                  else
                    Flexible(
                      child: ListView.builder(
                        shrinkWrap: true,
                        itemCount: txs.length,
                        itemBuilder: (context, index) {
                          final tx = txs[index];
                          final isIncome = tx.type == 'income';

                          final tone = isIncome ? palette.income : palette.expense;

                          return InkWell(
                            onTap: () {
                              if (widget.isReadOnly) {
                                if (widget.onTransactionTap != null) {
                                  widget.onTransactionTap!(tx);
                                }
                              } else {
                                Navigator.pop(context);
                                _openTransactionForm(date, tx);
                              }
                            },
                            borderRadius: BorderRadius.circular(12),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 12),
                              child: Row(
                                children: [
                                  IconTile(isIncome ? Icons.arrow_downward : Icons.arrow_upward, color: tone),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(tx.title, style: text.titleSmall),
                                        if (tx.note != null && tx.note!.isNotEmpty)
                                          Text(
                                            tx.note!,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: text.bodySmall,
                                          ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Text(
                                    '${isIncome ? '+' : '-'}${CurrencyFormatter.format(tx.amount, currency)}',
                                    style: text.titleMedium?.copyWith(color: tone),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  void _openTransactionForm(DateTime date, [Transaction? tx]) {
    showGlassSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (context) => TransactionForm(
        initialDate: date,
        transaction: tx,
      ),
    );
  }


  Widget _dayTotal(IconData icon, String label, String amount, Color tone) {
    final text = Theme.of(context).textTheme;
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: tone, size: 16),
              const SizedBox(width: 4),
              Flexible(child: Text(label, overflow: TextOverflow.ellipsis, style: text.labelMedium)),
            ],
          ),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(amount, style: text.titleMedium?.copyWith(color: tone)),
          ),
        ],
      ),
    );
  }

  /// The lamp over a day: the more of the month's busiest day was spent, the brighter it glows.
  static const _glow = [0.0, 0.14, 0.28, 0.44, 0.64, 0.88];

  Widget _legendBox(Color color) => Container(
        width: 12,
        height: 12,
        margin: const EdgeInsets.symmetric(horizontal: 2),
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(4),
          border: Border.all(color: AppPalette.of(context).line),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final palette = AppPalette.of(context);
    final totalDays = _getDaysInMonth(_focusedMonth);
    final startWeekday = _getStartWeekday(_focusedMonth);
    
    final list = <Widget>[];

    // Add empty spacer cells for weekdays preceding the 1st of the month
    for (int i = 0; i < startWeekday; i++) {
      list.add(const SizedBox());
    }

    // Add active date cells
    final now = DateTime.now();
    final todayStr = now.toIso8601String().substring(0, 10);

    var busiestDay = 0.0;
    for (int day = 1; day <= totalDays; day++) {
      final spent = _dailyExpenses[DateTime(_focusedMonth.year, _focusedMonth.month, day).toIso8601String().substring(0, 10)] ?? 0.0;
      if (spent > busiestDay) busiestDay = spent;
    }

    for (int day = 1; day <= totalDays; day++) {
      final cellDate = DateTime(_focusedMonth.year, _focusedMonth.month, day);
      final cellDateStr = cellDate.toIso8601String().substring(0, 10);
      
      final isToday = cellDateStr == todayStr;
      
      final txs = _dailyTransactions[cellDateStr] ?? [];
      final expenses = _dailyExpenses[cellDateStr] ?? 0.0;

      Color? cellBg;
      var textColor = palette.ink;
      var spendLevel = 0;

      if (txs.isEmpty) {
        textColor = palette.muted;
      } else if (expenses == 0) {
        cellBg = palette.income.withValues(alpha: 0.16);
        textColor = palette.legible(palette.income, tint: 0.16);
      } else {
        // Bands follow this month's own busiest day, so they suit any currency (#105).
        spendLevel = calendarSpendLevel(expenses, busiestDay);
        cellBg = AppColors.gold.withValues(alpha: _glow[spendLevel]);
        if (spendLevel >= 4) textColor = AppColors.darkBackground;
      }

      list.add(
        InkWell(
          onTap: () => _onDayTap(cellDate),
          borderRadius: BorderRadius.circular(8),
          child: Container(
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: cellBg,
              borderRadius: BorderRadius.circular(8),
              border: isToday ? Border.all(color: palette.ink, width: 2) : null,
            ),
            child: Semantics(
              label: '${DateFormat('d MMMM').format(cellDate)}, ${txs.isEmpty ? 'no transactions' : '${txs.length} transactions'}'
                  '${spendLevel > 0 ? ', spending level $spendLevel of 5' : ''}',
              excludeSemantics: true,
              button: true,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    day.toString(),
                    style: (isToday || spendLevel > 1 ? text.titleSmall : text.bodyMedium)?.copyWith(color: textColor),
                  ),
                  // One dot per spending level: the colour is not the only cue.
                  if (spendLevel > 0)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (var i = 0; i < spendLevel; i++)
                          Container(
                            width: 4,
                            height: 4,
                            margin: const EdgeInsets.symmetric(horizontal: 0.5),
                            decoration: BoxDecoration(color: textColor, shape: BoxShape.circle),
                          ),
                      ],
                    ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    final monthLabel = DateFormat('MMMM yyyy').format(_focusedMonth);

    return GestureDetector(
      onHorizontalDragEnd: (details) {
        if (details.primaryVelocity == null) return;
        if (details.primaryVelocity! < -300) {
          _nextMonth();
        } else if (details.primaryVelocity! > 300) {
          _previousMonth();
        }
      },
      behavior: HitTestBehavior.translucent,
      child: GlassmorphismCard(
        child: Column(
        children: [
          // Header selector
          MonthRow(monthLabel, onPrevious: _previousMonth, onNext: _nextMonth),
          
          const SizedBox(height: 8),

          // Weekday Labels Row
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: ['M', 'T', 'W', 'T', 'F', 'S', 'S'].map((label) {
              return SizedBox(
                width: 32,
                child: Center(child: Text(label, style: text.labelSmall)),
              );
            }).toList(),
          ),
          
          const SizedBox(height: 8),

          // Grid Days
          GridView.count(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            crossAxisCount: 7,
            mainAxisSpacing: 4,
            crossAxisSpacing: 4,
            childAspectRatio: 1.0,
            children: list,
          ),

          const SizedBox(height: 16),

          // Heatmap Legend
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text('Less ', style: text.labelSmall),
              for (final glow in _glow) _legendBox(AppColors.gold.withValues(alpha: glow)),
              Text(' More', style: text.labelSmall),
              const SizedBox(width: 16),
              _legendBox(palette.income.withValues(alpha: 0.4)),
              Flexible(child: Text(' Income Only', overflow: TextOverflow.ellipsis, style: text.labelSmall)),
            ],
          ),
        ],
      ),
    ));
  }
}
