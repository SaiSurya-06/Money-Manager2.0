import 'dart:math' as math;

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
  /// The days compared when the month asked about is still running ("1–6 December 2026",
  /// "1–6 November 2026"); null when whole months are compared.
  final String? period;
  final String? comparisonPeriod;

  InvestigationResult({
    required this.absoluteIncrease,
    required this.percentageIncrease,
    required this.spendingCauses,
    required this.anomalies,
    required this.isAnomalyDetected,
    this.period,
    this.comparisonPeriod,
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
  final DateTime Function() now;

  InvestigationEngine({DateTime Function()? now}) : now = now ?? DateTime.now;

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
      // Only its rows are compared.
      requiredTools: const ['transaction'],
      requiredStrategies: plan.requiredStrategies,
      needsForecast: plan.needsForecast,
      needsDecision: plan.needsDecision,
      needsCoaching: plan.needsCoaching,
      confidence: plan.confidence,
    );

    var compData = await DatabaseRetriever.retrieve(compPlan);

    // A month still running is set against the same days of the other month: the 1st up to
    // today, or up to a later-dated spending entry, so the days counted are the same on both sides.
    String? period;
    String? comparisonPeriod;
    final today = now();
    if (plan.targetMonth == today.month && plan.targetYear == today.year) {
      int dayOf(Map<String, dynamic> r) => DateTime.tryParse('${r['date']}')?.day ?? 0;
      final through = [
        today.day,
        for (final r in context.rawData.transactions)
          if (r['type'] == 'expense') dayOf(r),
      ].reduce(math.max);
      compData = RetrievedData(
        transactions: [for (final r in compData.transactions) if (dayOf(r) <= through) r],
        budgets: const [],
        goals: const [],
        balances: const [],
        netWorth: 0,
      );
      String span(int month, int year, int last) =>
          '${last == 1 ? '1' : '1–$last'} ${RetrievedData.periodName(month, year)}';
      final (month, year) = (plan.comparisonMonth!, plan.comparisonYear ?? today.year);
      period = span(today.month, today.year, through);
      comparisonPeriod = span(month, year, math.min(through, DateTime(year, month + 1, 0).day));
    }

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
      period: period,
      comparisonPeriod: comparisonPeriod,
    );

    return context.copyWith(investigation: result);
  }
}
