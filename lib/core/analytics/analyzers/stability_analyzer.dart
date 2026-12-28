import 'dart:math' as math;
import '../capability.dart';
import '../ai_analyst.dart';
import '../../finance/ledger_rules.dart';

class StabilityAnalysis {
  final String incomeType; // Stable, Freelance, Seasonal
  final double stabilityScore; // 0.0 to 100.0
  final double baseExpectedMonthlyIncome;
  final String description;
  final String algorithmVersion;

  const StabilityAnalysis({
    required this.incomeType,
    required this.stabilityScore,
    required this.baseExpectedMonthlyIncome,
    required this.description,
    this.algorithmVersion = '1.0.0',
  });

  Map<String, dynamic> toJson() => {
        'incomeType': incomeType,
        'stabilityScore': stabilityScore,
        'baseExpectedMonthlyIncome': baseExpectedMonthlyIncome,
        'description': description,
        'algorithmVersion': algorithmVersion,
      };
}

class StabilityAnalyzer implements Capability<StabilityAnalysis> {
  @override
  String get id => 'stability_analyzer';
  @override
  String get version => '1.0.0';
  @override
  String get name => 'Stability Analyzer';
  @override
  List<Type> get dependencies => [];
  @override
  bool get isEnabled => true;

  @override
  Future<void> initialize() async {}

  @override
  bool supports(Intent intent) => false;

  @override
  Future<StabilityAnalysis> execute(OrchestratorContext context) async {
    final snapshot = context.snapshot;
    final Map<String, double> incomeByMonth = {};

    // Group income by month. The running month is unfinished, so only completed months
    // count, and a completed month with no income counts as zero (Audit v2 #94).
    for (var tx in LedgerRules.totalTransactions(snapshot.transactions)) {
      if (tx.type == 'income') {
        final monthStr = tx.date.toIso8601String().substring(0, 7);
        incomeByMonth[monthStr] = (incomeByMonth[monthStr] ?? 0.0) + tx.amount;
      }
    }
    final completed = AiAnalyst.completedMonths(incomeByMonth.keys, snapshot.selectedMonth);
    final incomeByCompletedMonth = {for (final m in completed) m: incomeByMonth[m] ?? 0.0};

    if (incomeByCompletedMonth.isEmpty) {
      return const StabilityAnalysis(
        incomeType: 'Freelance',
        stabilityScore: 0.0,
        baseExpectedMonthlyIncome: 0.0,
        description: 'No completed month of income yet, so stability cannot be calculated.',
      );
    }

    final incomeValues = incomeByCompletedMonth.values.toList();
    final double mean = incomeValues.reduce((a, b) => a + b) / incomeValues.length;

    double variance = 0.0;
    for (var val in incomeValues) {
      variance += math.pow(val - mean, 2);
    }
    final double stdDev = math.sqrt(variance / incomeValues.length);

    double stabilityScore = 100.0;
    if (mean > 0) {
      final cv = stdDev / mean;
      stabilityScore = ((1.0 - cv) * 100.0).clamp(0.0, 100.0);
    }

    String type = 'Stable';
    String desc = 'Your income is highly stable. You receive a consistent monthly salary.';
    if (stabilityScore < 50) {
      type = 'Seasonal';
      desc = 'Your income exhibits high seasonality or volatility. Plan cash flow carefully.';
    } else if (stabilityScore < 85) {
      type = 'Freelance';
      desc = 'Your income fluctuates slightly, typical of freelance or business models.';
    }

    return StabilityAnalysis(
      incomeType: type,
      stabilityScore: stabilityScore,
      baseExpectedMonthlyIncome: mean,
      description: desc,
    );
  }
}
