import '../../utils/currency_formatter.dart';
import '../capability.dart';
import '../models/financial_insight.dart';
import '../month_end_projection.dart';
import 'budget_analyzer.dart';
import 'rule_engine.dart';

class RecommendationService implements Capability<List<FinancialInsight>> {
  @override
  String get id => 'recommendation_service';
  @override
  String get version => '1.0.0';
  @override
  String get name => 'Recommendation Service';
  @override
  List<Type> get dependencies => [];
  @override
  bool get isEnabled => true;

  final RuleEngine _ruleEngine = RuleEngine();

  @override
  Future<void> initialize() async {}

  @override
  bool supports(Intent intent) => false;

  @override
  Future<List<FinancialInsight>> execute(OrchestratorContext context) async {
    // 1. Gather all deterministic insights from the RuleEngine
    final List<FinancialInsight> finalInsights = await _ruleEngine.execute(context);

    // 2. Add predictive insights based on Spending Velocity and Forecasts
    final velocity = context.velocity;
    final forecast = context.forecast;
    final double limits = context.totalBudgetLimits ?? 0.0;

    // A closed month has no month end left to warn about (#2).
    if (velocity != null && forecast != null && !context.snapshot.isClosedMonth && limits > 0) {
      final now = context.snapshot.selectedDate;
      // The budgets are set against what their own categories may come to by month end (A7):
      // spent so far plus what earlier months spent on the days still to come (A1).
      // An overall cap counts all budget-eligible spending, as its status does, and alone, as it
      // already holds the category budgets' spending (R1).
      final overallId = overallBudgetCategoryId(context.snapshot.categories);
      final ids = {for (final b in context.snapshot.budgets) b.categoryId};
      final budgeted = context.snapshot.budgets.any((b) => b.categoryId == overallId && b.limitAmount > 0)
          ? budgetSpends(context.snapshot.transactions, const {}, allExcept: overallId)
          : budgetSpends(context.snapshot.transactions, ids);
      final int? usualMinor = monthEndSpendMinor(budgeted, now);
      final double spentSoFar = context.budgetedSpent ?? 0.0;
      // With no earlier month the pace so far is projected, but not from the first few days:
      // a rent paid on the 1st is one rent, not 31.
      final double? projected = usualMinor != null
          ? usualMinor / 100
          : (now.day >= 7 ? spentSoFar / now.day * DateTime(now.year, now.month + 1, 0).day : null);
      if (projected != null) {
        final double projectedOver = projected - limits;
        if (projectedOver > 0) {
          finalInsights.add(FinancialInsight(
            type: 'warning',
            priority: 'high',
            title: 'Drift Warning: Monthly Cap Risk',
            description: 'Spending in your budgeted categories is on course for ${CurrencyFormatter.symbol}${projected.toStringAsFixed(0)} this month, '
                '${CurrencyFormatter.symbol}${projectedOver.toStringAsFixed(0)} over your overall budget.',
            action: 'Slow down daily discretionary spending to ${CurrencyFormatter.symbol}${velocity.expectedDailyPace.toStringAsFixed(0)}/day.',
            confidence: forecast.predictedMonthEndSpend.confidence,
            impactAmount: projectedOver,
          ));
        }
      }
    }

    // 3. Add emergency fund acceleration advice
    final goals = context.goals;
    if (goals != null) {
      for (var alloc in goals.allocations) {
        if (alloc.delayDays > 0 && alloc.name.toLowerCase().contains('emergency')) {
          finalInsights.add(FinancialInsight(
            type: 'action',
            priority: 'high',
            title: 'Accelerate Emergency Fund',
            description: 'Your Emergency Fund goal is delayed by ${alloc.delayDays} days due to lower savings rates.',
            action: 'Allocate ${CurrencyFormatter.symbol}${alloc.accelerationPotential.toStringAsFixed(0)} from Lifestyle wants to hit this target sooner.',
            confidence: 0.90,
            impactAmount: alloc.accelerationPotential,
          ));
        }
      }
    }

    // Most urgent first, keeping rule order within a priority: the Budgets page shows the first one (A13).
    final ranked = [
      for (final p in const ['high', 'medium', 'low']) ...finalInsights.where((i) => i.priority == p),
      ...finalInsights.where((i) => !const ['high', 'medium', 'low'].contains(i.priority)),
    ];

    // Save in context
    context.insights = ranked;
    return ranked;
  }
}
