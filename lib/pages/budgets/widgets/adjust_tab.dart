import '../../../core/utils/currency_formatter.dart';
import 'package:flutter/material.dart';
import 'financial_info.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../providers/budgets_provider.dart';
import '../../../providers/categories_provider.dart';
import '../../../providers/money_intelligence_provider.dart';
import '../../../theme/app_theme.dart';
import '../../../widgets/common/glassmorphism_card.dart';
import '../../../widgets/common/icon_tile.dart';
import '../../../widgets/common/menu_text.dart';
import '../../../widgets/common/page_hero.dart';
import '../../../core/analytics/models/financial_insight.dart';
import '../../../models/category.dart';

class AdjustTab extends ConsumerStatefulWidget {
  const AdjustTab({super.key});

  @override
  ConsumerState<AdjustTab> createState() => _AdjustTabState();
}

class _AdjustTabState extends ConsumerState<AdjustTab> {
  int? _sourceCategoryId;
  int? _destCategoryId;
  final _amountController = TextEditingController();
  final _purchaseController = TextEditingController();

  @override
  void dispose() {
    _amountController.dispose();
    _purchaseController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final budgetsState = ref.watch(budgetsProvider);
    final categoriesState = ref.watch(categoriesProvider);
    final intelState = ref.watch(moneyIntelligenceProvider);

    final text = Theme.of(context).textTheme;
    final palette = AppPalette.of(context);

    if (budgetsState.showsSpinner ||
        (categoriesState.isLoading && categoriesState.categories.isEmpty)) {
      return const Center(child: CircularProgressIndicator());
    }

    final activeBudgets = budgetsState.budgets;
    final categories = categoriesState.categories;

    return SingleChildScrollView(
      clipBehavior: Clip.none,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 1. Move Budget / Shifting Section
          PageHero(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 24), // the info button brings 8 of its own
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                FinancialLabel(FinancialMetric.category,
                    label: 'Reallocate category budgets', style: text.headlineMedium),
                Text(
                  'Shifting money from one category to another helps you manage unexpected expenses.',
                  style: text.bodyMedium?.copyWith(color: palette.muted),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                GlassmorphismCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Source Dropdown
                      DropdownButtonFormField<int>(
                        isExpanded: true,
                        value: _sourceCategoryId,
                        style: text.dropdown,
                        decoration: const InputDecoration(labelText: 'From Category'),
                        items: activeBudgets.map((b) {
                          final cat = categories.firstWhere((c) => c.id == b.categoryId,
                              orElse: () => const Category(id: -99, name: 'Unknown', icon: '', color: '', isDefault: false));
                          return DropdownMenuItem<int>(
                            value: b.categoryId,
                            child: MenuText('${cat.name} (Max: ${CurrencyFormatter.symbol}${b.limitAmount.toStringAsFixed(0)})'),
                          );
                        }).toList(),
                        onChanged: (val) => setState(() => _sourceCategoryId = val),
                      ),
                      const SizedBox(height: 16),

                      // Destination Dropdown
                      DropdownButtonFormField<int>(
                        isExpanded: true,
                        value: _destCategoryId,
                        style: text.dropdown,
                        decoration: const InputDecoration(labelText: 'To Category'),
                        items: activeBudgets.map((b) {
                          final cat = categories.firstWhere((c) => c.id == b.categoryId,
                              orElse: () => const Category(id: -99, name: 'Unknown', icon: '', color: '', isDefault: false));
                          return DropdownMenuItem<int>(
                            value: b.categoryId,
                            child: MenuText(cat.name),
                          );
                        }).toList(),
                        onChanged: (val) => setState(() => _destCategoryId = val),
                      ),
                      const SizedBox(height: 16),

                      // Amount textfield
                      TextField(
                        controller: _amountController,
                        // The confirm button is enabled by this text.
                        onChanged: (_) => setState(() {}),
                        keyboardType: TextInputType.number,
                        decoration: InputDecoration(
                          labelText: 'Reallocation Amount',
                          prefixText: '${CurrencyFormatter.symbol} ',
                        ),
                      ),
                      const SizedBox(height: 16),

                      ElevatedButton(
                        onPressed: _sourceCategoryId != null && _destCategoryId != null && _amountController.text.isNotEmpty
                            ? () async {
                                final double reallocAmt = double.tryParse(_amountController.text) ?? 0.0;
                                if (reallocAmt <= 0) return;

                                final messenger = ScaffoldMessenger.of(context);
                                final error = await ref.read(budgetsProvider.notifier).transferBudget(
                                    _sourceCategoryId!, _destCategoryId!, (reallocAmt * 100).round());
                                if (error == null) _amountController.clear();
                                messenger.showSnackBar(SnackBar(
                                  content: Text(error ?? 'Budget reallocated successfully!'),
                                  backgroundColor: error == null ? null : AppColors.expenseDark,
                                ));
                              }
                            : null,
                        child: const Text('Confirm Shift'),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 24),

                // 2. Can I Buy This Simulator Section
                Text('Can I Buy This? (Advisor Simulator)', style: text.titleMedium),
                const SizedBox(height: 8),
                GlassmorphismCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      TextField(
                        controller: _purchaseController,
                        keyboardType: TextInputType.number,
                        decoration: InputDecoration(
                          // Whole at large text too, where the label is wider than the field.
                          label: const FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text('Enter Simulated Purchase Amount'),
                          ),
                          prefixText: '${CurrencyFormatter.symbol} ',
                        ),
                      ),
                      const SizedBox(height: 16),
                      OutlinedButton(
                        onPressed: () {
                          final val = double.tryParse(_purchaseController.text) ?? 0.0;
                          ref.read(moneyIntelligenceProvider.notifier).runSimulatedPurchase(val);
                        },
                        child: const Text('Evaluate Purchase'),
                      ),
                      if (intelState.currentReport != null && intelState.simulatedPurchaseAmount > 0) ...[
                        const Divider(height: 32),
                        Text(
                          intelState.currentReport!.purchase.isApproved ? '✔ PURCHASE APPROVED' : '⚠ PURCHASE NOT RECOMMENDED',
                          style: text.titleMedium?.copyWith(
                            color: intelState.currentReport!.purchase.isApproved ? palette.income : palette.expense,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          intelState.currentReport!.purchase.explanation,
                          style: text.bodyMedium?.copyWith(color: palette.muted),
                        ),
                        const SizedBox(height: 16),
                        Row(
                          children: [
                            Expanded(
                              child: Text('Remaining Runway Fund:',
                                  style: text.labelLarge?.copyWith(color: palette.muted)),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              '${CurrencyFormatter.symbol}${intelState.currentReport!.purchase.postPurchaseEmergencyFund.toStringAsFixed(0)}',
                              style: text.titleSmall,
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),

                // 3. AI Suggestions / Recommendations
                if (intelState.currentReport != null && intelState.currentReport!.insights.isNotEmpty) ...[
                  const SizedBox(height: 24),
                  Text('AI Insights & Suggestions', style: text.titleMedium),
                  const SizedBox(height: 8),
                  GlassmorphismCard(
                    padding: EdgeInsets.zero,
                    child: ListView.separated(
                      shrinkWrap: true,
                      padding: EdgeInsets.zero,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: intelState.currentReport!.insights.length,
                      separatorBuilder: (context, index) => const Divider(height: 1, indent: 72),
                      itemBuilder: (context, index) {
                        final insight = intelState.currentReport!.insights[index];
                        return ListTile(
                          leading: IconTile(
                            insight.type == 'alert' ? Icons.warning_amber : Icons.lightbulb_outline,
                            color: insight.priority == 'high' ? palette.expense : null,
                          ),
                          title: Text(insight.title, style: text.titleSmall),
                          subtitle: Text(insight.description),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: () => _showExplainabilityDialog(context, insight),
                        );
                      },
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  void _showExplainabilityDialog(BuildContext context, FinancialInsight insight) {
    final text = Theme.of(context).textTheme;
    final palette = AppPalette.of(context);
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Row(
          children: [
            IconTile(
              insight.type == 'alert' ? Icons.error_outline : Icons.lightbulb_outline,
              color: insight.priority == 'high' ? palette.expense : null,
            ),
            const SizedBox(width: 12),
            Expanded(child: Text(insight.title)),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('WHY?', style: text.labelMedium),
            const SizedBox(height: 4),
            Text(insight.description),
            const SizedBox(height: 16),
            Text('BASED ON WHAT DATA?', style: text.labelMedium),
            const SizedBox(height: 4),
            Text(
              'Monthly financial snapshot analysis with a confidence score of ${(insight.confidence * 100).toStringAsFixed(0)}%.',
            ),
            const SizedBox(height: 16),
            Text('WHAT HAPPENS IF I FOLLOW?', style: text.labelMedium),
            const SizedBox(height: 4),
            Text(insight.action, style: text.titleSmall),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Dismiss'),
          ),
        ],
      ),
    );
  }
}
