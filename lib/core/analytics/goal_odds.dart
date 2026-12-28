import 'dart:math' as math;
import '../../models/savings_goal.dart';

/// Chance (0..1) that each open goal is reached by its target date, by Monte Carlo
/// over past monthly savings. The monthly surplus is shared equally between the
/// goals still open, not given whole to each (Audit v2 #70).
class GoalOdds {
  GoalOdds._();

  /// Key for caching a result: every input that changes the answer.
  static int inputsKey(List<SavingsGoal> goals, List<double> monthlySavings, double thisMonthSavings) =>
      Object.hash(
        Object.hashAll(goals.map((g) => Object.hash(g.id, g.targetAmount, g.currentAmount, g.targetDate))),
        Object.hashAll(monthlySavings),
        thisMonthSavings,
      );

  static Map<int, double> simulate(
    List<SavingsGoal> goals,
    List<double> monthlySavings,
    double thisMonthSavings, {
    required DateTime now,
    math.Random? random,
    int trials = 1000,
  }) {
    final rng = random ?? math.Random();
    var dist = List<double>.of(monthlySavings);
    if (dist.isEmpty) dist.add(thisMonthSavings);
    if (dist.every((s) => s <= 0)) {
      dist = [thisMonthSavings, thisMonthSavings * 0.8, thisMonthSavings * 1.2];
    }

    final open = goals.where((g) => g.id != null && g.targetAmount - g.currentAmount > 0).length;
    final results = <int, double>{};
    for (final goal in goals) {
      if (goal.id == null) continue;
      if (goal.targetAmount - goal.currentAmount <= 0) {
        results[goal.id!] = 1.0;
        continue;
      }
      var months = 12; // no target date: a year, as the goal list assumes
      if (goal.targetDate != null) {
        months = ((goal.targetDate!.year - now.year) * 12) + (goal.targetDate!.month - now.month);
        if (months <= 0) months = 1;
      }
      var successes = 0;
      for (var trial = 0; trial < trials; trial++) {
        var current = goal.currentAmount;
        for (var m = 0; m < months; m++) {
          final sample = dist[rng.nextInt(dist.length)] * (0.9 + rng.nextDouble() * 0.2);
          current += sample / open;
        }
        if (current >= goal.targetAmount) successes++;
      }
      results[goal.id!] = successes / trials;
    }
    return results;
  }
}
