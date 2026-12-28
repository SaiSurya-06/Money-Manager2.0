import 'package:flutter/material.dart';
import 'budget_guide.dart';
import 'financial_info.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../providers/planning_state_provider.dart';
import '../../../theme/app_theme.dart';
import '../../../widgets/common/glassmorphism_card.dart';
import '../../../widgets/common/menu_text.dart';
import '../../../widgets/common/notice.dart';
import '../../../widgets/common/page_hero.dart';
import '../../../core/utils/currency_formatter.dart';
import '../../../providers/categories_provider.dart';
import '../../../models/category.dart';

class PlanTab extends ConsumerStatefulWidget {
  const PlanTab({super.key});

  @override
  ConsumerState<PlanTab> createState() => _PlanTabState();
}

class _PlanTabState extends ConsumerState<PlanTab> {
  final Map<String, TextEditingController> _controllers = {};
  final Set<String> _deletedDefaultCategories = {};

  @override
  void dispose() {
    for (var c in _controllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(planningStateProvider);
    final notifier = ref.read(planningStateProvider.notifier);

    final text = Theme.of(context).textTheme;
    final palette = AppPalette.of(context);
    final totalIncome = state.salary + state.otherIncome;
    final totalPct = state.needsPct + state.wantsPct + state.savingsPct + state.investmentsPct + state.emergencyPct;

    return SingleChildScrollView(
      clipBehavior: Clip.none,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 1. Total Income
          PageHero(
            padding: const EdgeInsets.fromLTRB(4, 12, 4, 12), // the text buttons bring 12 of their own
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: FinancialValue(
                    FinancialMetric.plannedIncome,
                    CurrencyFormatter.format(totalIncome, CurrencyFormatter.displayCurrency),
                    style: text.displayMedium,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children: [
                    TextButton.icon(
                      icon: const Icon(Icons.edit, size: 16),
                      label: const Text('Reset Plan'),
                      onPressed: () => _confirmReset(context, state, notifier),
                    ),
                    TextButton.icon(
                      onPressed: () => showBudgetGuide(context),
                      icon: const Icon(Icons.menu_book_outlined, size: 16),
                      label: const Text('Budget Guide'),
                    ),
                  ],
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // 2. Core Splits Sliders
                Text('Core Splits', style: text.titleMedium),
                const SizedBox(height: 4),
                Text(
                  'Sum: ${totalPct % 1 == 0 ? totalPct.toStringAsFixed(0) : totalPct.toStringAsFixed(2)}% (Must be 100% to save changes)',
                  style: text.labelLarge?.copyWith(color: state.splitIsComplete ? palette.income : palette.expense),
                ),
                const SizedBox(height: 8),
                GlassmorphismCard(
                  padding: const EdgeInsets.fromLTRB(0, 16, 0, 4), // the sliders bring space of their own
                  child: Column(
                    children: [
                      _buildSliderRow('Needs', state.needsPct, (val) => notifier.updatePercentages(needs: val)),
                      _buildSliderRow('Wants', state.wantsPct, (val) => notifier.updatePercentages(wants: val)),
                      _buildSliderRow('Savings', state.savingsPct, (val) => notifier.updatePercentages(savings: val)),
                      _buildSliderRow(
                          'Investments', state.investmentsPct, (val) => notifier.updatePercentages(investments: val)),
                      _buildSliderRow(
                          'Emergency', state.emergencyPct, (val) => notifier.updatePercentages(emergency: val)),
                    ],
                  ),
                ),
                const SizedBox(height: 12), // 24 with the empty space around the info button

                // 3. Category Budgets Inputs
                FinancialLabel(FinancialMetric.category, label: 'Category limits', style: text.titleMedium),
                _buildCategoryInputsSection(state, notifier),
                const SizedBox(height: 24),

                if (state.saveError != null) ...[
                  Notice(icon: Icons.error_outline, color: palette.expense, child: Text(state.saveError!)),
                  const SizedBox(height: 16),
                ],
                ElevatedButton.icon(
                  onPressed: state.splitIsComplete && !state.isSaving
                      ? () async {
                          final messenger = ScaffoldMessenger.of(context);
                          final saved = await notifier.commitPlanToDatabase();
                          messenger.showSnackBar(SnackBar(
                            content: Text(saved
                                ? 'Plan saved successfully!'
                                : 'The plan could not be saved. Nothing was changed; your entries are still here.'),
                            backgroundColor: saved ? null : AppColors.expenseDark,
                          ));
                        }
                      : null,
                  icon: const Icon(Icons.save),
                  label: const Text('Save Plan Changes'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSliderRow(String label, double val, ValueChanged<double> onChanged) {
    final text = Theme.of(context).textTheme;
    return Stack(
      children: [
        Padding(
          padding: EdgeInsets.only(top: MediaQuery.textScalerOf(context).scale(20) - 12),
          child: Slider(
            value: val,
            min: 0,
            max: 100,
            divisions: 100,
            onChanged: (newVal) => onChanged(newVal.roundToDouble()),
          ),
        ),
        // Over the empty top of the slider's touch target, and it keeps its own touches: they must not move the slider.
        AbsorbPointer(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                Expanded(child: Text(label, style: text.titleSmall)),
                Text('${val.toStringAsFixed(0)}%', style: text.titleSmall),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildCategoryInputsSection(PlanningState state, PlanningStateNotifier notifier) {
    final defaultCategories = [
      'Rent', 'Utilities', 'Electricity', 'Internet', 'Insurance', // Needs
      'Food', 'Shopping', 'Entertainment', 'Dining', 'Travel',     // Wants
      'Emergency Savings', 'Vacation Fund',                        // Savings
      'Mutual Funds', 'Stocks',                                    // Investments
    ];

    final dbCategories = ref
        .watch(categoriesProvider)
        .selectableCategories
        .where(isPlannableCategory)
        .toList();
    // A rename staged here shows at once; the category itself changes on save (#33).
    String shownName(Category c) => state.pendingRenames[c.id] ?? c.name;
    // Stored and staged names both count, so a renamed category is not offered again under its old name.
    final dbCategoryNames = {
      for (final c in dbCategories) ...[shownName(c).toLowerCase(), c.name.toLowerCase()],
    };

    // Compile category representation list
    final List<_CategoryItem> items = [];

    // 1. Add the user's spending categories
    for (var cat in dbCategories) {
      items.add(_CategoryItem(
        id: cat.id,
        name: shownName(cat),
        isDefault: cat.isDefault,
        category: cat,
      ));
    }

    // 2. Add default categories if they aren't in the database categories list yet AND not locally deleted
    for (var defName in defaultCategories) {
      if (!dbCategoryNames.contains(defName.toLowerCase()) && !_deletedDefaultCategories.contains(defName.toLowerCase())) {
        items.add(_CategoryItem(
          id: null,
          name: defName,
          isDefault: true,
          category: null,
        ));
      }
    }

    // 3. Add any category from state.categoryBudgets not listed yet
    final listedNames = items.map((x) => x.name.toLowerCase()).toSet();
    for (var entry in state.categoryBudgets.entries) {
      final name = entry.key;
      if (!listedNames.contains(name.toLowerCase())) {
        items.add(_CategoryItem(
          id: null,
          name: name,
          isDefault: false,
          category: null,
        ));
      }
    }

    final text = Theme.of(context).textTheme;
    final palette = AppPalette.of(context);
    return GlassmorphismCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ...items.map((item) {
            if (!_controllers.containsKey(item.name)) {
              final val = state.categoryBudgets[item.name] ?? 0.0;
              _controllers[item.name] = TextEditingController(
                text: val > 0 ? val.toStringAsFixed(0) : '',
              );
            }
            final name = Text(item.name, style: text.titleSmall, maxLines: 2, overflow: TextOverflow.ellipsis);
            final actions = [
              IconButton(
                icon: const Icon(Icons.edit, size: 20),
                color: palette.muted,
                tooltip: 'Rename Category',
                onPressed: () => _showRenameCategoryDialog(context, item, state, notifier),
              ),
              IconButton(
                icon: const Icon(Icons.delete_outline, size: 20),
                color: palette.muted,
                tooltip: 'Delete Category',
                onPressed: () => _showDeleteCategoryDialog(context, item, state, notifier),
              ),
            ];
            final limit = TextField(
              controller: _controllers[item.name],
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                prefixText: '${CurrencyFormatter.symbol} ',
                floatingLabelBehavior: FloatingLabelBehavior.always, // shows the sign while the field is empty too
                isDense: true,
                contentPadding: const EdgeInsets.all(12),
              ),
              onChanged: (val) {
                final valDouble = double.tryParse(val) ?? 0.0;
                notifier.updateCategoryBudget(item.name, valDouble);
              },
            );
            return Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: LayoutBuilder(
                // On a narrow screen or with large text the name stands above its limit.
                builder: (context, constraints) =>
                    constraints.maxWidth - 208 < MediaQuery.textScalerOf(context).scale(96)
                        ? Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              name,
                              const SizedBox(height: 4),
                              Row(children: [Expanded(child: limit), ...actions]),
                              const SizedBox(height: 8),
                            ],
                          )
                        : Row(children: [Expanded(child: name), ...actions, SizedBox(width: 112, child: limit)]),
              ),
            );
          }),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: () => _showAddCategoryDialog(context, state, notifier),
            icon: const Icon(Icons.add, size: 20),
            label: const Text('Add Category'),
          ),
        ],
      ),
    );
  }

  Future<void> _confirmReset(
      BuildContext context, PlanningState state, PlanningStateNotifier notifier) async {
    final messenger = ScaffoldMessenger.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Reset this month\'s plan?'),
        content: const Text(
            'This removes the plan and every category budget for this month so you can start again. Your transactions and categories are not changed.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.expenseDark, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Reset Plan'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    if (!await notifier.resetPlanForMonth()) {
      messenger.showSnackBar(const SnackBar(
        content: Text('The plan could not be reset. Nothing was changed.'),
        backgroundColor: AppColors.expenseDark,
      ));
    }
  }

  void _showRenameCategoryDialog(BuildContext context, _CategoryItem item, PlanningState state, PlanningStateNotifier notifier) {
    final textController = TextEditingController(text: item.name);
    showDialog<void>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Rename Category'),
          content: TextField(
            controller: textController,
            decoration: const InputDecoration(labelText: 'New Name'),
            autofocus: true,
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: () async {
                final newName = textController.text.trim();
                if (newName.isEmpty || newName == item.name) {
                  Navigator.pop(context);
                  return;
                }

                final taken = {
                  ...ref
                      .read(categoriesProvider)
                      .categories
                      .where((c) => c.id != item.id)
                      .map((c) => c.name.toLowerCase()),
                  ...state.categoryBudgets.keys
                      .where((name) => name != item.name)
                      .map((name) => name.toLowerCase()),
                };
                if (taken.contains(newName.toLowerCase())) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                        content: Text('A category called "$newName" already exists.'),
                        backgroundColor: AppColors.expenseDark),
                  );
                  return;
                }

                // Staged: the category is renamed when the plan is saved (#33).
                notifier.renameCategoryBudget(item.name, newName);
                final controller = _controllers.remove(item.name);
                if (controller != null) {
                  _controllers[newName] = controller;
                }

                if (mounted && context.mounted) {
                  Navigator.pop(context);
                }
              },
              child: const Text('Rename'),
            ),
          ],
        );
      },
    );
  }

  void _showDeleteCategoryDialog(BuildContext context, _CategoryItem item, PlanningState state, PlanningStateNotifier notifier) {
    showDialog<void>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Remove from Budget'),
          content: Text('Are you sure you want to remove "${item.name}" from your budget? This will clear its budget limit for this month, but will NOT delete the category or affect your transactions.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: AppColors.expenseDark, foregroundColor: Colors.white),
              onPressed: () {
                // If it's a default category not saved in DB yet, track it locally so we ignore it
                if (item.id == null) {
                  setState(() {
                    _deletedDefaultCategories.add(item.name.toLowerCase());
                  });
                }

                // Remove budget mapping & controller
                notifier.removeCategoryBudget(item.name);
                final controller = _controllers.remove(item.name);
                controller?.dispose();

                if (mounted) {
                  Navigator.pop(context);
                }
              },
              child: const Text('Remove'),
            ),
          ],
        );
      },
    );
  }

  void _showAddCategoryDialog(BuildContext context, PlanningState state, PlanningStateNotifier notifier) {
    final nameController = TextEditingController();
    String selectedGroup = 'Wants'; // Default group classification

    showDialog<void>(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              scrollable: true,
              title: const Text('Add Category'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: nameController,
                    decoration: const InputDecoration(labelText: 'Category Name'),
                    autofocus: true,
                  ),
                  const SizedBox(height: 16),
                  DropdownButtonFormField<String>(
                    isExpanded: true,
                    value: selectedGroup,
                    style: Theme.of(context).textTheme.dropdown,
                    decoration: const InputDecoration(labelText: 'Group / Allocation'),
                    items: ['Needs', 'Wants', 'Savings', 'Investments']
                        .map((grp) => DropdownMenuItem(value: grp, child: MenuText(grp)))
                        .toList(),
                    onChanged: (val) {
                      if (val != null) {
                        setDialogState(() {
                          selectedGroup = val;
                        });
                      }
                    },
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Cancel'),
                ),
                ElevatedButton(
                  onPressed: () async {
                    final name = nameController.text.trim();
                    if (name.isEmpty) {
                      Navigator.pop(context);
                      return;
                    }

                    final exists = {
                      ...ref.read(categoriesProvider).categories.map((c) => c.name.toLowerCase()),
                      ...state.categoryBudgets.keys.map((n) => n.toLowerCase()),
                    }.contains(name.toLowerCase());
                    if (exists) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                            content: Text('A category called "$name" already exists.'),
                            backgroundColor: AppColors.expenseDark),
                      );
                      return;
                    }

                    // Staged: the category is created when the plan is saved (#33).
                    notifier.updateCategoryBudget(name, 0.0);
                    notifier.setCustomCategoryGroup(name, selectedGroup);
                    _controllers[name] = TextEditingController(text: '');

                    // Ensure if we had previously marked it deleted, we restore it
                    setState(() {
                      _deletedDefaultCategories.remove(name.toLowerCase());
                    });

                    if (mounted && context.mounted) {
                      Navigator.pop(context);
                    }
                  },
                  child: const Text('Add'),
                ),
              ],
            );
          },
        );
      },
    );
  }
}

class _CategoryItem {
  final int? id;
  final String name;
  final bool isDefault;
  final Category? category;

  _CategoryItem({
    required this.id,
    required this.name,
    required this.isDefault,
    required this.category,
  });
}
