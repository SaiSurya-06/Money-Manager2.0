import 'package:intl/intl.dart';
import '../capability.dart';
import 'budget_analyzer.dart';

class CashFlowPredictor implements Capability<Map<String, double>> {
  @override
  String get id => 'cash_flow_predictor';
  @override
  String get version => '1.0.0';
  @override
  String get name => 'Cash Flow Predictor';
  @override
  List<Type> get dependencies => [];
  @override
  bool get isEnabled => true;

  @override
  Future<void> initialize() async {}

  @override
  bool supports(Intent intent) => false;

  @override
  Future<Map<String, double>> execute(OrchestratorContext context) async {
    final Map<String, double> projection = {};
    final now = context.snapshot.selectedDate;

    // Total Cash balance today
    double runningBalance = context.snapshot.accounts
        .where((acc) => acc.type != 'Credit Card')
        .fold(0.0, (sum, acc) => sum + acc.balance);

    final int totalDays = DateTime(now.year, now.month + 1, 0).day;
    final int today = now.day;

    final dateStr = DateFormat('yyyy-MM-dd').format(now);
    projection[dateStr] = runningBalance;

    // Daily variable spending burn rate
    final velocity = context.velocity;
    if (velocity == null) return projection; // no measured pace, no projection
    final double dailyBurn = velocity.dailyBurnRate;

    // Identify upcoming bills (categories that have budget limits but haven't been spent yet)
    final budgetAnalysis = context.budget;
    double upcomingBillsSum = 0.0;
    if (budgetAnalysis != null) {
      // What is left of an overall cap already holds what is left of the category budgets (R1).
      final overallId = overallBudgetCategoryId(context.snapshot.categories);
      final overall = budgetAnalysis.categoryStatuses.where((s) => s.categoryId == overallId && s.limit > 0);
      for (var status in overall.isNotEmpty ? overall : budgetAnalysis.categoryStatuses) {
        if (!status.isOverspent && status.limit > status.spent) {
          // Approximate remaining bills budget
          upcomingBillsSum += (status.limit - status.spent);
        }
      }
    }

    final int remainingDays = totalDays - today;
    if (remainingDays <= 0) return projection;

    // Unspent budget is a cap on the rest of the month's spending, which the daily pace
    // already estimates; the larger of the two is used, never both added (Audit v2 #93).
    final double expectedRemaining = (dailyBurn * remainingDays) > upcomingBillsSum
        ? dailyBurn * remainingDays
        : upcomingBillsSum;
    final double dailyOutflow = expectedRemaining / remainingDays;

    for (int day = today + 1; day <= totalDays; day++) {
      final date = DateTime(now.year, now.month, day);
      final dateKey = DateFormat('yyyy-MM-dd').format(date);
      
      // Subtract the expected daily outflow
      runningBalance -= dailyOutflow;
      projection[dateKey] = runningBalance;
    }

    return projection;
  }
}
