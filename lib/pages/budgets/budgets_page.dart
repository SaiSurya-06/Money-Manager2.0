import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../providers/planning_state_provider.dart';
import '../../providers/money_intelligence_provider.dart';
import '../../providers/auth_provider.dart';
import '../../providers/budgets_provider.dart';
import '../../providers/categories_provider.dart';
import '../../providers/monthly_budget_summary_provider.dart';
import '../../core/utils/money.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common/empty_state.dart';
import '../../widgets/common/icon_tile.dart';
import '../../widgets/common/month_row.dart';
import '../../widgets/common/page_hero.dart';
import '../../widgets/common/glassmorphism_card.dart';
import 'widgets/planning_wizard.dart';
import 'widgets/budget_guide.dart';
import 'widgets/plan_tab.dart';
import 'widgets/track_tab.dart';
import 'widgets/adjust_tab.dart';
import 'widgets/review_tab.dart';
import 'widgets/daily_spending_calendar.dart';
import 'widgets/money_map_overview.dart';
import '../../models/category.dart';
import '../../widgets/common/glass_sheet.dart';

/// The full-page spinner shows only before this month's figures exist. A
/// recalculation keeps them, so the tabs stay mounted with the user's place and
/// input (#60); a new month hides the old month's figures until its own arrive.
bool moneyMapShowsSpinner(PlanningState planning, MoneyIntelligenceState intel) {
  final planningReady = !planning.isLoading || planning.isCompleted;
  return !planningReady || (intel.isLoading && intel.currentReport == null);
}

class BudgetsPage extends ConsumerStatefulWidget {
  const BudgetsPage({super.key});

  @override
  ConsumerState<BudgetsPage> createState() => _BudgetsPageState();
}

class _BudgetsPageState extends ConsumerState<BudgetsPage> {
  int _selectedTab = 0;
  bool _showWizard = false;

  void _selectMonth(BuildContext context, WidgetRef ref, String currentMonthStr) {
    final parts = currentMonthStr.split('-');
    int selectedYear = parts.length == 2 ? int.tryParse(parts[0]) ?? DateTime.now().year : DateTime.now().year;
    int selectedMonth = parts.length == 2 ? int.tryParse(parts[1]) ?? DateTime.now().month : DateTime.now().month;

    final months = [
      'January', 'February', 'March', 'April', 'May', 'June',
      'July', 'August', 'September', 'October', 'November', 'December'
    ];

    showGlassSheet<void>(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            final text = Theme.of(context).textTheme;
            return SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('Select Month & Year', style: text.titleLarge),
                  const SizedBox(height: 16),
                  MonthRow(
                    '$selectedYear',
                    onPrevious: () {
                      setModalState(() {
                        selectedYear--;
                      });
                    },
                    onNext: () {
                      setModalState(() {
                        selectedYear++;
                      });
                    },
                  ),
                  const SizedBox(height: 8),
                  GridView.builder(
                    shrinkWrap: true,
                    padding: EdgeInsets.zero,
                    physics: const NeverScrollableScrollPhysics(),
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 4,
                      crossAxisSpacing: 8,
                      mainAxisExtent: math.max(48.0, MediaQuery.textScalerOf(context).scale(20) + 16),
                    ),
                    itemCount: 12,
                    itemBuilder: (context, index) {
                      final monthNum = index + 1;
                      final isSelected = selectedMonth == monthNum;
                      return ChoiceChip(
                        label: Align(heightFactor: 1, child: Text(months[index].substring(0, 3))), // as wide as its cell
                        labelPadding: EdgeInsets.zero,
                        selected: isSelected,
                        showCheckmark: false,
                        onSelected: (_) {
                          setModalState(() {
                            selectedMonth = monthNum;
                          });
                        },
                      );
                    },
                  ),
                  const SizedBox(height: 24),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton(
                        onPressed: () => Navigator.pop(context),
                        child: const Text('Cancel'),
                      ),
                      const SizedBox(width: 8),
                      ElevatedButton(
                        onPressed: () {
                          final monthStr = '$selectedYear-${selectedMonth.toString().padLeft(2, '0')}';
                          ref.read(selectMoneyMapMonthProvider)(monthStr);
                          Navigator.pop(context);
                        },
                        child: const Text('Select'),
                      ),
                    ],
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final planningState = ref.watch(planningStateProvider);
    final intelState = ref.watch(moneyIntelligenceProvider);
    final authState = ref.watch(authProvider);

    final text = Theme.of(context).textTheme;
    final palette = AppPalette.of(context);
    final userName = authState.profile?.name ?? 'there';

    // 1. Loading State: only before this month's figures exist. A recalculation
    // keeps the tabs mounted, so the user's place and input survive (#60).
    if (moneyMapShowsSpinner(planningState, intelState)) {
      return const Scaffold(
        backgroundColor: Colors.transparent,
        body: Center(
          child: CircularProgressIndicator(semanticsLabel: 'Loading Money Map'),
        ),
      );
    }

    // 2. Error State: the plan could not be loaded. A failed save keeps the
    // screen and shows its message beside the entries (#29).
    if (planningState.errorMessage != null) {
      return Scaffold(
        backgroundColor: Colors.transparent,
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24.0),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconTile(Icons.error_outline, color: palette.expense, size: 56),
                const SizedBox(height: 16),
                Text('Failed to Load Money Map', textAlign: TextAlign.center, style: text.titleLarge),
                const SizedBox(height: 8),
                Text(
                  'Your plan could not be loaded. Your saved data is not affected.',
                  textAlign: TextAlign.center,
                  style: text.bodyMedium?.copyWith(color: palette.muted),
                ),
                const SizedBox(height: 24),
                ElevatedButton(
                  onPressed: () => ref.read(planningStateProvider.notifier).loadPlanningMeta(),
                  child: const Text('Retry'),
                ),
              ],
            ),
          ),
        ),
      );
    }

    // 3. First-Time Landing & Onboarding Wizard Flow
    if (!planningState.isCompleted) {
      if (!_showWizard) {
        return Scaffold(
          backgroundColor: Colors.transparent,
          appBar: AppBar(
            leading: Builder(
              builder: (context) => IconButton(
                tooltip: MaterialLocalizations.of(context).openAppDrawerTooltip,
                icon: const Icon(Icons.menu),
                onPressed: () => Scaffold.of(context).openDrawer(),
              ),
            ),
            titleSpacing: 0,
            title: const Text('Money Map'),
            actions: [
              // A month without a plan must not trap the user on this page (#13).
              IconButton(
                icon: const Icon(Icons.calendar_month),
                tooltip: 'Select Month',
                onPressed: () => _selectMonth(context, ref, planningState.selectedMonth),
              ),
            ],
          ),
          drawer: _buildDrawer(userName),
          body: UnderGlass(
            child: SingleChildScrollView(
              clipBehavior: Clip.none,
              child: Column(
                children: [
                  PageHero(
                    padding: const EdgeInsets.fromLTRB(16, 48, 16, 32),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const IconTile(Icons.map_outlined, size: 56),
                        const SizedBox(height: 24),
                        Text('Welcome to Money Map, $userName 👋', style: text.headlineMedium),
                        const SizedBox(height: 8),
                        Text(
                          "Money Map is your premium workspace to plan, track, adjust, and review your finances. Choose a strategy, allocate your income, and let our AI Advisor guide you.",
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
                        ElevatedButton.icon(
                          onPressed: () async {
                            await showFirstBudgetGuide(context);
                            if (mounted) setState(() => _showWizard = true);
                          },
                          icon: const Icon(Icons.arrow_forward),
                          label: const Text("Let's Plan Your Budget"),
                        ),
                        const SizedBox(height: 8),
                        TextButton.icon(
                          onPressed: () => _selectMonth(context, ref, planningState.selectedMonth),
                          icon: Icon(Icons.calendar_month_outlined, color: palette.gold),
                          label: Text(
                            'No plan for ${DateFormat.yMMMM().format(DateTime.parse('${planningState.selectedMonth}-01'))}. Change month',
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      } else {
        return PlanningWizard(
          onCancel: () {
            setState(() => _showWizard = false);
            final notifier = ref.read(planningStateProvider.notifier);
            // Entries are dropped; the stored plan and categories are not touched.
            notifier.resetPlan();
            notifier.loadPlanningMeta();
          },
          onCompleted: () {
            setState(() {
              _showWizard = false;
            });
            ref.read(planningStateProvider.notifier).loadPlanningMeta();
          },
        );
      }
    }

    // 4. Main Workspace Layout with 5 Tabs (Dashboard + 4 Detailed tabs)
    final List<Widget> tabs = [
      _buildDashboardView(context, planningState, intelState),
      const PlanTab(),
      const TrackTab(),
      const AdjustTab(),
      const ReviewTab(),
    ];

    final String appBarTitle;
    switch (_selectedTab) {
      case 0:
        appBarTitle = 'Money Map';
        break;
      case 1:
        appBarTitle = 'Plan & Splits';
        break;
      case 2:
        appBarTitle = 'Track Budgets';
        break;
      case 3:
        appBarTitle = 'Adjust & Simulate';
        break;
      case 4:
        appBarTitle = 'Weekly Review';
        break;
      default:
        appBarTitle = 'Money Map';
    }

    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        leading: Builder(
          builder: (context) => IconButton(
            tooltip: MaterialLocalizations.of(context).openAppDrawerTooltip,
            icon: const Icon(Icons.menu),
            onPressed: () => Scaffold.of(context).openDrawer(),
          ),
        ),
        titleSpacing: 0,
        title: FittedBox(fit: BoxFit.scaleDown, child: Text(appBarTitle)), // beside three icons
        actions: [
          IconButton(
            icon: const Icon(Icons.help_outline),
            tooltip: 'Money Map Guide',
            onPressed: () => showBudgetGuide(context),
          ),
          if (_selectedTab != 0) IconButton(
            icon: const Icon(Icons.calendar_month),
            tooltip: 'Select Month',
            onPressed: () => _selectMonth(context, ref, ref.read(budgetsProvider).selectedMonth),
          ),
          IconButton(tooltip: 'Refresh', 
            icon: const Icon(Icons.refresh),
            onPressed: () {
              ref.read(planningStateProvider.notifier).loadPlanningMeta();
              ref.read(planningStateProvider.notifier).loadWeeklyCheckins();
            },
          ),
        ],
      ),
      drawer: _buildDrawer(userName),
      // Every tab brings its own hero, side margins and glass; nothing is clipped, so a hero reaches up behind the bar.
      body: IndexedStack(
        index: _selectedTab,
        clipBehavior: Clip.none,
        children: [for (final tab in tabs) UnderGlass(child: SafeArea(child: tab))],
      ),
    );
  }

  Widget _buildDrawer(String userName) {
    final text = Theme.of(context).textTheme;
    return Drawer(
      child: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        children: [
          DrawerHeader(
            decoration: const BoxDecoration(),
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                Text('Money Map', style: text.titleLarge),
                const SizedBox(height: 4),
                Text('Hi $userName, plan your money', style: text.bodySmall),
              ],
            ),
          ),
          ListTile(
            leading: const Icon(Icons.dashboard_outlined),
            title: const Text('Dashboard'),
            selected: _selectedTab == 0,
            onTap: () {
              setState(() => _selectedTab = 0);
              Navigator.pop(context);
            },
          ),
          ListTile(
            leading: const Icon(Icons.assignment_outlined),
            title: const Text('Plan Budget'),
            selected: _selectedTab == 1,
            onTap: () {
              setState(() => _selectedTab = 1);
              Navigator.pop(context);
            },
          ),
          ListTile(
            leading: const Icon(Icons.track_changes),
            title: const Text('Track Budgets'),
            selected: _selectedTab == 2,
            onTap: () {
              setState(() => _selectedTab = 2);
              Navigator.pop(context);
            },
          ),
          ListTile(
            leading: const Icon(Icons.tune),
            title: const Text('Adjust & Simulate'),
            selected: _selectedTab == 3,
            onTap: () {
              setState(() => _selectedTab = 3);
              Navigator.pop(context);
            },
          ),
          ListTile(
            leading: const Icon(Icons.rate_review_outlined),
            title: const Text('Weekly Review'),
            selected: _selectedTab == 4,
            onTap: () {
              setState(() => _selectedTab = 4);
              Navigator.pop(context);
            },
          ),
        ],
      ),
    );
  }

  Widget _buildDashboardView(
    BuildContext context,
    PlanningState state,
    MoneyIntelligenceState intelState,
  ) {
    final text = Theme.of(context).textTheme;
    final colors = AppPalette.of(context).goldSteps;
    final budgetsState = ref.watch(budgetsProvider);
    final categoriesState = ref.watch(categoriesProvider);
    final summary = ref.watch(monthlyBudgetSummaryProvider(null));

    // A reload keeps what is on screen; only a month with nothing yet waits (#34).
    if (budgetsState.showsSpinner ||
        (categoriesState.isLoading && categoriesState.categories.isEmpty) ||
        (state.isLoading && !state.isCompleted) ||
        state.selectedMonth != budgetsState.selectedMonth) {
      return const Center(child: CircularProgressIndicator());
    }

    final incomeMinor = Money.fromMajorUnits(state.salary).minorUnits +
        Money.fromMajorUnits(state.otherIncome).minorUnits;
    final allocatedPct = state.needsPct + state.wantsPct + state.savingsPct +
        state.investmentsPct + state.emergencyPct;
    final allocatedMinor = budgetsState.budgets.isEmpty
        ? (incomeMinor * (allocatedPct * 100).round() + 5000) ~/ 10000
        : budgetsState.budgets.fold(0, (sum, budget) => sum + budget.limitAmountMinor);
    final currency = ref.watch(authProvider).profile?.preferredCurrency ?? 'INR';
    final selected = DateTime.parse('${budgetsState.selectedMonth}-01');
    final now = DateTime.now();
    final current = DateTime(now.year, now.month);
    void shiftMonth(int offset) {
      final next = DateTime(selected.year, selected.month + offset);
      ref.read(selectMoneyMapMonthProvider)(DateFormat('yyyy-MM').format(next));
    }

    final header = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 4), // both ends stand under the bar's own icons
          child: LayoutBuilder(
            builder: (context, constraints) {
              final large = MediaQuery.textScalerOf(context).scale(16) > 24;
              final picker = TextButton.icon(
                onPressed: () => _selectMonth(context, ref, budgetsState.selectedMonth),
                icon: Icon(Icons.calendar_month_outlined, color: AppPalette.of(context).gold),
                label: Text(DateFormat.yMMMM().format(selected), style: text.titleMedium),
                style: TextButton.styleFrom(
                  alignment: Alignment.centerLeft,
                  minimumSize: const Size(48, 48),
                ),
              );
              final arrows = [
                IconButton(icon: const Icon(Icons.chevron_left),
                    tooltip: 'Previous month', onPressed: () => shiftMonth(-1)),
                IconButton(icon: const Icon(Icons.chevron_right),
                    tooltip: 'Next month', onPressed: () => shiftMonth(1)),
              ];
              if (large) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [picker, Row(children: arrows)],
                );
              }
              return Row(children: [Expanded(child: picker), ...arrows]);
            },
          ),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              for (final (index, label) in
                  ['Dashboard', 'Plan', 'Track', 'Adjust', 'Review'].indexed)
                Padding(
                  padding: EdgeInsetsDirectional.only(start: index == 0 ? 0 : 8),
                  child: ChoiceChip(
                    label: Text(label),
                    showCheckmark: false,
                    selected: index == 0,
                    onSelected: (_) => setState(() => _selectedTab = index),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 16),
      ],
    );

    return SingleChildScrollView(
      clipBehavior: Clip.none,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MoneyMapOverview(
            header: header,
            summary: summary,
            currency: currency,
            incomeMinor: incomeMinor,
            allocatedMinor: allocatedMinor,
            currentMonth: selected == current,
            futureMonth: selected.isAfter(current),
          ),
          const SizedBox(height: 24),
          const DailySpendingCalendar(dashboard: true),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 24, 16, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Core Splits
                Text('Core Splits', style: text.titleMedium),
                const SizedBox(height: 8),
                GlassmorphismCard(
                  child: Column(
                    children: [
                      _buildSplitsBar(state, colors),
                      const SizedBox(height: 16),
                      _buildSplitsLegendRow('Needs', state.needsPct, colors[0]),
                      const SizedBox(height: 8),
                      _buildSplitsLegendRow('Wants', state.wantsPct, colors[1]),
                      const SizedBox(height: 8),
                      _buildSplitsLegendRow('Savings', state.savingsPct, colors[2]),
                      if (state.investmentsPct > 0) ...[
                        const SizedBox(height: 8),
                        _buildSplitsLegendRow('Investments', state.investmentsPct, colors[3]),
                      ],
                      if (state.emergencyPct > 0) ...[
                        const SizedBox(height: 8),
                        _buildSplitsLegendRow('Emergency', state.emergencyPct, colors[4]),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),

          // Budget vs Actual Mini Tracker
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 4, 0), // the button brings its own space
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Flexible(child: Text('Top Category Budgets', style: text.titleMedium)),
                TextButton(
                  onPressed: () => setState(() => _selectedTab = 2),
                  child: const Text('View all'),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildMiniBudgetTracker(budgetsState, categoriesState),

                // Top Recommendation card
                if (intelState.currentReport != null && intelState.currentReport!.insights.isNotEmpty) ...[
                  const SizedBox(height: 24),
                  Text('Advisor Recommendation', style: text.titleMedium),
                  const SizedBox(height: 8),
                  _buildTopRecommendation(intelState.currentReport!.insights.first),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSplitsBar(PlanningState state, List<Color> colors) {
    final double needs = state.needsPct;
    final double wants = state.wantsPct;
    final double savings = state.savingsPct;
    final double investments = state.investmentsPct;
    final double emergency = state.emergencyPct;

    final double total = needs + wants + savings + investments + emergency;
    if (total == 0) return const SizedBox.shrink();

    return ClipRRect(
      borderRadius: BorderRadius.circular(4),
      child: SizedBox(
        height: 8,
        child: Row(
          spacing: 2,
          children: [
            if (needs > 0)
              Expanded(
                flex: needs.toInt(),
                child: Container(color: colors[0]),
              ),
            if (wants > 0)
              Expanded(
                flex: wants.toInt(),
                child: Container(color: colors[1]),
              ),
            if (savings > 0)
              Expanded(
                flex: savings.toInt(),
                child: Container(color: colors[2]),
              ),
            if (investments > 0)
              Expanded(
                flex: investments.toInt(),
                child: Container(color: colors[3]),
              ),
            if (emergency > 0)
              Expanded(
                flex: emergency.toInt(),
                child: Container(color: colors[4]),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildSplitsLegendRow(String label, double pct, Color color) {
    final text = Theme.of(context).textTheme;
    return Row(
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 8),
        Expanded(child: Text(label, style: text.bodyMedium)),
        const SizedBox(width: 8),
        Text('${pct.toStringAsFixed(0)}%', style: text.titleSmall),
      ],
    );
  }

  Widget _buildMiniBudgetTracker(BudgetsState budgetsState, CategoriesState categoriesState) {
    final text = Theme.of(context).textTheme;
    final palette = AppPalette.of(context);
    final budgets = budgetsState.budgets;
    final categories = categoriesState.categories;

    if (budgets.isEmpty) {
      return const EmptyState('No budgets created yet.');
    }

    // Show top 3 budgets
    final displayBudgets = budgets.take(3).toList();

    return GlassmorphismCard(
      child: Column(
        spacing: 16,
        children: displayBudgets.map((budget) {
          final cat = categories.firstWhere(
            (c) => c.id == budget.categoryId,
            orElse: () => const Category(id: -99, name: 'Other', icon: 'payments', color: 'E53935', isDefault: true),
          );

          final actualSpent = budgetsState.categorySpendings[budget.categoryId] ?? 0.0;
          final plannedLimit = budget.limitAmount;
          final percent = plannedLimit > 0 ? (actualSpent / plannedLimit).clamp(0.0, 1.0) : 0.0;
          final isOver = actualSpent > plannedLimit;

          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(child: Text(cat.name, style: text.titleSmall)),
                  const SizedBox(width: 8),
                  Text(
                    isOver
                        ? 'Overspent'
                        : '${(percent * 100).toStringAsFixed(0)}% Used',
                    style: text.bodySmall?.copyWith(color: isOver ? palette.expense : null),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              LinearProgressIndicator(
                value: percent,
                color: isOver ? palette.expense : null,
                borderRadius: BorderRadius.circular(4),
              ),
            ],
          );
        }).toList(),
      ),
    );
  }

  Widget _buildTopRecommendation(dynamic insight) {
    return GlassmorphismCard(
      padding: EdgeInsets.zero,
      child: ListTile(
        leading: const IconTile(Icons.lightbulb_outline),
        title: Text(insight.title as String, style: Theme.of(context).textTheme.titleSmall),
        subtitle: Text(
          insight.description as String,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => setState(() => _selectedTab = 3), // Jump to Adjust tab where recommendations live
      ),
    );
  }
}
