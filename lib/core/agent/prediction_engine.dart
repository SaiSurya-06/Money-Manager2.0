import 'coaching_engine.dart';
import 'financial_brain.dart';
import 'retriever.dart';

class ForecastResult {
  final List<String> burnRateAlerts;
  final List<String> goalAccelerationTips;
  final double projectedSavingsRate;
  final double projectedEndMonthBalance;

  ForecastResult({
    required this.burnRateAlerts,
    required this.goalAccelerationTips,
    required this.projectedSavingsRate,
    required this.projectedEndMonthBalance,
  });

  factory ForecastResult.empty() {
    return ForecastResult(
      burnRateAlerts: [],
      goalAccelerationTips: [],
      projectedSavingsRate: 0.0,
      projectedEndMonthBalance: 0.0,
    );
  }
}

class PredictionEngine implements FinancialEngine {
  @override
  Future<FinancialContext> execute(FinancialContext context) async {
    final plan = context.plan;
    if (!plan.needsForecast) {
      return context.copyWith(forecast: ForecastResult.empty()); // fallback type compatible or use local type
    }

    final data = context.rawData;
    final now = DateTime.now();
    final currentDay = now.day;
    final totalDays = DateTime(now.year, now.month + 1, 0).day;
    // A run-rate only means something for the month that is still running.
    final running = (data.activeMonth ?? now.month) == now.month &&
        (data.activeYear ?? now.year) == now.year;

    final burnRateAlerts = <String>[];
    final goalAccelerationTips = <String>[];

    // 1. Budget depletion calculations
    final Map<int, double> budgetLimits = {};
    final Map<int, String> categoryNames = {};
    for (var b in data.budgets) {
      final catId = b['category_id'] as int;
      budgetLimits[catId] = (b['limit_amount'] as num).toDouble();
      categoryNames[catId] = b['name']?.toString() ?? 'Other';
    }

    final categorySpends = <int, double>{
      for (final b in data.budgets)
        b['category_id'] as int: (b['spent'] as num?)?.toDouble() ?? 0.0,
    };

    categorySpends.forEach((catId, spent) {
      final limit = budgetLimits[catId];
      final name = categoryNames[catId] ?? 'Category';
      if (limit != null && limit > 0) {
        if (spent >= limit) {
          burnRateAlerts.add("🚨 **Limit exceeded**: Your **$name** budget is fully depleted (${CoachingEngine.money(spent)} of ${CoachingEngine.money(limit)}).");
        } else {
          final dailyRate = spent / currentDay;
          if (running && dailyRate > 0) {
            final projectedTotal = dailyRate * totalDays;
            final remainingDays = (limit - spent) / dailyRate;

            if (projectedTotal > limit) {
              burnRateAlerts.add("⚠️ **Overrun warning**: Your **$name** budget will deplete in **${remainingDays.toStringAsFixed(0)} days** if spending continues at current rate.");
            }
          }
        }
      }
    });

    // 2. Goal completion timeline calculations
    final double income = (context.metrics['totalIncome'] as num? ?? 0.0).toDouble();
    final double expense = (context.metrics['totalExpense'] as num? ?? 0.0).toDouble();
    final double netSavings = income - expense;

    // A month still running holds only part of its income and spending, so its timeline uses the
    // average left over in the full months (FinanceFacts), and each goal's date gives what it needs.
    final facts = running ? data.facts : const <String, Object?>{};
    final summary = facts['summary'] as Map<String, Object?>?;
    final average = summary?['average_monthly_surplus'] as num?;
    final months = summary?['months_averaged'] as int? ?? 0;
    final byName = {for (final g in facts['goals'] as List? ?? const []) (g as Map)['name']: g};

    // The savings are shared between the goals still open, as the goal cards share them (A5).
    final open = data.goals
        .where((g) => (g['target_amount'] as num) - (g['current_amount'] as num) > 0)
        .length;
    final shared = open > 1 ? ' shared between your $open open goals' : '';
    for (var goal in data.goals) {
      final name = goal['name']?.toString() ?? 'Goal';
      final target = (goal['target_amount'] as num).toDouble();
      final current = (goal['current_amount'] as num).toDouble();
      final needed = target - current;
      if (needed <= 0) continue;

      if (average != null) {
        if (average > 0) {
          goalAccelerationTips.add("🎯 At the ${CoachingEngine.money(average)} you kept a month on average over "
              "${months == 1 ? 'your one full month' : 'the last $months full months'} of records$shared, your **'$name'** goal "
              "needs about **${(needed / (average / (open > 1 ? open : 1))).ceil()} months** more.");
        }
      } else if (netSavings > 0) {
        goalAccelerationTips.add("🎯 At the ${CoachingEngine.money(netSavings)} left over in ${data.period}$shared, your **'$name'** goal needs about **${(needed / (netSavings / (open > 1 ? open : 1))).ceil()} months** more.");
      }
      final perMonth = byName[name]?['saving_needed_per_month'] as num?;
      final due = DateTime.tryParse('${byName[name]?['target_date']}-01');
      if (perMonth != null && due != null) {
        goalAccelerationTips.add("🎯 To reach **'$name'** by ${RetrievedData.periodName(due.month, due.year)}, "
            'save **${CoachingEngine.money(perMonth)}** a month.');
      }
    }

    final double projectedSavings = netSavings * (totalDays / currentDay);
    final double endBalance = data.netWorth + projectedSavings;

    final forecastResult = ForecastResult(
      burnRateAlerts: burnRateAlerts,
      goalAccelerationTips: goalAccelerationTips,
      projectedSavingsRate: income > 0 ? (netSavings / income * 100) : 0.0,
      projectedEndMonthBalance: endBalance,
    );

    return context.copyWith(forecast: forecastResult);
  }
}
