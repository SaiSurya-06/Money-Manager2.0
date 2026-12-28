import '../../utils/currency_formatter.dart';
import '../capability.dart';
import '../models/goal_plan.dart';

class GoalPlanner implements Capability<GoalPlan> {
  @override
  String get id => 'goal_planner';
  @override
  String get version => '1.0.0';
  @override
  String get name => 'Goal Planner';
  @override
  List<Type> get dependencies => [];
  @override
  bool get isEnabled => true;

  @override
  Future<void> initialize() async {}

  @override
  bool supports(Intent intent) => false;

  @override
  Future<GoalPlan> execute(OrchestratorContext context) async {
    final forecast = context.forecast;
    final List<GoalAllocation> allocations = [];
    String recommendations = '';

    if (forecast == null) {
      const plan = GoalPlan(
        allocations: [],
        recommendations: 'No monthly forecast available to calculate goal plan.',
      );
      context.goals = plan;
      return plan;
    }

    final double income = context.incomeAnalysis?.totalIncome ?? 0.0;
    final double expense = context.expenseAnalysis?.totalExpense ?? 0.0;
    double netSavings = income - expense;
    // Shifting 10% of what was actually spent on Lifestyle to goals: a figure from the data.
    final double accelerationPotential =
        (context.expenseAnalysis?.spendByFlowGroup['Lifestyle'] ?? 0.0) * 0.1;
    if (netSavings <= 0) {
      final double histInc = context.stability?.baseExpectedMonthlyIncome ?? 0.0;
      netSavings = histInc > expense ? histInc - expense : 0.0;
    }

    final activeGoals = context.snapshot.goals.where((g) => g.currentAmount < g.targetAmount).toList();
    final double shareOfSavings = netSavings / (activeGoals.isNotEmpty ? activeGoals.length : 1);

    for (var goal in context.snapshot.goals) {
      final goalId = goal.id ?? 0;
      final forecastVal = forecast.goalForecasts[goalId];
      
      int delayDays = 0;
      double probability = 100.0;

      if (forecastVal != null && forecastVal.value != 'Achieved') {
        probability = forecastVal.confidence * 100.0;
        // No delay is reported without both a target date and a calculated pace.
        final months = forecastVal.quantity;
        final targetDate = goal.targetDate;
        if (months != null && targetDate != null) {
          final forecastDate = context.snapshot.selectedDate
              .add(Duration(days: (months * 30.43).round()));
          delayDays = forecastDate.difference(targetDate).inDays;
        }
      }

      allocations.add(GoalAllocation(
        goalId: goalId,
        name: goal.name,
        targetAmount: goal.targetAmount,
        currentAmount: goal.currentAmount,
        delayDays: delayDays,
        accelerationPotential: accelerationPotential,
        allocatedMonthlyAmount: goal.currentAmount < goal.targetAmount ? shareOfSavings : 0.0,
        achievementProbability: probability,
      ));
    }

    // Generate recommendation statement
    final delayedCount = allocations.where((a) => a.delayDays > 0).length;
    if (activeGoals.isNotEmpty && netSavings <= 0) {
      recommendations = 'No savings are recorded yet, so goal timelines cannot be estimated.';
    } else if (delayedCount > 0) {
      recommendations = '$delayedCount of your savings goals are currently delayed. '
          'To accelerate your timelines, try shifting 10% of your Lifestyle budget to Savings, '
          'which would add ${CurrencyFormatter.symbol}${accelerationPotential.toStringAsFixed(0)}/month to your goal allocations.';
    } else {
      recommendations = 'All savings goals are on track! Maintain your current net savings rate '
          'of ${CurrencyFormatter.symbol}${netSavings.toStringAsFixed(0)}/month to hit your targets on time.';
    }

    final goalPlan = GoalPlan(
      allocations: allocations,
      recommendations: recommendations,
    );

    context.goals = goalPlan; // Cache in context
    return goalPlan;
  }
}
