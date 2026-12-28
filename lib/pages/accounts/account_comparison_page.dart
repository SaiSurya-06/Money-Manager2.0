import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:intl/intl.dart';
import '../../models/account.dart';
import '../../providers/accounts_provider.dart';
import '../../providers/transactions_provider.dart' hide DateTimeRange;
import '../../providers/auth_provider.dart';
import '../../widgets/common/empty_state.dart';
import '../../widgets/common/glassmorphism_card.dart';
import '../../widgets/common/page_hero.dart';
import '../../widgets/common/status_pill.dart';
import '../../core/finance/period_totals.dart';
import '../../core/utils/currency_formatter.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common/picker_theme.dart';

class AccountComparisonPage extends ConsumerStatefulWidget {
  const AccountComparisonPage({super.key});

  @override
  ConsumerState<AccountComparisonPage> createState() => _AccountComparisonPageState();
}

class _AccountComparisonPageState extends ConsumerState<AccountComparisonPage> {
  String _sortBy = 'balance';
  Set<int> _selectedAccountIds = {};
  DateTimeRange? _selectedDateRange;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final accounts = ref.read(accountsProvider).activeAccounts;
      setState(() {
        _selectedAccountIds = accounts.map((a) => a.id!).toSet();
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final accountsState = ref.watch(accountsProvider);
    final txState = ref.watch(transactionsProvider);
    final authState = ref.watch(authProvider);
    final currency = authState.profile?.preferredCurrency ?? 'USD';
    final text = Theme.of(context).textTheme;
    final palette = AppPalette.of(context);
    final now = DateTime.now();

    final accounts = accountsState.activeAccounts;
    if (accounts.isEmpty) {
      return Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(flexibleSpace: const GlassBar(), title: const BarTitle('Account Comparison')),
        body: ListView(
          clipBehavior: Clip.none, // the hero is also painted behind the app bar
          padding: EdgeInsets.zero,
          children: const [
            PageHero(child: PageName('Account Comparison')),
            SizedBox(height: 64),
            EmptyState('No accounts to compare.', icon: Icons.account_balance_wallet_outlined),
          ],
        ),
      );
    }

    final filteredAccounts = accounts.where((a) => _selectedAccountIds.contains(a.id)).toList();

    // Calculate per-account metrics
    final List<Map<String, dynamic>> accountMetrics = [];
    double totalBalance = 0;
    double totalIncome = 0;
    double totalExpenses = 0;

    for (var acc in filteredAccounts) {
      // Same rows as the dashboard (splits once, card payments and transfers out),
      // and the chosen end day is included (Audit v2 #6).
      final range = _selectedDateRange;
      final from = range?.start ?? DateTime(now.year, now.month, 1);
      final to = range?.end ?? DateTime(now.year, now.month + 1, 0);
      final totals = PeriodTotals.of(txState.transactions, from: from, to: to, accountIds: {acc.id!});
      // Transfers, card bills and goal moves are not income or spending, but they move the balance.
      final moves = PeriodTotals.movesOf(txState.transactions, from: from, to: to, accountId: acc.id!);
      final monthIncome = totals.incomeMinor / 100;
      final monthExpenses = totals.expenseMinor / 100;

      final net = monthIncome - monthExpenses;
      totalBalance += acc.balance;
      totalIncome += monthIncome;
      totalExpenses += monthExpenses;

      accountMetrics.add({
        'account': acc,
        'income': monthIncome,
        'expenses': monthExpenses,
        'net': net,
        'movedIn': moves.inMinor / 100,
        'movedOut': moves.outMinor / 100,
        // What the card owes: a card in credit uses none of its limit.
        'utilization': acc.type == 'Credit Card' && acc.limitAmount != null && acc.limitAmount! > 0
            ? (acc.pendingPayment / acc.limitAmount!).clamp(0.0, 1.0)
            : 0.0,
      });
    }

    // Sort
    accountMetrics.sort((a, b) {
      switch (_sortBy) {
        case 'balance':
          return (b['account'] as Account).balance.compareTo((a['account'] as Account).balance);
        case 'income':
          return (b['income'] as double).compareTo(a['income'] as double);
        case 'expenses':
          return (b['expenses'] as double).compareTo(a['expenses'] as double);
        case 'net':
          return (b['net'] as double).compareTo(a['net'] as double);
        default:
          return 0;
      }
    });

    // Chart data
    final List<BarChartGroupData> barGroups = [];
    for (int i = 0; i < accountMetrics.length && i < 6; i++) {
      final m = accountMetrics[i];
      barGroups.add(BarChartGroupData(
        x: i,
        barRods: [
          BarChartRodData(toY: m['income'] as double, color: palette.incomeMark, width: 12, borderRadius: const BorderRadius.vertical(top: Radius.circular(4))),
          BarChartRodData(toY: m['expenses'] as double, color: palette.expenseMark, width: 12, borderRadius: const BorderRadius.vertical(top: Radius.circular(4))),
        ],
      ));
    }

    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        flexibleSpace: const GlassBar(),
        title: const FittedBox(fit: BoxFit.scaleDown, child: Text('Account Comparison')), // beside two icons
        actions: [
          IconButton(
            icon: const Icon(Icons.date_range),
            onPressed: () async {
              final picked = await pickDateRange(
                context,
                current: _selectedDateRange,
                initial: _selectedDateRange ?? DateTimeRange(
                  start: DateTime(now.year, now.month, 1),
                  end: DateTime(now.year, now.month, now.day),
                ),
              );
              if (picked != null) {
                setState(() {
                  _selectedDateRange = picked;
                });
              }
            },
            tooltip: 'Select Date Range',
          ),
          PopupMenuButton<String>(
            icon: const Icon(Icons.sort),
            onSelected: (val) => setState(() => _sortBy = val),
            itemBuilder: (_) => [
              const PopupMenuItem(value: 'balance', child: Text('Sort by Balance')),
              const PopupMenuItem(value: 'income', child: Text('Sort by Income')),
              const PopupMenuItem(value: 'expenses', child: Text('Sort by Expenses')),
              const PopupMenuItem(value: 'net', child: Text('Sort by Net')),
            ],
          ),
        ],
      ),
      body: SingleChildScrollView(
        clipBehavior: Clip.none, // so the hero is also painted behind the app bar
        padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            PageHero(
              child: filteredAccounts.isEmpty
                  ? Text('Select at least one account to compare.', style: text.titleMedium)
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Total Balance', style: text.labelMedium),
                        const SizedBox(height: 4),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Text(CurrencyFormatter.format(totalBalance, currency), style: text.displayMedium),
                        ),
                        const SizedBox(height: 16),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            _metric('Total Income', CurrencyFormatter.format(totalIncome, currency),
                                color: palette.income, lead: true),
                            const SizedBox(width: 16),
                            _metric('Total Expenses', CurrencyFormatter.format(totalExpenses, currency),
                                color: palette.expense, lead: true),
                          ],
                        ),
                      ],
                    ),
            ),

            if (_selectedDateRange != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 4, 16), // the button's label ends at 16
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Comparing: ${DateFormat('MMM dd, yyyy').format(_selectedDateRange!.start)} - ${DateFormat('MMM dd, yyyy').format(_selectedDateRange!.end)}',
                        style: text.bodySmall,
                      ),
                    ),
                    TextButton(
                      onPressed: () => setState(() => _selectedDateRange = null),
                      child: const Text('Reset Range'),
                    ),
                  ],
                ),
              ),

            // Account selection chips
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text('SELECT ACCOUNTS TO COMPARE', style: text.labelMedium),
            ),
            SizedBox(
              height: 48, // a touch target; the chip itself is lower
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.only(left: 16, right: 8),
                children: accounts.map((acc) {
                  final hex = '0xFF${acc.color.replaceAll("#", "")}';
                  final color = Color(int.tryParse(hex) ?? 0xFF757575);
                  final isSelected = _selectedAccountIds.contains(acc.id);

                  return Padding(
                    padding: const EdgeInsets.only(right: 8.0),
                    child: FilterChip(
                      label: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [_dot(color), const SizedBox(width: 8), Text(acc.name)],
                      ),
                      selected: isSelected,
                      onSelected: (selected) {
                        setState(() {
                          if (selected) {
                            _selectedAccountIds.add(acc.id!);
                          } else {
                            if (_selectedAccountIds.length > 1) {
                              _selectedAccountIds.remove(acc.id);
                            }
                          }
                        });
                      },
                    ),
                  );
                }).toList(),
              ),
            ),

            if (filteredAccounts.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 24, 16, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Bar chart
                    if (barGroups.isNotEmpty) ...[
                      Text('INCOME VS EXPENSES', style: text.titleMedium),
                      const SizedBox(height: 8),
                      GlassmorphismCard(
                        child: Column(
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                _dot(palette.incomeMark),
                                const SizedBox(width: 4),
                                Text('Income', style: text.labelSmall),
                                const SizedBox(width: 16),
                                _dot(palette.expenseMark),
                                const SizedBox(width: 4),
                                Text('Expenses', style: text.labelSmall),
                              ],
                            ),
                            const SizedBox(height: 16),
                            SizedBox(
                              height: 192,
                              child: BarChart(
                                BarChartData(
                                  alignment: BarChartAlignment.spaceAround,
                                  barGroups: barGroups,
                                  barTouchData: BarTouchData(
                                    touchTooltipData: BarTouchTooltipData(
                                      getTooltipColor: (_) => palette.raised,
                                      tooltipBorder: BorderSide(color: palette.line),
                                      getTooltipItem: (_, __, rod, ___) => BarTooltipItem(
                                        CurrencyFormatter.format(rod.toY, currency),
                                        text.labelMedium!.copyWith(color: palette.ink),
                                      ),
                                    ),
                                  ),
                                  titlesData: FlTitlesData(
                                    show: true,
                                    bottomTitles: AxisTitles(
                                      sideTitles: SideTitles(
                                        showTitles: true,
                                        reservedSize: 8 + MediaQuery.textScalerOf(context).scale(16),
                                        getTitlesWidget: (val, meta) {
                                          final idx = val.toInt();
                                          if (idx < accountMetrics.length) {
                                            final name = (accountMetrics[idx]['account'] as Account).name;
                                            return SideTitleWidget(
                                              axisSide: meta.axisSide,
                                              child: SizedBox(
                                                width: meta.parentAxisSize / barGroups.length - 4,
                                                child: Text(
                                                  name,
                                                  maxLines: 1,
                                                  overflow: TextOverflow.ellipsis,
                                                  textAlign: TextAlign.center,
                                                  style: text.labelSmall,
                                                ),
                                              ),
                                            );
                                          }
                                          return const Text('');
                                        },
                                      ),
                                    ),
                                    leftTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                                    topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                                    rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                                  ),
                                  borderData: FlBorderData(
                                    show: true,
                                    border: Border(bottom: BorderSide(color: palette.muted.withValues(alpha: 0.5))),
                                  ),
                                  gridData: const FlGridData(show: false),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 24),
                    ],

                    // Account detail cards
                    Text('ACCOUNT DETAILS', style: text.titleMedium),
                    const SizedBox(height: 8),
                    ...accountMetrics.map((m) {
                      final acc = m['account'] as Account;
                      final hex = '0xFF${acc.color.replaceAll("#", "")}';
                      final color = Color(int.tryParse(hex) ?? 0xFFE53935);
                      final net = m['net'] as double;
                      final movedIn = m['movedIn'] as double, movedOut = m['movedOut'] as double;
                      final change = net + movedIn - movedOut;
                      final utilization = m['utilization'] as double;

                      return Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: GlassmorphismCard(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          acc.name,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: text.titleSmall,
                                        ),
                                        const SizedBox(height: 4),
                                        StatusPill(acc.type.toUpperCase(), color: color),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 16),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.end,
                                      children: [
                                        Text('Balance', style: text.labelMedium),
                                        FittedBox(
                                          fit: BoxFit.scaleDown,
                                          child: Text(
                                            CurrencyFormatter.format(acc.balance, currency),
                                            style: text.titleLarge,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 16),
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  _metric('Income', CurrencyFormatter.format(m['income'] as double, currency),
                                      color: palette.income),
                                  const SizedBox(width: 8),
                                  _metric('Expenses', CurrencyFormatter.format(m['expenses'] as double, currency),
                                      color: palette.expense),
                                  const SizedBox(width: 8),
                                  _metric('Net', CurrencyFormatter.format(net, currency),
                                      color: net >= 0 ? palette.income : palette.expense),
                                ],
                              ),
                              if (movedIn > 0 || movedOut > 0) ...[
                                const SizedBox(height: 12),
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  children: [
                                    _metric('Transfers in', CurrencyFormatter.format(movedIn, currency)),
                                    const SizedBox(width: 8),
                                    _metric('Transfers out', CurrencyFormatter.format(movedOut, currency)),
                                    const SizedBox(width: 8),
                                    _metric('Net after transfers', CurrencyFormatter.format(change, currency),
                                        color: change >= 0 ? palette.income : palette.expense),
                                  ],
                                ),
                              ],
                              if (acc.type == 'Credit Card' && acc.limitAmount != null && acc.limitAmount! > 0) ...[
                                const SizedBox(height: 16),
                                LinearProgressIndicator(
                                  value: utilization,
                                  borderRadius: BorderRadius.circular(4),
                                  color: utilization > 0.8
                                      ? palette.expense
                                      : (utilization > 0.5 ? AppColors.gold : palette.income),
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  'Credit Utilization: ${(utilization * 100).toStringAsFixed(0)}% of ${CurrencyFormatter.format(acc.limitAmount!, currency)}',
                                  style: text.bodySmall,
                                ),
                              ],
                            ],
                          ),
                        ),
                      );
                    }),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// A figure under its label, in an equal share of its row.
  Widget _metric(String label, String value, {Color? color, bool lead = false}) {
    final text = Theme.of(context).textTheme;
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: text.labelMedium),
          const SizedBox(height: 4),
          SizedBox(
            // the labels of a row stay level when a figure shrinks
            height: MediaQuery.textScalerOf(context).scale(lead ? 24 : 20),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(value, style: (lead ? text.titleMedium : text.titleSmall)?.copyWith(color: color)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _dot(Color color) => Container(
        width: 8,
        height: 8,
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      );
}
