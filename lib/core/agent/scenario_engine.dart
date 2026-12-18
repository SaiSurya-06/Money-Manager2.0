import 'coaching_engine.dart';
import 'financial_brain.dart';
import 'planner.dart';

class ScenarioResult {
  final bool isScenarioQuery;
  final String scenarioSummary;
  final List<String> projections;
  final String advice;

  ScenarioResult({
    required this.isScenarioQuery,
    required this.scenarioSummary,
    required this.projections,
    required this.advice,
  });

  factory ScenarioResult.empty() {
    return ScenarioResult(
      isScenarioQuery: false,
      scenarioSummary: '',
      projections: [],
      advice: '',
    );
  }
}

class ScenarioEngine implements FinancialEngine {
  @override
  Future<FinancialContext> execute(FinancialContext context) async {
    final query = context.query.toLowerCase();
    if (!RegExp(r'\b(what if|simulate|suppose)\b').hasMatch(query)) {
      return context.copyWith(scenario: ScenarioResult.empty());
    }

    ScenarioResult only(String summary) => ScenarioResult(
        isScenarioQuery: true, scenarioSummary: summary, projections: [], advice: '');

    String money(num v) => CoachingEngine.money(v);
    final period = context.rawData.period;

    String? cutTarget;
    if (RegExp(r'\b(food|swiggy|zomato|dining)\b').hasMatch(query)) {
      cutTarget = 'Food';
    } else if (RegExp(r'\b(entertainment|netflix|subscriptions?)\b').hasMatch(query)) {
      cutTarget = 'Entertainment';
    }
    var cutValue = 0.0;
    if (cutTarget != null) {
      cutValue = ((context.metrics['categoryShares'] as Map?)?[cutTarget] as num? ?? 0).toDouble();
      if (cutValue <= 0) {
        return context.copyWith(
            scenario: only('No spending in the $cutTarget category is recorded for $period, so there is nothing to simulate.'));
      }
    }

    var monthlyBooster = 0.0;
    final save = RegExp(r'\b(?:save|invest|add)\s*(?=(?:₹|rs\b\.?|inr\b)?\s*\d)').firstMatch(query);
    if (save != null) {
      monthlyBooster = AssistantAmounts.first(query.substring(save.end)) ?? 0;
    }

    var incomePercent = 0.0;
    final raise = RegExp(r'(?:salary|income)\s*(?:increases|goes up|up|raise)\s*(?:by)?\s*(\d+(?:\.\d+)?)\s*%')
        .firstMatch(query);
    if (raise != null) {
      incomePercent = double.tryParse(raise.group(1)!) ?? 0.0;
    }

    if (cutValue <= 0 && monthlyBooster <= 0 && incomePercent <= 0) {
      return context.copyWith(
          scenario: only("I recognized your simulation request, but couldn't read what to change. "
              "Try naming a category to cut, an amount to save, or a percentage change in income."));
    }

    var total = monthlyBooster;
    var summary = '';
    if (cutValue > 0) {
      total += cutValue;
      summary += 'Simulating cutting all **$cutTarget** spending (**${money(cutValue)}** in $period). ';
    }
    if (incomePercent > 0) {
      final income = (context.metrics['totalIncome'] as num? ?? 0).toDouble();
      if (income <= 0) {
        return context.copyWith(
            scenario: only('No income is recorded for $period, so I cannot simulate a raise.'));
      }
      final extra = income * incomePercent / 100;
      total += extra;
      summary += 'Simulating a **${incomePercent.toStringAsFixed(0)}% income increase** (+${money(extra)} on the income recorded for $period). ';
    }
    if (monthlyBooster > 0) {
      summary += 'Simulating saving an extra **${money(monthlyBooster)}/month**. ';
    }

    // A cut or a raise is worked out from the figures recorded for the period,
    // which may be a month still in progress, so the projection says what it assumes.
    final assumes = cutValue > 0 || incomePercent > 0 ? ' if every month matched $period' : '';
    final projections = [
      for (final months in const [3, 6, 12])
        '📈 Cumulative Savings in **$months months**$assumes: +${money(total * months)}',
    ];
    return context.copyWith(
      scenario: ScenarioResult(
        isScenarioQuery: true,
        scenarioSummary: '$summary\n\n${projections.join('\n')}',
        projections: projections,
        advice: '',
      ),
    );
  }
}
