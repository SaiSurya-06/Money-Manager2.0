import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../../core/utils/currency_formatter.dart';
import '../../../widgets/common/empty_state.dart';
import '../../../widgets/common/glassmorphism_card.dart';
import '../../../widgets/common/icon_tile.dart';
import '../../../widgets/common/menu_text.dart';
import '../../../widgets/common/page_hero.dart';
import '../../../widgets/common/status_pill.dart';
import '../../../core/analytics/monthly_report_generator.dart';
import '../../../core/utils/app_logger.dart';
import '../../../core/utils/pdf_report_helper.dart';
import '../../../providers/accounts_provider.dart';
import '../../../providers/transactions_provider.dart' hide DateTimeRange;
import '../../../providers/categories_provider.dart';
import '../../../providers/auth_provider.dart';
import '../../../theme/app_theme.dart';

class MonthlyReportsTab extends ConsumerStatefulWidget {
  const MonthlyReportsTab({super.key});

  @override
  ConsumerState<MonthlyReportsTab> createState() => _MonthlyReportsTabState();
}

class _MonthlyReportsTabState extends ConsumerState<MonthlyReportsTab> {
  List<String> _reportMonths = [];
  bool _isLoadingMonths = true;
  String? _selectedReportMonth;
  MonthlyReport? _selectedReport;
  bool _isLoadingReport = false;

  @override
  void initState() {
    super.initState();
    _loadReportMonths();
  }

  Future<void> _loadReportMonths() async {
    try {
      final months = await MonthlyReportGenerator.getAvailableReportMonths();
      if (mounted) {
        setState(() {
          _reportMonths = months;
          _isLoadingMonths = false;
          if (months.isNotEmpty) {
            final opening = MonthlyReportGenerator.openingMonth(months, DateTime.now());
            _selectedReportMonth = opening;
            _loadSelectedReport(opening);
          }
        });
      }
    } catch (e, st) {
      AppLogger.log('Loading report months failed', level: LogLevel.error, error: e, stackTrace: st, tag: 'MonthlyReports');
      if (mounted) {
        setState(() {
          _isLoadingMonths = false;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not load the report months. Please try again.'), backgroundColor: AppColors.expenseDark),
        );
      }
    }
  }

  Future<void> _loadSelectedReport(String monthStr) async {
    if (mounted) {
      setState(() {
        _isLoadingReport = true;
      });
    }
    try {
      final transactions = ref.read(transactionsProvider).transactions;
      final currency = ref.read(authProvider).profile?.preferredCurrency ?? 'USD';
      final report = await MonthlyReportGenerator.generateReportForMonth(
        monthStr,
        transactions,
        currency,
      );
      if (mounted) {
        setState(() {
          _selectedReport = report;
          _isLoadingReport = false;
        });
      }
    } catch (e, st) {
      AppLogger.log('Generating the monthly report failed', level: LogLevel.error, error: e, stackTrace: st, tag: 'MonthlyReports');
      if (mounted) {
        setState(() {
          _isLoadingReport = false;
          _selectedReport = null;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not generate this report. Please try again.'), backgroundColor: AppColors.expenseDark),
        );
      }
    }
  }

  String _formatMonthLabel(String yyyyMM) {
    try {
      final date = DateTime.parse('$yyyyMM-01');
      return DateFormat('MMMM yyyy').format(date);
    } catch (_) {
      return yyyyMM;
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final palette = AppPalette.of(context);
    final currency = ref.watch(authProvider).profile?.preferredCurrency ?? 'USD';
    final categories = ref.watch(categoriesProvider).categories;
    final transactions = ref.watch(transactionsProvider).transactions;
    // The progress bar's rule: a deficit or a month with no income is never shown in green.
    final rate = _selectedReport?.savingsRate ?? 0;
    final rateColor = rate >= 20.0
        ? palette.income
        : (rate > 0.0 ? palette.gold : palette.expense);

    if (_isLoadingMonths) {
      return const PageHero(
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: 40),
          child: Center(child: CircularProgressIndicator()),
        ),
      );
    }

    if (_reportMonths.isEmpty) {
      return PageHero(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const IconTile(Icons.description_outlined, size: 56),
            const SizedBox(height: 16),
            Text('No Reports Available', style: text.headlineMedium),
            const SizedBox(height: 4),
            Text(
              'Add transactions to generate monthly reports.',
              style: text.bodyMedium?.copyWith(color: palette.muted),
            ),
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        PageHero(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Dropdown month selector
              Text('SELECT REPORT MONTH', style: text.labelMedium),
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                value: (_reportMonths.contains(_selectedReportMonth))
                    ? _selectedReportMonth
                    : (_reportMonths.isNotEmpty ? _reportMonths.first : null),
                isExpanded: true,
                decoration: const InputDecoration(
                  contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                ),
                style: text.dropdown,
                items: _reportMonths.map((month) {
                  return DropdownMenuItem<String>(
                    value: month,
                    child: MenuText(_formatMonthLabel(month)),
                  );
                }).toList(),
                onChanged: (val) {
                  if (val != null) {
                    setState(() {
                      _selectedReportMonth = val;
                    });
                    _loadSelectedReport(val);
                  }
                },
              ),
              if (_isLoadingReport)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 40),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (_selectedReport != null) ...[
                // 1. Overview
                const SizedBox(height: 24),
                SizedBox(
                  width: double.infinity,
                  child: Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    spacing: 8,
                    children: [
                      Text('FINANCIAL REPORT SUMMARY', style: text.labelMedium),
                      Text(_selectedReport!.formattedMonth.toUpperCase(), style: text.labelMedium),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                _buildFigure(
                  'Net Savings',
                  CurrencyFormatter.format(_selectedReport!.totalSavings, currency),
                  text.displayMedium?.copyWith(color: _selectedReport!.totalSavings >= 0 ? null : palette.expense),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    StatusPill(
                      _selectedReport!.totalIncome == 0
                          ? 'No income'
                          : 'Savings Rate: ${_selectedReport!.savingsRate.toStringAsFixed(1)}%',
                      color: rateColor,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: LinearProgressIndicator(
                        value: (_selectedReport!.savingsRate / 100.0).clamp(0.0, 1.0),
                        color: rateColor,
                        minHeight: 8,
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 24),
                Row(
                  children: [
                    Expanded(
                      child: _buildFigure(
                        'Total Inflow',
                        CurrencyFormatter.format(_selectedReport!.totalIncome, currency),
                        text.titleMedium?.copyWith(color: palette.income),
                      ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: _buildFigure(
                        'Total Outflow',
                        CurrencyFormatter.format(_selectedReport!.totalExpense, currency),
                        text.titleMedium?.copyWith(color: palette.expense),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
        if (!_isLoadingReport && _selectedReport != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 2. Budget Compliance
                Text('BUDGET PERFORMANCE', style: text.titleMedium),
                const SizedBox(height: 8),
                GlassmorphismCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(child: Text('Budget Enforcements', style: text.titleSmall)),
                          const SizedBox(width: 8),
                          StatusPill(
                            '${_selectedReport!.totalBudgets - _selectedReport!.budgetsExceeded} of ${_selectedReport!.totalBudgets} Kept',
                            color: _selectedReport!.budgetsExceeded > 0 ? palette.expense : palette.income,
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      if (_selectedReport!.budgetDetails.isEmpty)
                        const EmptyState('No budgets configured for this month.')
                      else
                        ..._selectedReport!.budgetDetails.map((b) {
                          final isOver = (b['spent'] as num) > (b['limit'] as num);
                          return Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: Row(
                              children: [
                                Expanded(child: Text(b['categoryName'] as String, style: text.bodyMedium)),
                                const SizedBox(width: 8),
                                ConstrainedBox(
                                  constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.5),
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Text(
                                      '${CurrencyFormatter.format(b['spent'] as double, currency)} / ${CurrencyFormatter.format(b['limit'] as double, currency)}',
                                      style: text.labelMedium?.copyWith(color: isOver ? palette.expense : palette.ink),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          );
                        }),
                    ],
                  ),
                ),
                const SizedBox(height: 24),

                // 3. AI Smart Suggestions
                Text('AI ADVISORY RECOMMENDATIONS', style: text.titleMedium),
                const SizedBox(height: 8),
                ..._selectedReport!.suggestions.map((suggestion) {
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: GlassmorphismCard(
                      width: double.infinity,
                      child: Text(suggestion, style: text.bodyMedium), // each one opens with its own symbol
                    ),
                  );
                }),
                const SizedBox(height: 16),

                // 4. Export Button
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                onPressed: () async {
                  try {
                    final Map<int, String> categoryNames = {
                      for (var cat in categories) cat.id ?? 0: cat.name
                    };
                    final accounts = ref.read(accountsProvider).accounts;
                    final Map<int, String> accountNames = {
                      for (var acc in accounts) acc.id ?? 0: acc.name
                    };
                    final selectedMonthTxs = transactions.where((tx) {
                      return DateFormat('yyyy-MM').format(tx.date) == _selectedReportMonth;
                    }).toList();

                    await PdfReportHelper.generateAndShareReport(
                      transactions: selectedMonthTxs,
                      categoryNames: categoryNames,
                      accountNames: accountNames,
                      currency: currency,
                      dateRangeStr: _selectedReport!.formattedMonth,
                    );
                  } catch (e, st) {
                    AppLogger.log('Exporting the Financial Summary PDF failed', level: LogLevel.error, error: e, stackTrace: st, tag: 'MonthlyReports');
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Could not export the PDF. Please try again.'), backgroundColor: AppColors.expenseDark),
                      );
                    }
                  }
                },
                    icon: const Icon(Icons.share, size: 18),
                    label: const Text('Export & Share PDF Report'),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  /// A label with its amount below; a long amount shrinks instead of breaking across lines.
  Widget _buildFigure(String label, String value, TextStyle? style) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: Theme.of(context).textTheme.labelMedium),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(value, style: style),
          ),
        ],
      );
}
