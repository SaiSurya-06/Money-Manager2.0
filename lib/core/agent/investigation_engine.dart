import 'coaching_engine.dart';
import 'metrics_engine.dart';
import 'financial_brain.dart';
import 'execution_plan.dart';
import 'retriever.dart';

class InvestigationResult {
  final double absoluteIncrease;
  final double percentageIncrease;
  final List<String> spendingCauses;
  final List<String> anomalies;
  final bool isAnomalyDetected;

  InvestigationResult({
    required this.absoluteIncrease,
    required this.percentageIncrease,
    required this.spendingCauses,
    required this.anomalies,
    required this.isAnomalyDetected,
  });

  factory InvestigationResult.empty() {
    return InvestigationResult(
      absoluteIncrease: 0.0,
      percentageIncrease: 0.0,
      spendingCauses: [],
      anomalies: [],
      isAnomalyDetected: false,
    );
  }
}

class InvestigationEngine implements FinancialEngine {
  @override
  Future<FinancialContext> execute(FinancialContext context) async {
    final plan = context.plan;
    if (plan.comparisonMonth == null) {
      return context.copyWith(investigation: InvestigationResult.empty());
    }

    final compPlan = ExecutionPlan(
      intent: plan.intent,
      responseType: plan.responseType,
      merchant: plan.merchant,
      category: plan.category,
      minAmount: plan.minAmount,
      maxAmount: plan.maxAmount,
      targetMonth: plan.comparisonMonth,
      targetYear: plan.comparisonYear,
      paymentMethod: plan.paymentMethod,
      timeFilter: plan.timeFilter,
      targetType: plan.targetType,
      requiredTools: plan.requiredTools,
      requiredStrategies: plan.requiredStrategies,
      needsForecast: plan.needsForecast,
      needsDecision: plan.needsDecision,
      needsCoaching: plan.needsCoaching,
      confidence: plan.confidence,
    );

    final compData = await DatabaseRetriever.retrieve(compPlan);

    // Both months go through the same ledger rules as every other total.
    Future<Map<String, dynamic>> metricsFor(ExecutionPlan p, RetrievedData d) async =>
        (await MetricsEngine().execute(FinancialContext.initial(context.query, p, d))).metrics;
    final current = await metricsFor(plan, context.rawData);
    final previous = await metricsFor(compPlan, compData);

    final currentMinor = ((current['totalExpense'] as num) * 100).round();
    final previousMinor = ((previous['totalExpense'] as num) * 100).round();
    final absDiff = (currentMinor - previousMinor) / 100;
    final double pctDiff = previousMinor > 0 ? ((currentMinor - previousMinor) / previousMinor * 100) : 0.0;

    final causes = <String>[];
    final anomalies = <String>[];

    final previousShares = previous['categoryShares'] as Map<String, double>;
    final catDiffs = [
      for (final e in (current['categoryShares'] as Map<String, double>).entries)
        if (e.value > (previousShares[e.key] ?? 0))
          MapEntry(e.key, ((e.value - (previousShares[e.key] ?? 0)) * 100).round() / 100)
    ]..sort((a, b) => b.value.compareTo(a.value));
    for (final entry in catDiffs) {
      causes.add("${entry.key} spending increased by +${CoachingEngine.money(entry.value)}");
    }

    final result = InvestigationResult(
      absoluteIncrease: absDiff,
      percentageIncrease: pctDiff,
      spendingCauses: causes,
      anomalies: anomalies,
      isAnomalyDetected: anomalies.isNotEmpty,
    );

    return context.copyWith(investigation: result);
  }
}
