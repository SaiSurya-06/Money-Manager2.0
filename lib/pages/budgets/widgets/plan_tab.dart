import 'package:flutter/material.dart';
import 'budget_guide.dart';
import 'financial_info.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../providers/planning_state_provider.dart';
import '../../../widgets/common/glassmorphism_card.dart';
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

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final textColor = isDark ? Colors.white : Colors.black87;
    
    final totalIncome = state.salary + state.otherIncome;
    final totalPct = state.needsPct + state.wantsPct + state.savingsPct + state.investmentsPct + state.emergencyPct;

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 1. Total Income Summary Card
          GlassmorphismCard(
            child: Padding(
              padding: const EdgeInsets.all(20.0),
              child: Column(
                children: [
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const FinancialLabel(FinancialMetric.plannedIncome),
                          const SizedBox(height: 4),
                           Text(
                            CurrencyFormatter.format(totalIncome, CurrencyFormatter.displayCurrency),
                            style: TextStyle(fontSize: 26, fontWeight: FontWeight.bold, color: textColor),
                          ),
                        ],
                      ),
                      TextButton.icon(
                        icon: const Icon(Icons.edit, size: 16),
                        label: const Text('Reset Plan'),
                        onPressed: () => _confirmReset(context, state, notifier),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 20),

          // 2. Core Splits Sliders
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              onPressed: () => showBudgetGuide(context),
              icon: const Icon(Icons.menu_book_outlined),
              label: const Text('Budget Guide'),
            ),
          ),
          Text('Core Splits', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: textColor)),
          const SizedBox(height: 4),
          Text(
            'Sum: ${totalPct % 1 == 0 ? totalPct.toStringAsFixed(0) : totalPct.toStringAsFixed(2)}% (Must be 100% to save changes)',
            style: TextStyle(fontSize: 13, color: state.splitIsComplete ? Colors.green : Colors.redAccent),
          ),
          const SizedBox(height: 12),
          
          GlassmorphismCard(
            child: Padding(
              padding: const EdgeInsets.all(16.0),
              child: Column(
                children: [
                  _buildSliderRow('Needs', state.needsPct, Colors.blueAccent, (val) => notifier.updatePercentages(needs: val)),
                  _buildSliderRow('Wants', state.wantsPct, Colors.amber, (val) => notifier.updatePercentages(wants: val)),
                  _buildSliderRow('Savings', state.savingsPct, Colors.green, (val) => notifier.updatePercentages(savings: val)),
                  _buildSliderRow('Investments', state.investmentsPct, Colors.purple, (val) => notifier.updatePercentages(investments: val)),
                  _buildSliderRow('Emergency', state.emergencyPct, Colors.cyan, (val) => notifier.updatePercentages(emergency: val)),
                ],
              ),
            ),
          ),
          const SizedBox(height: 24),

          // 3. Category Budgets Inputs
          FinancialLabel(FinancialMetric.category, label: 'Category limits', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: textColor)),
          const SizedBox(height: 12),
          
          _buildCategoryInputsSection(state, notifier),
          
          const SizedBox(height: 24),

          if (state.saveError != null) ...[
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.error_outline, color: Colors.redAccent, size: 18),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(state.saveError!,
                      style: const TextStyle(color: Colors.redAccent, fontSize: 13)),
                ),
              ],
            ),
            const SizedBox(height: 12),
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
                      backgroundColor: saved ? Colors.green : Colors.redAccent,
                    ));
                  }
                : null,
            icon: const Icon(Icons.save),
            label: const Text('Save Plan Changes'),
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.blueAccent,
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
          ),
          const SizedBox(height: 30),
        ],
      ),
    );
  }

  Widget _buildSliderRow(String label, double val, Color color, ValueChanged<double> onChanged) {
    return Column(
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(label, style: const TextStyle(fontWeight: FontWeight.bold)),
            Text('${val.toStringAsFixed(0)}%', style: TextStyle(color: color, fontWeight: FontWeight.bold)),
          ],
        ),
        Slider(
          value: val,
          min: 0,
          max: 100,
          divisions: 100,
          activeColor: color,
          onChanged: (newVal) => onChanged(newVal.roundToDouble()),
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

    return GlassmorphismCard(
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          children: [
            ...items.map((item) {
              if (!_controllers.containsKey(item.name)) {
                final val = state.categoryBudgets[item.name] ?? 0.0;
                _controllers[item.name] = TextEditingController(
                  text: val > 0 ? val.toStringAsFixed(0) : '',
                );
              }
              return Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Row(
                  children: [
                    Expanded(
                      flex: 2,
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              item.name,
                              style: const TextStyle(fontWeight: FontWeight.w500),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          IconButton(
                            icon: Icon(Icons.edit, size: 16, color: Colors.blueAccent.withValues(alpha: 0.8)),
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(),
                            tooltip: 'Rename Category',
                            onPressed: () => _showRenameCategoryDialog(context, item, state, notifier),
                          ),
                          const SizedBox(width: 10),
                          IconButton(
                            icon: Icon(Icons.delete_outline, size: 16, color: Colors.redAccent.withValues(alpha: 0.8)),
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(),
                            tooltip: 'Delete Category',
                            onPressed: () => _showDeleteCategoryDialog(context, item, state, notifier),
                          ),
                          const SizedBox(width: 8),
                        ],
                      ),
                    ),
                    Expanded(
                      child: TextField(
                        controller: _controllers[item.name],
                        keyboardType: TextInputType.number,
                        decoration: InputDecoration(
                          prefixText: '${CurrencyFormatter.symbol} ',
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(vertical: 8),
                        ),
                        onChanged: (val) {
                          final valDouble = double.tryParse(val) ?? 0.0;
                          notifier.updateCategoryBudget(item.name, valDouble);
                        },
                      ),
                    ),
                  ],
                ),
              );
            }),
            
            const Divider(height: 24),
            
            OutlinedButton.icon(
              onPressed: () => _showAddCategoryDialog(context, state, notifier),
              icon: const Icon(Icons.add, size: 16),
              label: const Text('Add Category'),
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.blueAccent,
                side: const BorderSide(color: Colors.blueAccent),
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
              ),
            ),
          ],
        ),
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
            style: ElevatedButton.styleFrom(backgroundColor: Colors.redAccent),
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
        backgroundColor: Colors.redAccent,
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
                    SnackBar(content: Text('A category called "$newName" already exists.'), backgroundColor: Colors.redAccent),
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
              style: ElevatedButton.styleFrom(backgroundColor: Colors.redAccent),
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
                    decoration: const InputDecoration(labelText: 'Group / Allocation'),
                    items: ['Needs', 'Wants', 'Savings', 'Investments']
                        .map((grp) => DropdownMenuItem(value: grp, child: Text(grp)))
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
                        SnackBar(content: Text('A category called "$name" already exists.'), backgroundColor: Colors.redAccent),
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
