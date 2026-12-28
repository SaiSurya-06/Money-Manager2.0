import 'financial_brain.dart';

class InsightEngine implements FinancialEngine {
  @override
  Future<FinancialContext> execute(FinancialContext context) async {
    final income = (context.metrics['totalIncome'] as num? ?? 0.0).toDouble();
    final expense = (context.metrics['totalExpense'] as num? ?? 0.0).toDouble();
    final savingsRate = income > 0 ? ((income - expense) / income * 100) : 0.0;

    return context.copyWith(
      insights: [
        income > 0
            ? "Savings Rate is ${savingsRate.toStringAsFixed(1)}% (Target: 20%)"
            : "No income is recorded for ${context.rawData.period}, so there is no savings rate."
      ],
      metrics: {...context.metrics, 'savingsRate': savingsRate},
    );
  }
}
