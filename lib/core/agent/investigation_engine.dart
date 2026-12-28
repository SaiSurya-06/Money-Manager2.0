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
  /// The days compared when either month is still running ("1–6 December 2026",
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

    var currentData = context.rawData;
    var compData = await DatabaseRetriever.retrieve(compPlan);

    // When either month is still running, both are compared over the days so far: the 1st up to
    // today, or to the end of a shorter month. An entry dated after today has not happened yet.
    String? period;
    String? comparisonPeriod;
    final today = now();
    bool running(int? month, int? year) => month == today.month && year == today.year;
    if (plan.targetMonth != null &&
        (running(plan.targetMonth, plan.targetYear) || running(plan.comparisonMonth, plan.comparisonYear))) {
      int dayOf(Map<String, dynamic> r) => DateTime.tryParse('${r['date']}')?.day ?? 0;
      int lastDay(int month, int year) => math.min(today.day, DateTime(year, month + 1, 0).day);
      RetrievedData upTo(RetrievedData d, int last) => RetrievedData(
            transactions: [for (final r in d.transactions) if (dayOf(r) <= last) r],
            budgets: const [],
            goals: const [],
            balances: const [],
            netWorth: 0,
          );
      String span(int month, int year, int last) =>
          '${last == 1 ? '1' : '1–$last'} ${RetrievedData.periodName(month, year)}';
      final (month, year) = (plan.targetMonth!, plan.targetYear ?? today.year);
      final (otherMonth, otherYear) = (plan.comparisonMonth!, plan.comparisonYear ?? today.year);
      final (last, otherLast) = (lastDay(month, year), lastDay(otherMonth, otherYear));
      currentData = upTo(currentData, last);
      compData = upTo(compData, otherLast);
      period = span(month, year, last);
      comparisonPeriod = span(otherMonth, otherYear, otherLast);
    }

    // Both months go through the same ledger rules as every other total.
    Future<Map<String, dynamic>> metricsFor(ExecutionPlan p, RetrievedData d) async =>
        (await MetricsEngine().execute(FinancialContext.initial(context.query, p, d))).metrics;
    final current = await metricsFor(plan, currentData);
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

    return context.copyWith(
      investigation: result,
      // A comparison over the days so far is worded and charted from their totals.
      metrics: period != null && plan.responseType == 'comparison' ? {...context.metrics, ...current} : null,
    );
  }
}
