import 'package:flutter/material.dart';
import '../../core/finance/input_rules.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../providers/savings_goals_provider.dart';
import '../../providers/accounts_provider.dart';
import '../../providers/auth_provider.dart';
import '../../providers/analytics_provider.dart';
import '../../providers/budgets_provider.dart';
import '../../providers/categories_provider.dart';
import '../../models/savings_goal.dart';
import '../../models/account.dart';
import '../../core/analytics/financial_engine.dart';
import '../../core/analytics/ai_analyst.dart';
import '../../widgets/common/glassmorphism_card.dart';
import '../../widgets/common/toast_notification.dart';
import '../../widgets/common/owned_entries_sheet.dart';
import '../../core/utils/money.dart';
import '../../core/utils/currency_formatter.dart';
import '../../theme/app_theme.dart';

class SavingsGoalsPage extends ConsumerStatefulWidget {
  const SavingsGoalsPage({super.key});

  @override
  ConsumerState<SavingsGoalsPage> createState() => _SavingsGoalsPageState();
}

class _SavingsGoalsPageState extends ConsumerState<SavingsGoalsPage> {
  void _openAddGoalSheet([SavingsGoal? goal]) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => GoalFormSheet(goal: goal),
    );
  }

  void _showContributeDialog(SavingsGoal goal, String currency) => _showMoveDialog(goal, currency, withdraw: false);

  void _showWithdrawDialog(SavingsGoal goal, String currency) => _showMoveDialog(goal, currency, withdraw: true);

  void _showMoveDialog(SavingsGoal goal, String currency, {required bool withdraw}) {
    if (ref.read(accountsProvider).activeAccounts.isEmpty) {
      ToastNotification.show(
          context,
          withdraw
              ? 'Please create a destination account first.'
              : 'Please create a funding account first.',
          isError: true);
      return;
    }
    showDialog<void>(
      context: context,
      builder: (context) => GoalMoveDialog(goal: goal, currency: currency, withdraw: withdraw),
    );
  }

  void _showHistory(SavingsGoal goal, String currency) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (context) => OwnedEntriesSheet(
        title: 'Entries for ${goal.name}',
        currency: currency,
        undoQuestion: 'Undo this entry? The account and the goal go back to what they were.',
        load: () => ref.read(savingsGoalsProvider.notifier).entriesFor(goal.id!),
        undo: (id) async {
          final notifier = ref.read(savingsGoalsProvider.notifier);
          final ok = await notifier.reverseEntry(id);
          return ok ? null : (ref.read(savingsGoalsProvider).errorMessage ?? 'The entry could not be undone.');
        },
      ),
    );
  }

  IconData _getGoalIcon(String name) {
    switch (name) {
      case 'flight':
        return Icons.flight;
      case 'directions_car':
        return Icons.directions_car;
      case 'home':
        return Icons.home;
      case 'school':
        return Icons.school;
      case 'celebration':
        return Icons.celebration;
      default:
        return Icons.savings;
    }
  }

  @override
  Widget build(BuildContext context) {
    final goalsState = ref.watch(savingsGoalsProvider);
    final authState = ref.watch(authProvider);
    final analyticsState = ref.watch(analyticsProvider);
    final currency = authState.profile?.preferredCurrency ?? 'USD';
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Savings Goals'),
        actions: [
          IconButton(tooltip: 'Add', 
            onPressed: () => _openAddGoalSheet(),
            icon: const Icon(Icons.add_circle_outline),
          ),
        ],
      ),
      body: goalsState.isLoading
          ? const Center(child: CircularProgressIndicator(color: AppColors.expense))
          : goalsState.goals.isEmpty
              ? Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.savings_outlined, size: 64, color: Colors.grey.withValues(alpha: 0.5)),
                      const SizedBox(height: 16),
                      const Text(
                        'No savings goals set yet.',
                        style: TextStyle(color: Colors.grey, fontSize: 14),
                      ),
                      const SizedBox(height: 16),
                      ElevatedButton.icon(
                        onPressed: () => _openAddGoalSheet(),
                        icon: const Icon(Icons.add),
                        label: const Text('Create Savings Goal'),
                      ),
                    ],
                  ),
                )
              : GridView.builder(
                  padding: const EdgeInsets.all(16.0),
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 2,
                    crossAxisSpacing: 12,
                    mainAxisSpacing: 12,
                    // A fixed ratio cut the card off at large text sizes; the height follows the text scale instead.
                    mainAxisExtent: 280 * MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 2.0),
                  ),
                  itemCount: goalsState.goals.length,
                  itemBuilder: (context, index) {
                    final goal = goalsState.goals[index];
                    final progress = goal.targetAmount > 0 
                        ? (goal.currentAmount / goal.targetAmount).clamp(0.0, 1.0)
                        : 0.0;
                    
                    final hex = '0xFF${goal.color.replaceAll("#", "")}';
                    final goalColor = Color(int.tryParse(hex) ?? 0xFF4CAF50);

                    final proj = analyticsState.aiGoalProjections.firstWhere(
                      (p) => p.goalId == goal.id,
                      orElse: () => AiGoalProjection(
                        goalId: goal.id,
                        goalName: goal.name,
                        targetAmount: goal.targetAmount,
                        currentAmount: goal.currentAmount,
                        monthsRemaining: 0.0,
                        status: 'On Track',
                        probability: 100.0,
                      ),
                    );
                    final probabilityStr = proj.probability >= 0 ? '${proj.probability.toStringAsFixed(0)}%' : 'N/A';

                    return GestureDetector(
                      onTap: () => _openAddGoalSheet(goal),
                      child: GlassmorphismCard(
                        padding: const EdgeInsets.all(14.0),
                        color: isDark ? goalColor.withValues(alpha: 0.08) : goalColor.withValues(alpha: 0.04),
                        borderColor: goalColor.withValues(alpha: 0.15),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Container(
                                  padding: const EdgeInsets.all(6),
                                  decoration: BoxDecoration(
                                    color: goalColor.withValues(alpha: 0.15),
                                    shape: BoxShape.circle,
                                  ),
                                  child: Icon(_getGoalIcon(goal.icon), color: goalColor, size: 18),
                                ),
                                Flexible(child: Text(
                                  goal.currentAmount > goal.targetAmount && goal.targetAmount > 0
                                      ? '${(goal.currentAmount / goal.targetAmount * 100).toStringAsFixed(0)}% (+${CurrencyFormatter.format(goal.currentAmount - goal.targetAmount, currency)})'
                                      : '${(progress * 100).toStringAsFixed(0)}%',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: goalColor),
                                )),
                              ],
                            ),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  goal.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  '${CurrencyFormatter.format(goal.currentAmount, currency)} of ${CurrencyFormatter.format(goal.targetAmount, currency)}',
                                  style: const TextStyle(fontSize: 10, color: Colors.grey),
                                ),
                                const SizedBox(height: 8),
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(3),
                                  child: LinearProgressIndicator(
                                    value: progress,
                                    minHeight: 4,
                                    backgroundColor: isDark ? Colors.white.withValues(alpha: 0.08) : Colors.black.withValues(alpha: 0.04),
                                    valueColor: AlwaysStoppedAnimation<Color>(goalColor),
                                  ),
                                ),
                              ],
                            ),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                // The three buttons (48 dp touch targets) are wider than half the card, so they get their own line.
                                Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Builder(
                                      builder: (context) {
                                        if (goal.targetDate == null) {
                                          return const Text(
                                            'No Limit',
                                            style: TextStyle(fontSize: 10, color: Colors.grey),
                                          );
                                        }
                                        final now = DateTime.now();
                                        final due = goal.targetDate!;
                                        // Whole days, so a goal due today is not overdue yet.
                                        final diff = DateTime.utc(due.year, due.month, due.day)
                                            .difference(DateTime.utc(now.year, now.month, now.day));
                                        String countdownText = '';
                                        if (goal.targetAmount > 0 && goal.currentAmount >= goal.targetAmount) {
                                          countdownText = 'Reached';
                                        } else if (diff.isNegative) {
                                          countdownText = 'Overdue';
                                        } else {
                                          final days = diff.inDays;
                                          if (days > 30) {
                                            final months = (days / 30).round();
                                            countdownText = '$months mo left';
                                          } else {
                                            countdownText = '$days days left';
                                          }
                                        }
                                        return Text(
                                          '${DateFormat('MM/yy').format(goal.targetDate!)} ($countdownText)',
                                          style: const TextStyle(fontSize: 10, color: Colors.grey),
                                        );
                                      }
                                    ),
                                    const SizedBox(height: 2),
                                    Tooltip(
                                      message: 'AI projections assume historical consistency and may vary with sudden spending shifts.',
                                      triggerMode: TooltipTriggerMode.tap,
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Flexible(child: Text(
                                            'Prob: $probabilityStr',
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 10, 
                                              color: proj.probability > 75 
                                                  ? Colors.green 
                                                  : (proj.probability > 40 ? Colors.orange : Colors.red), 
                                              fontWeight: FontWeight.bold,
                                              ),
                                          )),
                                          const SizedBox(width: 2),
                                          Icon(
                                            Icons.info_outline,
                                            size: 9,
                                            color: isDark ? Colors.white38 : Colors.black38,
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                                Align(alignment: Alignment.centerRight, child: Wrap(
                                  children: [
                                    IconButton(tooltip: 'History',
                                      constraints: const BoxConstraints(),
                                      padding: EdgeInsets.zero,
                                      onPressed: () => _showHistory(goal, currency),
                                      icon: const Icon(Icons.history, size: 16),
                                    ),
                                    IconButton(tooltip: 'Remove', 
                                      constraints: const BoxConstraints(),
                                      padding: EdgeInsets.zero,
                                      style: IconButton.styleFrom(
                                        backgroundColor: AppColors.expense.withValues(alpha: 0.12),
                                        foregroundColor: AppColors.expense,
                                      ),
                                      onPressed: () => _showWithdrawDialog(goal, currency),
                                      icon: const Icon(Icons.remove, size: 14),
                                    ),
                                    IconButton(tooltip: 'Add', 
                                      constraints: const BoxConstraints(),
                                      padding: EdgeInsets.zero,
                                      style: IconButton.styleFrom(
                                        backgroundColor: goalColor.withValues(alpha: 0.15),
                                        foregroundColor: goalColor,
                                      ),
                                      onPressed: () => _showContributeDialog(goal, currency),
                                      icon: const Icon(Icons.add, size: 14),
                                    ),
                                  ],
                                )),
                              ],
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
    );
  }
}

/// Shows what would change and applies it only after the owner agrees (audit #62).
/// [changes] are new limits in paise by category id; [before] are the current limits.
@visibleForTesting
Future<void> confirmAndApplyReductions(
  BuildContext context, {
  required Map<int, int> changes,
  required Map<int?, String> names,
  required Map<int, double> before,
  required String currency,
  required Future<bool> Function(Map<int, int> newLimitsMinor) apply,
}) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: const Text('Reduce these budgets?'),
      content: Text(changes.entries.map((e) =>
          '${names[e.key]}: ${CurrencyFormatter.format(before[e.key]!, currency)} to ${CurrencyFormatter.format(e.value / 100, currency)}').join('\n')),
      actions: [
        TextButton(onPressed: () => Navigator.pop(dialog, false), child: const Text('Cancel')),
        TextButton(onPressed: () => Navigator.pop(dialog, true), child: const Text('Apply')),
      ],
    ),
  );
  if (confirmed != true) return;
  final saved = await apply(changes);
  if (!context.mounted) return;
  ToastNotification.show(context,
      saved ? '${changes.length} budget${changes.length == 1 ? '' : 's'} reduced.'
            : 'The budgets could not be saved. Nothing was changed.',
      isError: !saved);
}

class GoalFormSheet extends ConsumerStatefulWidget {
  final SavingsGoal? goal;
  const GoalFormSheet({super.key, this.goal});

  @override
  ConsumerState<GoalFormSheet> createState() => _GoalFormSheetState();
}

class _GoalFormSheetState extends ConsumerState<GoalFormSheet> {
  final _formKey = GlobalKey<FormState>();
  late TextEditingController _nameController;
  late TextEditingController _targetAmountController;
  late String _selectedIcon;
  late String _selectedColor;
  DateTime? _selectedDate;
  int _monthsToReduce = 1;
  bool _saving = false;

  final List<Map<String, String>> _icons = [
    {'name': 'Savings', 'key': 'savings'},
    {'name': 'Travel', 'key': 'flight'},
    {'name': 'Car', 'key': 'directions_car'},
    {'name': 'Home', 'key': 'home'},
    {'name': 'Education', 'key': 'school'},
    {'name': 'Party', 'key': 'celebration'},
  ];

  final List<Map<String, String>> _colors = [
    {'name': 'Teal', 'hex': '#00ACC1'},
    {'name': 'Orange', 'hex': '#FB8C00'},
    {'name': 'Purple', 'hex': '#8E24AA'},
    {'name': 'Blue', 'hex': '#1E88E5'},
    {'name': 'Green', 'hex': '#4CAF50'},
    {'name': 'Pink', 'hex': '#E91E63'},
  ];

  @override
  void initState() {
    super.initState();
    final g = widget.goal;
    _nameController = TextEditingController(text: g?.name ?? '');
    _targetAmountController = TextEditingController(text: g?.targetAmount.toString() ?? '');
    _selectedIcon = g?.icon ?? 'savings';
    _selectedColor = g?.color ?? '#00ACC1';
    _selectedDate = g?.targetDate;
  }

  @override
  void dispose() {
    _nameController.dispose();
    _targetAmountController.dispose();
    super.dispose();
  }

  Future<void> _selectDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate ?? DateTime.now().add(const Duration(days: 90)),
      firstDate: InputRules.dateLimits(_selectedDate).first,
      lastDate: InputRules.dateLimits(_selectedDate).last,
      builder: (context, child) {
        return Theme(
          data: Theme.of(context).copyWith(
            colorScheme: const ColorScheme.dark(
              primary: AppColors.expense,
              onPrimary: Colors.white,
            ),
          ),
          child: child!,
        );
      },
    );
    if (picked != null && mounted) {
      setState(() => _selectedDate = picked);
    }
  }

  Future<void> _save() async {
    if (_saving || !_formKey.currentState!.validate()) return;
    setState(() => _saving = true);

    final name = _nameController.text.trim();
    final target = double.tryParse(_targetAmountController.text) ?? 0.0;

    bool success;
    if (widget.goal == null) {
      success = await ref.read(savingsGoalsProvider.notifier).addGoal(
            name: name,
            targetAmount: target,
            targetDate: _selectedDate,
            color: _selectedColor,
            icon: _selectedIcon,
          );
    } else {
      final updated = widget.goal!.copyWith(
        name: name,
        targetAmount: target,
        targetDate: _selectedDate, // null clears the date
        color: _selectedColor,
        icon: _selectedIcon,
      );
      success = await ref.read(savingsGoalsProvider.notifier).updateGoal(updated);
    }

    if (!mounted) return;
    setState(() => _saving = false);
    if (success) {
      ToastNotification.show(context, widget.goal == null ? 'Savings goal created.' : 'Savings goal saved.');
      Navigator.pop(context);
    } else {
      ToastNotification.show(context, ref.read(savingsGoalsProvider).errorMessage ?? 'The goal could not be saved.', isError: true);
    }
  }

  Future<void> _delete() async {
    if (_saving) return;
    final goal = widget.goal!;
    final held = goal.currentAmountMinorUnits;
    final currency = ref.read(authProvider).profile?.preferredCurrency ?? 'USD';
    final accounts = ref.read(accountsProvider).activeAccounts;
    if (held > 0 && accounts.isEmpty) {
      ToastNotification.show(context, 'Create an account to receive the saved money first.', isError: true);
      return;
    }
    int? refundTo = accounts.isEmpty ? null : accounts.first.id;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          backgroundColor: Theme.of(context).brightness == Brightness.dark ? AppColors.dialogDark : Colors.white,
          title: const Text('Delete Savings Goal', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (held > 0) ...[
                Text('This goal holds ${CurrencyFormatter.format(goal.currentAmount, currency)}. '
                    'It will be returned to the account you choose, so your net worth does not change.'),
                const SizedBox(height: 12),
                DropdownButtonFormField<int>(
                  value: refundTo,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Return the money to'),
                  items: [
                    for (final a in accounts)
                      DropdownMenuItem(value: a.id, child: Text(a.name, overflow: TextOverflow.ellipsis)),
                  ],
                  onChanged: (v) => setDialogState(() => refundTo = v),
                ),
              ] else
                const Text('Are you sure you want to delete this savings goal?'),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.expense,
                foregroundColor: Colors.white,
              ),
              onPressed: held > 0 && refundTo == null ? null : () => Navigator.pop(context, true),
              child: const Text('Delete'),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _saving = true);
    final success = await ref
        .read(savingsGoalsProvider.notifier)
        .deleteGoal(goal.id!, returnToAccountId: held > 0 ? refundTo : null);
    if (!mounted) return;
    setState(() => _saving = false);
    if (success) {
      ToastNotification.show(context, 'Savings goal deleted.');
      Navigator.pop(context);
    } else {
      ToastNotification.show(context, ref.read(savingsGoalsProvider).errorMessage ?? 'The goal could not be deleted.', isError: true);
    }
  }

  IconData _getIconData(String key) {
    switch (key) {
      case 'flight':
        return Icons.flight;
      case 'directions_car':
        return Icons.directions_car;
      case 'home':
        return Icons.home;
      case 'school':
        return Icons.school;
      case 'celebration':
        return Icons.celebration;
      default:
        return Icons.savings;
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Container(
      decoration: BoxDecoration(
        color: isDark ? AppColors.insetDark : Colors.white,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
      ),
      padding: EdgeInsets.only(
        left: 24,
        right: 24,
        top: 24,
        bottom: MediaQuery.of(context).viewInsets.bottom + 24,
      ),
      child: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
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
                widget.goal == null ? 'New Savings Goal' : 'Edit Goal Details',
                style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 16),
              
              TextFormField(
                controller: _nameController,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(labelText: 'Goal Target (e.g. Vacation Fund)', prefixIcon: Icon(Icons.badge_outlined)),
                validator: (val) => val == null || val.trim().isEmpty ? 'Please enter a name' : null,
              ),
              const SizedBox(height: 12),

              TextFormField(
                controller: _targetAmountController,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(labelText: 'Target Amount', prefixIcon: Icon(Icons.flag_outlined)),
                validator: (val) => val == null || double.tryParse(val) == null || double.parse(val) <= 0 ? 'Enter valid target amount' : null,
              ),
              const SizedBox(height: 12),

              InkWell(
                onTap: _selectDate,
                child: InputDecorator(
                  decoration: InputDecoration(
                    labelText: 'Target Date (Optional)',
                    prefixIcon: const Icon(Icons.calendar_today),
                    suffixIcon: _selectedDate == null
                        ? null
                        : IconButton(
                            tooltip: 'Clear date',
                            icon: const Icon(Icons.clear),
                            onPressed: () => setState(() => _selectedDate = null),
                          ),
                  ),
                  child: Text(
                    _selectedDate != null 
                        ? DateFormat('MMMM dd, yyyy').format(_selectedDate!) 
                        : 'No Timeline / Forever', 
                    style: const TextStyle(fontSize: 14),
                  ),
                ),
              ),
              const SizedBox(height: 16),

              const Text('Tag Color', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
              const SizedBox(height: 8),
              SizedBox(
                height: 40,
                child: ListView.builder(
                  scrollDirection: Axis.horizontal,
                  itemCount: _colors.length,
                  itemBuilder: (context, index) {
                    final item = _colors[index];
                    final colorHex = '0xFF${item["hex"]!.replaceAll("#", "")}';
                    final color = Color(int.parse(colorHex));
                    final isSelected = _selectedColor == item['hex'];

                    return GestureDetector(
                      onTap: () => setState(() => _selectedColor = item['hex']!),
                      child: Container(
                        width: 34,
                        height: 34,
                        margin: const EdgeInsets.only(right: 12),
                        decoration: BoxDecoration(
                          color: color,
                          shape: BoxShape.circle,
                          border: isSelected ? Border.all(color: isDark ? Colors.white : Colors.black, width: 2.5) : null,
                        ),
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 16),

              const Text('Goal Icon', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
              const SizedBox(height: 8),
              SizedBox(
                height: 44,
                child: ListView.builder(
                  scrollDirection: Axis.horizontal,
                  itemCount: _icons.length,
                  itemBuilder: (context, index) {
                    final item = _icons[index];
                    final key = item['key']!;
                    final isSelected = _selectedIcon == key;

                    return GestureDetector(
                      onTap: () => setState(() => _selectedIcon = key),
                      child: Container(
                        width: 40,
                        height: 40,
                        margin: const EdgeInsets.only(right: 10),
                        decoration: BoxDecoration(
                          color: isSelected 
                              ? AppColors.expense.withValues(alpha: 0.15)
                              : (isDark ? Colors.white.withValues(alpha: 0.04) : Colors.black.withValues(alpha: 0.03)),
                          borderRadius: BorderRadius.circular(10),
                          border: isSelected ? Border.all(color: AppColors.expense, width: 1.5) : null,
                        ),
                        child: Icon(
                          _getIconData(key),
                          color: isSelected ? AppColors.expense : Colors.grey,
                          size: 18,
                        ),
                      ),
                    );
                  },
                ),
              ),
              if (widget.goal != null) ...[
                Builder(
                  builder: (context) {
                    final currency = ref.watch(authProvider).profile?.preferredCurrency ?? 'USD';
                    final analyticsState = ref.watch(analyticsProvider);
                    final budgetsState = ref.watch(budgetsProvider);
                    final categoriesState = ref.watch(categoriesProvider);

                    // The months the goal cards read, not the running month and the months
                    // before the first record as savings of zero (AN-04), and this goal's
                    // share of them when other goals are open, as on its card.
                    final averageSavingsVelocity = goalShareOfSavings(
                        goalSavingsVelocity(analyticsState.completedHistory, analyticsState.monthlyData),
                        ref.watch(savingsGoalsProvider).goals);

                    final optResult = FinancialEngine.optimizeGoalSavings(
                      targetAmount: widget.goal!.targetAmount,
                      currentAmount: widget.goal!.currentAmount,
                      currentSavingsRate: averageSavingsVelocity,
                      budgets: budgetsState.budgets,
                      categories: categoriesState.categories,
                      categoryMonthlySpends: budgetsState.categorySpendings,
                      monthsToReduce: _monthsToReduce,
                      currencyCode: currency,
                    );

                    if (averageSavingsVelocity <= 10.0) return const SizedBox.shrink();

                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const SizedBox(height: 20),
                        const Divider(),
                        const SizedBox(height: 12),
                        const Text(
                          'Goal Trajectory Optimizer',
                          style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: AppColors.expense),
                        ),
                        const SizedBox(height: 6),
                        const Text(
                          'Adjust your category budgets to reach your goal earlier.',
                          style: TextStyle(fontSize: 11, color: Colors.grey),
                        ),
                        const SizedBox(height: 12),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text('Reach goal earlier by:', style: TextStyle(fontSize: 13)),
                            DropdownButton<int>(
                              value: _monthsToReduce,
                              dropdownColor: isDark ? AppColors.insetDark : Colors.white,
                              items: [1, 2, 3, 6, 12].map((m) => DropdownMenuItem(
                                value: m,
                                child: Text('$m month${m > 1 ? "s" : ""}'),
                              )).toList(),
                              onChanged: (val) {
                                if (val != null) {
                                  setState(() => _monthsToReduce = val);
                                }
                              },
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: isDark ? Colors.white.withValues(alpha: 0.04) : Colors.black.withValues(alpha: 0.02),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: Colors.grey.withValues(alpha: 0.2)),
                          ),
                          child: Text(
                            optResult.recommendationText,
                            style: const TextStyle(fontSize: 13, height: 1.4, fontWeight: FontWeight.w500),
                          ),
                        ),
                        if (optResult.suggestions.isNotEmpty) ...[
                          const SizedBox(height: 12),
                          ElevatedButton.icon(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: (isDark ? AppColors.goldHighlightDk : AppColors.gold).withValues(alpha: 0.15),
                              foregroundColor: isDark ? AppColors.goldHighlightDk : AppColors.gold,
                              side: BorderSide(color: isDark ? AppColors.goldHighlightDk : AppColors.gold, width: 1),
                              minimumSize: const Size(double.infinity, 44),
                            ),
                            onPressed: () async {
                              final changes = optimizationChanges(optResult.suggestions,
                                  budgetsState.budgets, categoriesState.categories);
                              if (changes.isEmpty) {
                                ToastNotification.show(context, 'None of these categories has a budget to reduce.', isError: true);
                                return;
                              }
                              await confirmAndApplyReductions(
                                context,
                                changes: changes,
                                names: {for (final c in categoriesState.categories) c.id: c.name},
                                before: {for (final b in budgetsState.budgets) b.categoryId: b.limitAmount},
                                currency: currency,
                                apply: ref.read(budgetsProvider.notifier).applyOptimizations,
                              );
                            },
                            icon: const Icon(Icons.flash_on, size: 16),
                            label: const Text('Apply Budget Optimization', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                          ),
                        ],
                      ],
                    );
                  }
                ),
              ],

              const SizedBox(height: 24),

              ElevatedButton(
                onPressed: _saving ? null : _save,
                child: Text(widget.goal == null ? 'Create Goal' : 'Save Changes'),
              ),
              if (widget.goal != null) ...[
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.expense,
                    side: const BorderSide(color: AppColors.expense),
                    minimumSize: const Size(double.infinity, 48),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  onPressed: _saving ? null : _delete,
                  icon: const Icon(Icons.delete_outline),
                  label: const Text('Delete Goal', style: TextStyle(fontWeight: FontWeight.bold)),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Contribute to or withdraw from a goal. It owns its amount field, and the
/// button stays off while the entry is being saved so a second tap cannot repeat it.
class GoalMoveDialog extends ConsumerStatefulWidget {
  final SavingsGoal goal;
  final String currency;
  final bool withdraw;
  const GoalMoveDialog({super.key, required this.goal, required this.currency, required this.withdraw});

  @override
  ConsumerState<GoalMoveDialog> createState() => _GoalMoveDialogState();
}

class _GoalMoveDialogState extends ConsumerState<GoalMoveDialog> {
  final _amountController = TextEditingController();
  int? _accountId;
  bool _saving = false;

  @override
  void dispose() {
    _amountController.dispose();
    super.dispose();
  }

  Future<void> _submit(Account selected) async {
    if (_saving) return;
    final goal = widget.goal;
    final amt = double.tryParse(_amountController.text) ?? 0.0;
    final minor = Money.fromMajorUnits(amt).minorUnits;
    if (minor <= 0) {
      ToastNotification.show(context, 'Please enter a valid amount', isError: true);
      return;
    }
    if (widget.withdraw) {
      if (minor > goal.currentAmountMinorUnits) {
        ToastNotification.show(context, 'Cannot withdraw more than current savings.', isError: true);
        return;
      }
    } else if (!selected.canCover(minor)) {
      ToastNotification.show(context, 'Insufficient balance in selected account.', isError: true);
      return;
    }
    setState(() => _saving = true);
    final notifier = ref.read(savingsGoalsProvider.notifier);
    final success = widget.withdraw
        ? await notifier.withdrawFunds(goalId: goal.id!, toAccountId: selected.id!, amount: amt)
        : await notifier.addContribution(goalId: goal.id!, fromAccountId: selected.id!, amount: amt);
    if (!mounted) return;
    setState(() => _saving = false);
    if (success) {
      ToastNotification.show(
          context,
          widget.withdraw
              ? 'Withdrew ${CurrencyFormatter.format(amt, widget.currency)} from ${goal.name}!'
              : 'Contributed ${CurrencyFormatter.format(amt, widget.currency)} to ${goal.name}!');
      Navigator.pop(context);
    } else {
      ToastNotification.show(
          context,
          ref.read(savingsGoalsProvider).errorMessage ??
              (widget.withdraw ? 'The withdrawal could not be saved.' : 'The contribution could not be saved.'),
          isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final eligible = ref.watch(accountsProvider).activeAccounts;
    final selected = eligible.where((a) => a.id == (_accountId ?? eligible.firstOrNull?.id)).firstOrNull;
    final withdraw = widget.withdraw;
    return AlertDialog(
      title: Text(withdraw ? 'Withdraw from ${widget.goal.name}' : 'Contribute to ${widget.goal.name}'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(withdraw ? 'Destination Account' : 'Source Account',
              style: const TextStyle(fontSize: 12, color: Colors.grey)),
          const SizedBox(height: 6),
          DropdownButtonFormField<int>(
            key: ValueKey(selected?.id),
            value: selected?.id,
            decoration: const InputDecoration(contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 8)),
            items: eligible
                .map((acc) => DropdownMenuItem(
                    value: acc.id,
                    child: Text('${acc.name} (${CurrencyFormatter.format(acc.balance, widget.currency)})')))
                .toList(),
            onChanged: _saving ? null : (val) {
              if (val != null) setState(() => _accountId = val);
            },
          ),
          const SizedBox(height: 16),
          TextFormField(
            controller: _amountController,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: withdraw ? 'Withdrawal Amount' : 'Contribution Amount',
              prefixIcon: Icon(withdraw ? Icons.outbox_outlined : Icons.savings_outlined),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        ElevatedButton(
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.expense,
            foregroundColor: Colors.white,
          ),
          onPressed: selected == null || _saving ? null : () => _submit(selected),
          child: Text(withdraw ? 'Withdraw' : 'Contribute'),
        ),
      ],
    );
  }
}
