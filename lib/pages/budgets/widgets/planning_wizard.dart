import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'budget_guide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../providers/planning_state_provider.dart';
import '../../../theme/app_theme.dart';
import '../../../widgets/common/glassmorphism_card.dart';
import '../../../widgets/common/notice.dart';
import '../../../widgets/common/page_hero.dart';
import '../../../widgets/common/toast_notification.dart';
import '../../../core/utils/currency_formatter.dart';
import '../../../providers/categories_provider.dart';

class PlanningWizard extends ConsumerStatefulWidget {
  final VoidCallback onCompleted;
  final VoidCallback onCancel;
  const PlanningWizard({super.key, required this.onCompleted, required this.onCancel});

  @override
  ConsumerState<PlanningWizard> createState() => _PlanningWizardState();
}

class _PlanningWizardState extends ConsumerState<PlanningWizard> {
  final _salaryController = TextEditingController();
  final _otherIncomeController = TextEditingController();
  final Map<String, TextEditingController> _categoryControllers = {};
  
  final _needsAmountController = TextEditingController();
  final _wantsAmountController = TextEditingController();
  final _savingsAmountController = TextEditingController();
  final _investmentsAmountController = TextEditingController();
  final _emergencyAmountController = TextEditingController();

  final _needsAmountFocus = FocusNode();
  final _wantsAmountFocus = FocusNode();
  final _savingsAmountFocus = FocusNode();
  final _investmentsAmountFocus = FocusNode();
  final _emergencyAmountFocus = FocusNode();

  final Map<String, List<String>> _groupCategories = {};
  final Set<String> _deletedCategories = {};

  void _initializeCategories() {
    // Rebuilt on every build, so categories that load late still appear (#57).
    final state = ref.read(planningStateProvider);
    final dbCategories = ref.watch(categoriesProvider).selectableCategories;

    final Set<String> allNeeds = {};
    final Set<String> allWants = {};
    final Set<String> allSavings = {};
    final Set<String> allInvestments = {};

    // 1. Add categories from DB (Categories module)
    for (var cat in dbCategories) {
      if (!isPlannableCategory(cat)) continue;
      // A rename chosen here shows at once; the category changes on save (#33).
      final name = state.pendingRenames[cat.id] ?? cat.name;
      if (_deletedCategories.contains(name.toLowerCase())) continue;
      final group = state.customCategoryGroups[name] ?? _classifyCategory(name);
      if (group == 'Needs') allNeeds.add(name);
      if (group == 'Wants') allWants.add(name);
      if (group == 'Savings') allSavings.add(name);
      if (group == 'Investments') allInvestments.add(name);
    }

    // 2. Add categories from state.categoryBudgets (active/historical planning budgets)
    for (var catName in state.categoryBudgets.keys) {
      final group = state.customCategoryGroups[catName] ?? _classifyCategory(catName);
      if (group == 'Needs') allNeeds.add(catName);
      if (group == 'Wants') allWants.add(catName);
      if (group == 'Savings') allSavings.add(catName);
      if (group == 'Investments') allInvestments.add(catName);
    }

    _groupCategories['Needs'] = allNeeds.toList();
    _groupCategories['Wants'] = allWants.toList();
    _groupCategories['Savings'] = allSavings.toList();
    _groupCategories['Investments'] = allInvestments.toList();
  }

  String _classifyCategory(String categoryName) {
    final name = categoryName.toLowerCase();
    if (name.contains('rent') || name.contains('bill') || name.contains('utility') || name.contains('utilities') || name.contains('electricity') || name.contains('internet') || name.contains('water') || name.contains('insurance')) {
      return 'Needs';
    }
    if (name.contains('food') || name.contains('shopping') || name.contains('entertainment') || name.contains('dining') || name.contains('movie') || name.contains('travel')) {
      return 'Wants';
    }
    if (name.contains('saving') || name.contains('emergency')) {
      return 'Savings';
    }
    if (name.contains('invest') || name.contains('stock') || name.contains('mutual')) {
      return 'Investments';
    }
    return 'Wants';
  }

  @override
  void initState() {
    super.initState();
    final state = ref.read(planningStateProvider);
    _salaryController.text = state.salary > 0 ? state.salary.toStringAsFixed(0) : '';
    _otherIncomeController.text = state.otherIncome > 0 ? state.otherIncome.toStringAsFixed(0) : '';
  }

  @override
  void dispose() {
    _salaryController.dispose();
    _otherIncomeController.dispose();
    for (var c in _categoryControllers.values) {
      c.dispose();
    }
    _needsAmountController.dispose();
    _wantsAmountController.dispose();
    _savingsAmountController.dispose();
    _investmentsAmountController.dispose();
    _emergencyAmountController.dispose();

    _needsAmountFocus.dispose();
    _wantsAmountFocus.dispose();
    _savingsAmountFocus.dispose();
    _investmentsAmountFocus.dispose();
    _emergencyAmountFocus.dispose();

    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _initializeCategories();
    final state = ref.watch(planningStateProvider);
    final notifier = ref.read(planningStateProvider.notifier);

    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        flexibleSpace: const GlassBar(),
        title: const FittedBox(fit: BoxFit.scaleDown, child: Text('Monthly Planning Session')),
        actions: [
          IconButton(
            onPressed: () => showBudgetGuide(context),
            tooltip: 'Budget Guide',
            icon: const Icon(Icons.help_outline),
          ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(12),
          child: _buildStepIndicator(state.currentStep),
        ),
        leading: state.currentStep > 0
            ? IconButton(tooltip: 'Back', 
                icon: const Icon(Icons.arrow_back),
                onPressed: () => notifier.setStep(state.currentStep - 1),
              )
            : IconButton(
                icon: const Icon(Icons.close),
                tooltip: 'Cancel planning',
                onPressed: widget.onCancel,
              ),
      ),
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: SingleChildScrollView(
                clipBehavior: Clip.none,
                child: _buildStepContent(state, notifier),
              ),
            ),
            _buildNavigationButtons(state, notifier),
          ],
        ),
      ),
    );
  }

  Widget _buildStepIndicator(int currentStep) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Row(
        spacing: 4,
        children: List.generate(5, (index) {
          final isActive = index <= currentStep;
          return Expanded(
            child: Container(
              height: 4,
              decoration: BoxDecoration(
                color: isActive ? AppColors.gold : AppPalette.of(context).line,
                borderRadius: BorderRadius.circular(4),
              ),
            ),
          );
        }),
      ),
    );
  }

  /// A step: its headline and sentence in the hero, with the step's own [result] under them, then its [controls].
  Widget _buildStep(String headline, String sentence, {Widget? result, required List<Widget> controls}) {
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PageHero(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(headline, style: text.headlineMedium),
              const SizedBox(height: 4),
              Text(sentence, style: text.bodyMedium?.copyWith(color: AppPalette.of(context).muted)),
              if (result != null) ...[const SizedBox(height: 24), result],
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: controls),
        ),
      ],
    );
  }

  Widget _buildStepContent(PlanningState state, PlanningStateNotifier notifier) {
    switch (state.currentStep) {
      case 0:
        return _buildIncomeStep();
      case 1:
        return _buildStrategyStep(state, notifier);
      case 2:
        return _buildSlidersStep(state, notifier);
      case 3:
        return _buildCategoryStep(state, notifier);
      case 4:
        return _buildSummaryStep(state, notifier);
      default:
        return const SizedBox.shrink();
    }
  }

  Widget _buildIncomeStep() {
    return _buildStep(
      'Let\'s Plan Your Income',
      'Enter your expected cash inflows for this month.',
      controls: [
        GlassmorphismCard(
          child: Column(
            children: [
              _buildIncomeField(
                'Monthly Salary / Primary Income',
                _salaryController,
                (amt) => ref.read(planningStateProvider.notifier).updateSalary(amt),
              ),
              const SizedBox(height: 16),
              _buildIncomeField(
                'Other Income (Side hustle, dividends, etc.)',
                _otherIncomeController,
                (amt) => ref.read(planningStateProvider.notifier).updateOtherIncome(amt),
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// The label stands above the field, where a long one can wrap; a screen reader still reads both as one.
  Widget _buildIncomeField(String label, TextEditingController controller, ValueChanged<double> onChanged) {
    final text = Theme.of(context).textTheme;
    return MergeSemantics(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: text.labelMedium),
          const SizedBox(height: 4),
          TextField(
            controller: controller,
            keyboardType: TextInputType.number,
            style: text.titleLarge,
            decoration: InputDecoration(
              prefixText: '${CurrencyFormatter.symbol} ',
              floatingLabelBehavior: FloatingLabelBehavior.always, // shows the sign while the field is empty too
            ),
            onChanged: (val) => onChanged(double.tryParse(val) ?? 0.0),
          ),
        ],
      ),
    );
  }

  Widget _buildStrategyStep(PlanningState state, PlanningStateNotifier notifier) {
    return _buildStep(
      'Choose Budget Strategy',
      'Select a template or framework to automatically allocate your funds.',
      controls: [
        _buildStrategyCard(
          title: '50/30/20 Strategy',
          desc: 'Recommended. 50% Needs, 30% Wants, 20% Savings.',
          strategy: '50/30/20',
          selectedStrategy: state.strategy,
          notifier: notifier,
        ),
        _buildStrategyCard(
          title: 'Zero-Based Budget',
          desc: 'Every single rupee is assigned a specific job: 60% Needs, 20% Wants, 10% Savings, 10% Investments.',
          strategy: 'zero_based',
          selectedStrategy: state.strategy,
          notifier: notifier,
        ),
        _buildStrategyCard(
          title: 'Envelope System',
          desc: 'Tangible division: 45% Needs, 25% Wants, 15% Savings, 10% Investments, 5% Emergency.',
          strategy: 'envelope',
          selectedStrategy: state.strategy,
          notifier: notifier,
        ),
        _buildStrategyCard(
          title: 'Custom Allocation',
          desc: 'Control all sliders manually to fit your unique style.',
          strategy: 'custom',
          selectedStrategy: state.strategy,
          notifier: notifier,
        ),
      ],
    );
  }

  Widget _buildStrategyCard({
    required String title,
    required String desc,
    required String strategy,
    required String selectedStrategy,
    required PlanningStateNotifier notifier,
  }) {
    final isSelected = strategy == selectedStrategy;
    final text = Theme.of(context).textTheme;
    final palette = AppPalette.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: GlassmorphismCard(
        padding: EdgeInsets.zero,
        borderColor: isSelected ? AppColors.gold : null,
        child: InkWell(
          onTap: () => notifier.selectStrategy(strategy),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Icon(
                  isSelected ? Icons.check_circle : Icons.radio_button_off,
                  color: isSelected ? palette.gold : palette.muted,
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: text.titleSmall),
                      const SizedBox(height: 4),
                      Text(desc, style: text.bodySmall),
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

  Widget _buildSlidersStep(PlanningState state, PlanningStateNotifier notifier) {
    final totalPercent = state.needsPct + state.wantsPct + state.savingsPct + state.investmentsPct + state.emergencyPct;
    final totalIncome = state.salary + state.otherIncome;
    final palette = AppPalette.of(context);

    return _buildStep(
      'Refine Allocations',
      'Drag the sliders or enter exact amounts to adjust your core budget splits.',
      result: Text(
        'Total Allocated: ${totalPercent % 1 == 0 ? totalPercent.toStringAsFixed(0) : totalPercent.toStringAsFixed(2)}% / 100%',
        style: Theme.of(context).textTheme.titleMedium?.copyWith(
              color: state.splitIsComplete ? palette.income : palette.expense,
            ),
      ),
      controls: [
        GlassmorphismCard(
          padding: const EdgeInsets.fromLTRB(0, 16, 0, 4), // the sliders bring space of their own
          child: Column(
            children: [
              _buildDraggableSlider(
                label: 'Needs (Essentials)',
                val: state.needsPct,
                totalIncome: totalIncome,
                controller: _needsAmountController,
                focusNode: _needsAmountFocus,
                onChanged: (newVal) => notifier.updatePercentages(needs: newVal),
              ),
              _buildDraggableSlider(
                label: 'Wants (Lifestyle)',
                val: state.wantsPct,
                totalIncome: totalIncome,
                controller: _wantsAmountController,
                focusNode: _wantsAmountFocus,
                onChanged: (newVal) => notifier.updatePercentages(wants: newVal),
              ),
              _buildDraggableSlider(
                label: 'Savings',
                val: state.savingsPct,
                totalIncome: totalIncome,
                controller: _savingsAmountController,
                focusNode: _savingsAmountFocus,
                onChanged: (newVal) => notifier.updatePercentages(savings: newVal),
              ),
              _buildDraggableSlider(
                label: 'Investments',
                val: state.investmentsPct,
                totalIncome: totalIncome,
                controller: _investmentsAmountController,
                focusNode: _investmentsAmountFocus,
                onChanged: (newVal) => notifier.updatePercentages(investments: newVal),
              ),
              _buildDraggableSlider(
                label: 'Emergency Fund',
                val: state.emergencyPct,
                totalIncome: totalIncome,
                controller: _emergencyAmountController,
                focusNode: _emergencyAmountFocus,
                onChanged: (newVal) => notifier.updatePercentages(emergency: newVal),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildDraggableSlider({
    required String label,
    required double val,
    required double totalIncome,
    required TextEditingController controller,
    required FocusNode focusNode,
    required ValueChanged<double> onChanged,
  }) {
    final amt = (val / 100.0) * totalIncome;
    
    // Sync controller with value if not focused
    if (!focusNode.hasFocus) {
      controller.text = amt > 0 ? amt.toStringAsFixed(0) : '';
    }

    final percentageText = val % 1 == 0 ? val.toStringAsFixed(0) : val.toStringAsFixed(1);

    final text = Theme.of(context).textTheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label, style: text.labelMedium),
                    const SizedBox(height: 4),
                    Text('$percentageText%  ', style: text.titleMedium),
                  ],
                ),
              ),
              SizedBox(
                width: 128,
                child: TextField(
                  controller: controller,
                  focusNode: focusNode,
                  keyboardType: TextInputType.number,
                  textAlign: TextAlign.end,
                  decoration: InputDecoration(
                    prefixText: '${CurrencyFormatter.symbol} ',
                    floatingLabelBehavior: FloatingLabelBehavior.always,
                    isDense: true,
                    contentPadding: const EdgeInsets.all(12),
                  ),
                  onChanged: (text) {
                    final enteredAmt = double.tryParse(text) ?? 0.0;
                    if (totalIncome > 0) {
                      // Kept exact: rounding each share to hundredths made amounts that add up to the income fail the 100% check (#30).
                      onChanged(((enteredAmt / totalIncome) * 100.0).clamp(0.0, 100.0));
                    }
                  },
                ),
              ),
            ],
          ),
        ),
        Slider(
          value: val,
          min: 0,
          max: 100,
          onChanged: (newVal) {
            final roundedPct = (newVal * 10).round() / 10.0;
            onChanged(roundedPct);
            final newAmt = (roundedPct / 100.0) * totalIncome;
            controller.text = newAmt.toStringAsFixed(0);
          },
        ),
      ],
    );
  }

  Widget _buildCategoryStep(PlanningState state, PlanningStateNotifier notifier) {
    final totalIncome = state.salary + state.otherIncome;

    final double needsLimit = (state.needsPct / 100) * totalIncome;
    final double wantsLimit = (state.wantsPct / 100) * totalIncome;
    final double savingsLimit = (state.savingsPct / 100) * totalIncome;
    final double investmentsLimit = (state.investmentsPct / 100) * totalIncome;

    return _buildStep(
      'Category Details',
      'Estimate planned limits for specific expenses.',
      controls: [
        if (state.needsPct > 0)
          _buildCategoryGroupInput(
            'Essentials (Needs cap: ${CurrencyFormatter.format(needsLimit, CurrencyFormatter.displayCurrency)})',
            'Needs',
            _groupCategories['Needs'] ?? [],
            state,
            notifier,
          ),
        
        if (state.wantsPct > 0)
          _buildCategoryGroupInput(
            'Lifestyle (Wants cap: ${CurrencyFormatter.format(wantsLimit, CurrencyFormatter.displayCurrency)})',
            'Wants',
            _groupCategories['Wants'] ?? [],
            state,
            notifier,
          ),

        if (state.savingsPct > 0)
          _buildCategoryGroupInput(
            'Savings (Savings cap: ${CurrencyFormatter.format(savingsLimit, CurrencyFormatter.displayCurrency)})',
            'Savings',
            _groupCategories['Savings'] ?? [],
            state,
            notifier,
          ),

        if (state.investmentsPct > 0)
          _buildCategoryGroupInput(
            'Investments (Investments cap: ${CurrencyFormatter.format(investmentsLimit, CurrencyFormatter.displayCurrency)})',
            'Investments',
            _groupCategories['Investments'] ?? [],
            state,
            notifier,
          ),
      ],
    );
  }

  Widget _buildCategoryGroupInput(
    String groupTitle,
    String groupKey,
    List<String> items,
    PlanningState state,
    PlanningStateNotifier notifier,
  ) {
    return DragTarget<String>(
      onWillAcceptWithDetails: (details) => !items.contains(details.data),
      onAcceptWithDetails: (details) {
        final data = details.data;
        String? sourceGroup;
        for (var entry in _groupCategories.entries) {
          if (entry.value.contains(data)) {
            sourceGroup = entry.key;
            break;
          }
        }
        if (sourceGroup != null) {
          setState(() {
            _groupCategories[sourceGroup!]!.remove(data);
            _groupCategories[groupKey]!.add(data);
          });
          notifier.setCustomCategoryGroup(data, groupKey);
          ToastNotification.show(context, 'Moved "$data" to $groupKey');
        }
      },
      builder: (context, candidateData, rejectedData) {
        final isHovering = candidateData.isNotEmpty;
        final text = Theme.of(context).textTheme;
        final onGold = Theme.of(context).colorScheme.onPrimary;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(groupTitle, style: text.titleMedium),
            const SizedBox(height: 8),
            AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              foregroundDecoration: BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: isHovering ? AppColors.gold : Colors.transparent,
                  width: 2.0,
                ),
              ),
              child: GlassmorphismCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (items.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 24),
                        child: Text(
                          'Drag categories here',
                          textAlign: TextAlign.center,
                          style: text.bodyMedium?.copyWith(color: AppPalette.of(context).muted),
                        ),
                      )
                    else
                      ...items.map((item) {
                        if (!_categoryControllers.containsKey(item)) {
                          final initialVal = state.categoryBudgets[item];
                          _categoryControllers[item] = TextEditingController(
                            text: initialVal != null && initialVal > 0 ? initialVal.toStringAsFixed(0) : '',
                          );
                        }
                        return LongPressDraggable<String>(
                          data: item,
                          feedback: Material(
                            color: Colors.transparent,
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                              decoration: BoxDecoration(
                                color: AppColors.gold,
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.drag_indicator, color: onGold, size: 16),
                                  const SizedBox(width: 8),
                                  Text(item, style: text.titleSmall?.copyWith(color: onGold)),
                                ],
                              ),
                            ),
                          ),
                          childWhenDragging: Opacity(
                            opacity: 0.3,
                            child: _buildCategoryRow(item, groupKey, state, notifier),
                          ),
                          child: _buildCategoryRow(item, groupKey, state, notifier),
                        );
                      }),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: () => _showAddCategoryDialog(context, groupKey, state, notifier),
                      icon: const Icon(Icons.add, size: 20),
                      label: Text('Add Category to $groupKey'),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 24),
          ],
        );
      },
    );
  }

  Widget _buildCategoryRow(
    String item,
    String groupKey,
    PlanningState state,
    PlanningStateNotifier notifier,
  ) {
    final text = Theme.of(context).textTheme;
    final palette = AppPalette.of(context);
    final name = [
      Icon(Icons.drag_indicator, size: 20, color: palette.muted),
      const SizedBox(width: 4),
      Expanded(child: Text(item, style: text.titleSmall, maxLines: 2, overflow: TextOverflow.ellipsis)),
    ];
    final actions = [
      IconButton(
        icon: const Icon(Icons.edit, size: 20),
        color: palette.muted,
        tooltip: 'Rename',
        onPressed: () => _showRenameCategoryDialog(context, item, groupKey, state, notifier),
      ),
      IconButton(
        icon: const Icon(Icons.delete_outline, size: 20),
        color: palette.muted,
        tooltip: 'Delete',
        onPressed: () => _showDeleteCategoryDialog(context, item, groupKey, state, notifier),
      ),
    ];
    final limit = TextField(
      controller: _categoryControllers[item],
      keyboardType: TextInputType.number,
      decoration: InputDecoration(
        prefixText: '${CurrencyFormatter.symbol} ',
        floatingLabelBehavior: FloatingLabelBehavior.always,
        isDense: true,
        contentPadding: const EdgeInsets.all(12),
      ),
      onChanged: (val) {
        final valDouble = double.tryParse(val) ?? 0.0;
        notifier.updateCategoryBudget(item, valDouble);
      },
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: LayoutBuilder(
        // On a narrow screen or with large text the name stands above its limit, as in the Plan tab.
        builder: (context, constraints) =>
            constraints.maxWidth - 232 < MediaQuery.textScalerOf(context).scale(96)
                ? Column(
                    children: [
                      Row(children: name),
                      const SizedBox(height: 4),
                      Row(children: [Expanded(child: limit), ...actions]),
                      const SizedBox(height: 8),
                    ],
                  )
                : Row(children: [...name, ...actions, SizedBox(width: 112, child: limit)]),
      ),
    );
  }

  void _showRenameCategoryDialog(
    BuildContext context,
    String oldName,
    String groupKey,
    PlanningState state,
    PlanningStateNotifier notifier,
  ) {
    final textController = TextEditingController(text: oldName);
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
                if (newName.isEmpty || newName == oldName) {
                  Navigator.pop(context);
                  return;
                }

                // Staged: the category is renamed when the plan is saved (#33).
                final taken = {
                  ...ref
                      .read(categoriesProvider)
                      .categories
                      .where((c) => c.name.toLowerCase() != oldName.toLowerCase())
                      .map((c) => c.name.toLowerCase()),
                  ...state.categoryBudgets.keys
                      .where((name) => name != oldName)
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

                // Rename locally in _groupCategories list
                setState(() {
                  final list = _groupCategories[groupKey];
                  if (list != null) {
                    final index = list.indexOf(oldName);
                    if (index != -1) {
                      list[index] = newName;
                    }
                  }
                });

                // Rename in notifier and update controller
                notifier.renameCategoryBudget(oldName, newName);
                final controller = _categoryControllers.remove(oldName);
                if (controller != null) {
                  _categoryControllers[newName] = controller;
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

  void _showDeleteCategoryDialog(
    BuildContext context,
    String catName,
    String groupKey,
    PlanningState state,
    PlanningStateNotifier notifier,
  ) {
    showDialog<void>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Remove from Budget'),
          content: Text('Are you sure you want to remove "$catName" from your budget plan? This will clear its budget limit for this month, but will NOT delete the category or affect your transactions.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: AppColors.expenseDark, foregroundColor: Colors.white),
              onPressed: () {
                // 1. Remove locally
                setState(() {
                  _groupCategories[groupKey]?.remove(catName);
                  _deletedCategories.add(catName.toLowerCase());
                });

                // 2. Remove budget mapping and controller
                notifier.removeCategoryBudget(catName);
                final controller = _categoryControllers.remove(catName);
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

  void _showAddCategoryDialog(
    BuildContext context,
    String groupKey,
    PlanningState state,
    PlanningStateNotifier notifier,
  ) {
    final nameController = TextEditingController();
    showDialog<void>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: Text('Add Category to $groupKey'),
          content: TextField(
            controller: nameController,
            decoration: const InputDecoration(labelText: 'Category Name'),
            autofocus: true,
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

                final taken = {
                  ...ref.read(categoriesProvider).categories.map((c) => c.name.toLowerCase()),
                  ...ref.read(planningStateProvider).categoryBudgets.keys.map((n) => n.toLowerCase()),
                }.difference(_deletedCategories); // one removed here can be added back
                if (taken.contains(name.toLowerCase())) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('A category called "$name" already exists.'), backgroundColor: AppColors.expenseDark),
                  );
                  return;
                }

                // The category itself is created when the plan is saved (#57).
                // 2. Add locally
                setState(() {
                  _groupCategories[groupKey]?.add(name);
                  _deletedCategories.remove(name.toLowerCase());
                });

                // 3. Update notifier budget state & controllers
                notifier.updateCategoryBudget(name, 0.0);
                notifier.setCustomCategoryGroup(name, groupKey);
                _categoryControllers[name] = TextEditingController(text: '');

                if (mounted) {
                  Navigator.pop(context);
                }
              },
              child: const Text('Add'),
            ),
          ],
        );
      },
    );
  }

  Widget _buildSummaryStep(PlanningState state, PlanningStateNotifier notifier) {
    final totalIncome = state.salary + state.otherIncome;
    final totalPlannedCategories = state.categoryBudgets.values.fold(0.0, (sum, val) => sum + val);
    final leftOver = totalIncome - totalPlannedCategories;

    final text = Theme.of(context).textTheme;
    final palette = AppPalette.of(context);

    return _buildStep(
      'Confirm Money Plan',
      'Review your allocations before saving.',
      result: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Unallocated Leftover', style: text.labelMedium),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              CurrencyFormatter.format(leftOver, CurrencyFormatter.displayCurrency),
              style: text.displaySmall?.copyWith(color: leftOver >= 0 ? null : palette.expense),
            ),
          ),
        ],
      ),
      controls: [
        GlassmorphismCard(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Column(
            children: [
              _buildSummaryRow('Estimated Income', totalIncome),
              const Divider(height: 16),
              _buildSummaryRow('Needs Allocation', (state.needsPct / 100) * totalIncome),
              _buildSummaryRow('Wants Allocation', (state.wantsPct / 100) * totalIncome),
              _buildSummaryRow('Savings Allocation', (state.savingsPct / 100) * totalIncome),
              _buildSummaryRow('Investments Allocation', (state.investmentsPct / 100) * totalIncome),
              _buildSummaryRow('Emergency Fund', (state.emergencyPct / 100) * totalIncome),
            ],
          ),
        ),
        if (state.saveError != null) ...[
          const SizedBox(height: 16),
          Notice(icon: Icons.error_outline, color: palette.expense, child: Text(state.saveError!)),
        ],
        if (leftOver > 0) ...[
          const SizedBox(height: 16),
          Notice(
            icon: Icons.lightbulb_outline,
            child: Text(
              'AI Suggestion: You still have ${CurrencyFormatter.symbol}${leftOver.toStringAsFixed(0)} left over. '
              'Would you like to allocate it to your Emergency Fund or Mutual Investments?',
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildSummaryRow(String label, double value) {
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8.0),
      child: Row(
        children: [
          Expanded(child: Text(label, style: text.labelLarge?.copyWith(color: AppPalette.of(context).muted))),
          const SizedBox(width: 8),
          Text(CurrencyFormatter.format(value, CurrencyFormatter.displayCurrency), style: text.titleSmall),
        ],
      ),
    );
  }

  Widget _buildNavigationButtons(PlanningState state, PlanningStateNotifier notifier) {
    final totalIncome = state.salary + state.otherIncome;

    bool canProceed = !state.isSaving;
    if (state.currentStep == 0 && totalIncome <= 0.0) {
      canProceed = false;
    } else if (state.currentStep == 2 && !state.splitIsComplete) {
      canProceed = false;
    }

    final isLastStep = state.currentStep == 4;
    final palette = AppPalette.of(context);

    // A bar of glass: the page passes under it, as under the app bar.
    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
        child: Container(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          decoration: BoxDecoration(
            color: palette.canvas.withValues(alpha: 0.72),
            border: Border(top: BorderSide(color: palette.line)),
          ),
          child: Row(
            children: [
              if (state.currentStep > 0)
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => notifier.setStep(state.currentStep - 1),
                    child: const Text('Back'),
                  ),
                ),
              if (state.currentStep > 0) const SizedBox(width: 8),
              Expanded(
                flex: 2,
                child: ElevatedButton(
                  onPressed: canProceed
                      ? () async {
                          if (isLastStep) {
                            final messenger = ScaffoldMessenger.of(context);
                            if (await notifier.commitPlanToDatabase()) {
                              widget.onCompleted();
                            } else {
                              messenger.showSnackBar(const SnackBar(
                                content: Text('The plan could not be saved. Nothing was changed; your entries are still here.'),
                                backgroundColor: AppColors.expenseDark,
                              ));
                            }
                          } else {
                            notifier.setStep(state.currentStep + 1);
                          }
                        }
                      : null,
                  style: ElevatedButton.styleFrom(padding: const EdgeInsets.all(12)),
                  child: Text(isLastStep ? 'Save and Create Plan' : 'Continue'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
