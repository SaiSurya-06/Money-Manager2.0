class FinancialScores {
  final double savingsScore;
  final double budgetScore;
  final double spendingScore;
  final double emergencyScore;
  /// From FinancialHealthCalculator; null when unavailable.
  final double? overallScore;

  FinancialScores({
    required this.savingsScore,
    required this.budgetScore,
    required this.spendingScore,
    required this.emergencyScore,
    this.overallScore,
  });

  factory FinancialScores.empty() {
    return FinancialScores(
      savingsScore: 100,
      budgetScore: 100,
      spendingScore: 100,
      emergencyScore: 100,
    );
  }
}
