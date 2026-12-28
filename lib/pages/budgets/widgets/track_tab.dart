import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../providers/budgets_provider.dart';
import '../../../providers/auth_provider.dart';
import '../../../providers/categories_provider.dart';
import '../../../providers/monthly_budget_summary_provider.dart';
import '../../../theme/app_theme.dart';
import '../../../widgets/common/empty_state.dart';
import '../../../widgets/common/glassmorphism_card.dart';
import '../../../widgets/common/icon_tile.dart';
import '../../../core/utils/app_logger.dart';
import '../../../core/utils/category_icon_helper.dart';
import '../../../core/utils/currency_formatter.dart';
import '../../../core/utils/pdf_report_helper.dart';
import '../../../models/category.dart';
import '../../../models/budget.dart';
import 'daily_spending_calendar.dart';
import 'financial_info.dart';
import '../../../widgets/common/glass_sheet.dart';

class TrackTab extends ConsumerStatefulWidget {
  const TrackTab({super.key});

  @override
  ConsumerState<TrackTab> createState() => _TrackTabState();
}

class _TrackTabState extends ConsumerState<TrackTab> {
  String _sortBy =
      'remaining_asc'; // Default: Critical first (Remaining Low to High)

  void _showExportMenu(
    BuildContext context,
    List<Budget> budgets,
    Map<int, double> spendings,
    List<Category> categories,
    String monthStr,
  ) {
    showGlassSheet<void>(
      context: context,
      builder: (context) {
        final text = Theme.of(context).textTheme;
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Export Monthly Budget Report', style: text.titleLarge),
              const SizedBox(height: 16),
              GlassmorphismCard(
                padding: EdgeInsets.zero,
                child: Column(
                  children: [
                    ListTile(
                      leading: const IconTile(Icons.picture_as_pdf),
                      title: Text('Export as PDF Document', style: text.titleSmall),
                      subtitle: const Text(
                          'A polished A4 table with health status and highlights.'),
                      onTap: () async {
                        final messenger = ScaffoldMessenger.of(this.context);
                        Navigator.pop(context);
                        try {
                          await PdfReportHelper.generateAndShareBudgetReport(
                            budgets: budgets,
                            spendings: spendings,
                            categories: categories,
                            monthStr: monthStr,
                            currency: ref.read(authProvider).profile?.preferredCurrency ?? 'USD',
                          );
                        } catch (e, stack) {
                          AppLogger.e('Budget PDF export failed', error: e, stackTrace: stack, tag: 'TrackTab');
                          messenger.showSnackBar(const SnackBar(
                              content: Text('Failed to export PDF. Please try again.'),
                              backgroundColor: AppColors.expenseDark));
                        }
                      },
                    ),
                    const Divider(height: 1, indent: 72),
                    ListTile(
                      leading: const IconTile(Icons.grid_on),
                      title: Text('Export as CSV Spreadsheet', style: text.titleSmall),
                      subtitle: const Text(
                          'A plain CSV file compatible with Excel or Google Sheets.'),
                      onTap: () async {
                        final messenger = ScaffoldMessenger.of(this.context);
                        Navigator.pop(context);
                        try {
                          await PdfReportHelper.generateAndShareBudgetCsv(
                            budgets: budgets,
                            spendings: spendings,
                            categories: categories,
                            monthStr: monthStr,
                            currency: ref.read(authProvider).profile?.preferredCurrency ?? 'USD',
                          );
                        } catch (e, stack) {
                          AppLogger.e('Budget CSV export failed', error: e, stackTrace: stack, tag: 'TrackTab');
                          messenger.showSnackBar(const SnackBar(
                              content: Text('Failed to export CSV. Please try again.'),
                              backgroundColor: AppColors.expenseDark));
                        }
                      },
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final budgetsState = ref.watch(budgetsProvider);
    final categoriesState = ref.watch(categoriesProvider);
    final summary = ref.watch(monthlyBudgetSummaryProvider(null));

    final text = Theme.of(context).textTheme;
    final palette = AppPalette.of(context);
    final currency = ref.watch(
            authProvider.select((state) => state.profile?.preferredCurrency)) ??
        'INR';
    final currentMonth = DateTime.now().toIso8601String().substring(0, 7);

    if (budgetsState.showsSpinner ||
        (categoriesState.isLoading && categoriesState.categories.isEmpty)) {
      return const Center(child: CircularProgressIndicator());
    }

    if (budgetsState.errorMessage != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconTile(Icons.error_outline, color: palette.expense, size: 56),
            const SizedBox(height: 16),
            TextButton(
              onPressed: ref.read(budgetsProvider.notifier).loadBudgetsForCurrentMonth,
              child: const Text('Could not load budgets. Retry'),
            ),
          ],
        ),
      );
    }

    final budgets = budgetsState.budgets;
    final categories = categoriesState.categories;

    // Apply sorting
    final sortedBudgets = List.of(budgets);
    if (_sortBy == 'name') {
      sortedBudgets.sort((a, b) {
        final catA = categories.firstWhere((c) => c.id == a.categoryId,
            orElse: () => const Category(
                id: -99, name: '', icon: '', color: '', isDefault: false));
        final catB = categories.firstWhere((c) => c.id == b.categoryId,
            orElse: () => const Category(
                id: -99, name: '', icon: '', color: '', isDefault: false));
        return catA.name.toLowerCase().compareTo(catB.name.toLowerCase());
      });
    } else if (_sortBy == 'planned_desc') {
      sortedBudgets.sort((a, b) => b.limitAmount.compareTo(a.limitAmount));
    } else if (_sortBy == 'planned_asc') {
      sortedBudgets.sort((a, b) => a.limitAmount.compareTo(b.limitAmount));
    } else if (_sortBy == 'remaining_desc') {
      sortedBudgets.sort((a, b) {
        final spentA = budgetsState.categorySpendings[a.categoryId] ?? 0.0;
        final remainingA = a.limitAmount - spentA;
        final spentB = budgetsState.categorySpendings[b.categoryId] ?? 0.0;
        final remainingB = b.limitAmount - spentB;
        return remainingB.compareTo(remainingA);
      });
    } else if (_sortBy == 'remaining_asc') {
      sortedBudgets.sort((a, b) {
        final spentA = budgetsState.categorySpendings[a.categoryId] ?? 0.0;
        final remainingA = a.limitAmount - spentA;
        final spentB = budgetsState.categorySpendings[b.categoryId] ?? 0.0;
        final remainingB = b.limitAmount - spentB;
        return remainingA.compareTo(remainingB);
      });
    }

    final categoriesById = {
      for (final category in categories) category.id: category
    };
    return CustomScrollView(
      clipBehavior: Clip.none,
      slivers: [
        SliverToBoxAdapter(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Daily Spending Calendar with Rollover
              DailySpendingCalendar(
                lead: budgetsState.selectedMonth == currentMonth &&
                        summary.totalBudgetMinor > 0 &&
                        summary.today != null
                    ? FinancialValue(
                        FinancialMetric.today,
                        CurrencyFormatter.format(
                          // Capped as on the Money Map, by spending recorded for later this month.
                          summary.safeTodayMinor! / 100,
                          currency,
                          locale: currency == 'INR' ? 'en_IN' : null,
                        ),
                        style: text.displayMedium
                            ?.copyWith(color: summary.safeTodayMinor! < 0 ? palette.expense : null),
                      )
                    : null,
              ),

              // 2. Budget vs Actual Header
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 24, 4, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Budget vs Actual', style: text.titleMedium),
                          Text('${sortedBudgets.length} Budgets Active', style: text.bodySmall),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: Icon(Icons.share, color: palette.muted),
                      tooltip: 'Export Report',
                      onPressed: () => _showExportMenu(
                          context,
                          sortedBudgets,
                          budgetsState.categorySpendings,
                          categories,
                          budgetsState.selectedMonth),
                    ),
                    PopupMenuButton<String>(
                      icon: Icon(Icons.sort, color: palette.muted),
                      tooltip: 'Sort Budgets',
                      onSelected: (val) {
                        setState(() {
                          _sortBy = val;
                        });
                      },
                      itemBuilder: (context) => [
                        const PopupMenuItem(
                            value: 'remaining_asc',
                            child:
                                Text('Critical First (Remaining Low-High)')),
                        const PopupMenuItem(
                            value: 'remaining_desc',
                            child: Text('Remaining (High-Low)')),
                        const PopupMenuItem(
                            value: 'planned_desc',
                            child: Text('Planned (High-Low)')),
                        const PopupMenuItem(
                            value: 'planned_asc',
                            child: Text('Planned (Low-High)')),
                        const PopupMenuItem(
                            value: 'name', child: Text('Alphabetical (A-Z)')),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (sortedBudgets.isEmpty)
          const SliverToBoxAdapter(child: EmptyState('No category budgets planned yet.'))
        else
          SliverList.builder(
            itemCount: sortedBudgets.length,
            itemBuilder: (context, index) {
              final budget = sortedBudgets[index];
              final cat = categoriesById[budget.categoryId] ??
                  const Category(
                      id: -99,
                      name: 'Other',
                      icon: 'payments',
                      color: 'E53935',
                      isDefault: true);

              final actualSpent =
                  budgetsState.categorySpendings[budget.categoryId] ?? 0.0;
              final plannedLimit = budget.limitAmount;
              final remaining = plannedLimit - actualSpent;
              final percent = plannedLimit > 0
                  ? (actualSpent / plannedLimit).clamp(0.0, 1.0)
                  : 0.0;
              final isOver = remaining < 0;
              final largeText = MediaQuery.textScalerOf(context).scale(12) > 13;

              final categoryColor = Color(
                  int.tryParse('FF${cat.color}', radix: 16) ?? 0xFF1E88E5);

              return Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: GlassmorphismCard(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 0), // the info button brings the space below
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          IconTile(CategoryIconHelper.getIcon(cat.icon), color: categoryColor),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Wrap(
                              alignment: WrapAlignment.spaceBetween,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              spacing: 8,
                              children: [
                                Text(cat.name, style: text.titleSmall),
                                Text(
                                  isOver
                                      ? 'Over by ${CurrencyFormatter.format(-remaining, currency)}'
                                      : 'Remaining: ${CurrencyFormatter.format(remaining, currency)}',
                                  style: text.titleSmall
                                      ?.copyWith(color: isOver ? palette.expense : palette.income),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),

                      // Linear progress indicator
                      LinearProgressIndicator(
                        value: percent,
                        color: isOver ? palette.expense : null,
                        borderRadius: BorderRadius.circular(4),
                      ),

                      Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Padding(
                            padding: EdgeInsets.only(top: 8, bottom: largeText ? 0 : 8),
                            child: Text(
                              'Actual: ${CurrencyFormatter.format(actualSpent, currency)}',
                              style: text.bodySmall?.copyWith(color: isOver ? palette.expense : palette.ink),
                            ),
                          ),
                          Row(
                            // Large text puts it on a line of its own, with its amount at the edge.
                            mainAxisSize: largeText ? MainAxisSize.max : MainAxisSize.min,
                            children: [
                              Flexible(
                                fit: largeText ? FlexFit.tight : FlexFit.loose,
                                child: const FinancialLabel(FinancialMetric.category),
                              ),
                              Text(
                                CurrencyFormatter.format(plannedLimit, currency),
                                style: text.bodySmall?.copyWith(color: palette.ink),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        const SliverToBoxAdapter(child: SizedBox(height: 16)),
      ],
    );
  }
}
