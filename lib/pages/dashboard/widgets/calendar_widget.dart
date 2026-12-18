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
    final isDark = Theme.of(context).brightness == Brightness.dark;

    // Pre-calculate income & expense totals for this day
    final dayTotals = PeriodTotals.byDay(txs).values.fold(PeriodTotals.zero,
        (a, b) => PeriodTotals(a.incomeMinor + b.incomeMinor, a.expenseMinor + b.expenseMinor));
    final double dayIncome = dayTotals.incomeMinor / 100;
    final double dayExpenses = dayTotals.expenseMinor / 100;
    final double dayNet = dayIncome - dayExpenses;

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: isDark ? AppColors.dialogDark : Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            return Container(
              padding: const EdgeInsets.all(24),
              constraints: BoxConstraints(
                maxHeight: MediaQuery.of(context).size.height * 0.80,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Drag handle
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
                  const SizedBox(height: 20),

                  // ── Header Row ──────────────────────────────────────────
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        DateFormat('MMMM dd, yyyy').format(date),
                        style: const TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.bold,
                          ),
                      ),
                      if (!widget.isReadOnly)
                        IconButton(
                          onPressed: () {
                            Navigator.pop(context);
                            _openTransactionForm(date);
                          },
                          icon: const Icon(Icons.add_circle,
                              color: AppColors.expense, size: 30),
                        ),
                    ],
                  ),

                  // ── Day Summary Strip ────────────────────────────────────
                  if (txs.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        // Income tile
                        Expanded(
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 14, vertical: 12),
                            decoration: BoxDecoration(
                              color: Colors.green.withValues(alpha: 
                                  isDark ? 0.15 : 0.08),
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                  color: Colors.green.withValues(alpha: 0.25)),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Row(
                                  children: [
                                    Icon(Icons.arrow_downward,
                                        color: Colors.green, size: 13),
                                    SizedBox(width: 4),
                                    Text(
                                      'INCOME',
                                      style: TextStyle(
                                        fontSize: 10,
                                        fontWeight: FontWeight.bold,
                                        color: Colors.green,
                                        letterSpacing: 0.8,
                                        ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  '+${CurrencyFormatter.format(dayIncome, currency)}',
                                  style: const TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.bold,
                                    color: Colors.green,
                                    ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        // Expense tile
                        Expanded(
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 14, vertical: 12),
                            decoration: BoxDecoration(
                              color: AppColors.expense
                                  .withValues(alpha: isDark ? 0.15 : 0.08),
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                  color: AppColors.expense
                                      .withValues(alpha: 0.25)),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Row(
                                  children: [
                                    Icon(Icons.arrow_upward,
                                        color: AppColors.expense, size: 13),
                                    SizedBox(width: 4),
                                    Text(
                                      'EXPENSE',
                                      style: TextStyle(
                                        fontSize: 10,
                                        fontWeight: FontWeight.bold,
                                        color: AppColors.expense,
                                        letterSpacing: 0.8,
                                        ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  '-${CurrencyFormatter.format(dayExpenses, currency)}',
                                  style: const TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.bold,
                                    color: AppColors.expense,
                                    ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        // Net tile
                        Expanded(
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 14, vertical: 12),
                            decoration: BoxDecoration(
                              color: (dayNet >= 0 ? Colors.green : AppColors.expense)
                                  .withValues(alpha: isDark ? 0.12 : 0.06),
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: (dayNet >= 0
                                        ? Colors.green
                                        : AppColors.expense)
                                    .withValues(alpha: 0.2),
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Icon(
                                      dayNet >= 0
                                          ? Icons.trending_up
                                          : Icons.trending_down,
                                      color: dayNet >= 0
                                          ? Colors.green
                                          : AppColors.expense,
                                      size: 13,
                                    ),
                                    const SizedBox(width: 4),
                                    Text(
                                      'NET',
                                      style: TextStyle(
                                        fontSize: 10,
                                        fontWeight: FontWeight.bold,
                                        color: dayNet >= 0
                                            ? Colors.green
                                            : AppColors.expense,
                                        letterSpacing: 0.8,
                                        ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  '${dayNet >= 0 ? '+' : ''}${CurrencyFormatter.format(dayNet, currency)}',
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.bold,
                                    color: dayNet >= 0
                                        ? Colors.green
                                        : AppColors.expense,
                                    ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Divider(
                        height: 1,
                        thickness: 0.5,
                        color: isDark
                            ? Colors.white12
                            : Colors.black12),
                    const SizedBox(height: 8),
                  ],

                  // ── Transaction List ─────────────────────────────────────
                  if (txs.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 40),
                      child: Center(
                        child: Text(
                          'No transactions logged for this day.',
                          style: TextStyle(
                            color: isDark ? Colors.white54 : Colors.black45,
                            ),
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

                          return Padding(
                            padding:
                                const EdgeInsets.symmetric(vertical: 4.0),
                            child: InkWell(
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
                                padding: const EdgeInsets.symmetric(
                                    vertical: 8.0, horizontal: 8.0),
                                child: Row(
                                  children: [
                                    Container(
                                      width: 42,
                                      height: 42,
                                      decoration: BoxDecoration(
                                        color: (isIncome
                                                ? Colors.green
                                                : AppColors.expense)
                                            .withValues(alpha: 0.1),
                                        shape: BoxShape.circle,
                                      ),
                                      child: Icon(
                                        isIncome
                                            ? Icons.arrow_downward
                                            : Icons.arrow_upward,
                                        color: isIncome
                                            ? Colors.green
                                            : AppColors.expense,
                                        size: 18,
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            tx.title,
                                            style: const TextStyle(
                                              fontWeight: FontWeight.bold,
                                              fontSize: 14,
                                              ),
                                          ),
                                          if (tx.note != null &&
                                              tx.note!.isNotEmpty)
                                            Text(
                                              tx.note!,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                color: Colors.grey,
                                                fontSize: 11,
                                                ),
                                            ),
                                        ],
                                      ),
                                    ),
                                    Text(
                                      '${isIncome ? '+' : '-'}${CurrencyFormatter.format(tx.amount, currency)}',
                                      style: TextStyle(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 14,
                                        color: isIncome
                                            ? Colors.green
                                            : AppColors.expense,
                                        ),
                                    ),
                                  ],
                                ),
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
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => TransactionForm(
        initialDate: date,
        transaction: tx,
      ),
    );
  }



  Widget _buildLegendBox(Color bg, Color border) {
    return Container(
      width: 10,
      height: 10,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(2),
        border: Border.all(color: border, width: 0.5),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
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
      Color? cellBorder;
      Color textColor = isDark ? Colors.white70 : Colors.black87;
      FontWeight textWeight = FontWeight.normal;
      var spendLevel = 0;

      if (isToday) {
        cellBorder = AppColors.expense;
        textWeight = FontWeight.bold;
      }

      if (txs.isEmpty) {
        cellBg = isDark ? Colors.white.withValues(alpha: 0.04) : Colors.black.withValues(alpha: 0.02);
        textColor = isDark ? Colors.white30 : Colors.black38;
      } else if (expenses == 0) {
        cellBg = Colors.blue.withValues(alpha: isDark ? 0.2 : 0.1);
        cellBorder = cellBorder ?? Colors.blue.withValues(alpha: 0.4);
        textColor = isDark ? Colors.blueAccent : Colors.blue[800]!;
      } else {
        // Bands follow this month's own busiest day, so they suit any currency (#105).
        final level = calendarSpendLevel(expenses, busiestDay);
        spendLevel = level;
        if (level == 1) {
          cellBg = Colors.green.withValues(alpha: isDark ? 0.2 : 0.12);
          cellBorder = cellBorder ?? Colors.green.withValues(alpha: 0.3);
          textColor = isDark ? Colors.greenAccent : Colors.green[800]!;
        } else if (level == 2) {
          cellBg = Colors.green.withValues(alpha: isDark ? 0.45 : 0.3);
          cellBorder = cellBorder ?? Colors.green.withValues(alpha: 0.6);
          textColor = isDark ? Colors.white : Colors.green[900]!;
          textWeight = FontWeight.bold;
        } else if (level == 3) {
          cellBg = AppColors.expense.withValues(alpha: isDark ? 0.2 : 0.12);
          cellBorder = cellBorder ?? AppColors.expense.withValues(alpha: 0.3);
          textColor = isDark ? const Color(0xFFFF8A80) : const Color(0xFFC62828);
        } else if (level == 4) {
          cellBg = AppColors.expense.withValues(alpha: isDark ? 0.45 : 0.3);
          cellBorder = cellBorder ?? AppColors.expense.withValues(alpha: 0.6);
          textColor = isDark ? Colors.white : const Color(0xFFB71C1C);
          textWeight = FontWeight.bold;
        } else {
          cellBg = AppColors.expense.withValues(alpha: isDark ? 0.75 : 0.65);
          cellBorder = cellBorder ?? AppColors.expense;
          textColor = Colors.white;
          textWeight = FontWeight.bold;
        }
      }

      list.add(
        InkWell(
          onTap: () => _onDayTap(cellDate),
          borderRadius: BorderRadius.circular(10),
          child: Container(
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: cellBg,
              borderRadius: BorderRadius.circular(10),
              border: cellBorder != null 
                  ? Border.all(color: cellBorder, width: isToday ? 1.5 : 1.0)
                  : null,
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
                    style: TextStyle(
                      fontWeight: textWeight,
                      fontSize: 13,
                      color: textColor,
                      ),
                  ),
                  // One dot per spending level: the colour is not the only cue.
                  if (spendLevel > 0)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (var i = 0; i < spendLevel; i++)
                            Container(
                              width: 3,
                              height: 3,
                              margin: const EdgeInsets.symmetric(horizontal: 0.5),
                              decoration: BoxDecoration(color: textColor, shape: BoxShape.circle),
                            ),
                        ],
                      ),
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
        padding: const EdgeInsets.all(16),
        child: Column(
        children: [
          // Header selector
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              IconButton(tooltip: 'Previous', 
                onPressed: _previousMonth,
                icon: const Icon(Icons.chevron_left, size: 20),
              ),
              Text(
                monthLabel,
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 15,
                  ),
              ),
              IconButton(tooltip: 'Next', 
                onPressed: _nextMonth,
                icon: const Icon(Icons.chevron_right, size: 20),
              ),
            ],
          ),
          
          const SizedBox(height: 12),

          // Weekday Labels Row
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: ['M', 'T', 'W', 'T', 'F', 'S', 'S'].map((label) {
              return SizedBox(
                width: 32,
                child: Center(
                  child: Text(
                    label,
                    style: TextStyle(
                      color: isDark ? Colors.white30 : Colors.black38,
                      fontWeight: FontWeight.bold,
                      fontSize: 11,
                      ),
                  ),
                ),
              );
            }).toList(),
          ),
          
          const Divider(height: 16, thickness: 0.5),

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

          const SizedBox(height: 14),
          
          // Heatmap Legend
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                'Less ',
                style: TextStyle(
                  color: isDark ? Colors.white30 : Colors.black38,
                  fontSize: 10,
                  ),
              ),
              _buildLegendBox(isDark ? Colors.white.withValues(alpha: 0.04) : Colors.black.withValues(alpha: 0.02), isDark ? Colors.white10 : Colors.black12),
              const SizedBox(width: 4),
              _buildLegendBox(Colors.green.withValues(alpha: isDark ? 0.2 : 0.12), Colors.green.withValues(alpha: 0.3)),
              const SizedBox(width: 4),
              _buildLegendBox(Colors.green.withValues(alpha: isDark ? 0.45 : 0.3), Colors.green.withValues(alpha: 0.6)),
              const SizedBox(width: 4),
              _buildLegendBox(AppColors.expense.withValues(alpha: isDark ? 0.2 : 0.12), AppColors.expense.withValues(alpha: 0.3)),
              const SizedBox(width: 4),
              _buildLegendBox(AppColors.expense.withValues(alpha: isDark ? 0.45 : 0.3), AppColors.expense.withValues(alpha: 0.6)),
              const SizedBox(width: 4),
              _buildLegendBox(AppColors.expense.withValues(alpha: isDark ? 0.75 : 0.65), AppColors.expense),
              Text(
                ' More',
                style: TextStyle(
                  color: isDark ? Colors.white30 : Colors.black38,
                  fontSize: 10,
                  ),
              ),
              const SizedBox(width: 12),
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: Colors.blue.withValues(alpha: 0.3),
                  borderRadius: BorderRadius.circular(2),
                  border: Border.all(color: Colors.blue.withValues(alpha: 0.5), width: 0.5),
                ),
              ),
              Text(
                ' Income Only',
                style: TextStyle(
                  color: isDark ? Colors.white30 : Colors.black38,
                  fontSize: 10,
                  ),
              ),
            ],
          ),
        ],
      ),
    ));
  }
}


