import 'coaching_engine.dart';
import 'financial_brain.dart';
import 'planner.dart';

class DecisionResult {
  final bool isDecisionQuery;
  final String decisionText;
  final String recommendationText;
  final double purchaseAmount;
  final bool isComfortable;

  DecisionResult({
    required this.isDecisionQuery,
    required this.decisionText,
    required this.recommendationText,
    required this.purchaseAmount,
    this.isComfortable = false,
  });

  factory DecisionResult.empty() {
    return DecisionResult(
      isDecisionQuery: false,
      decisionText: '',
      recommendationText: '',
      purchaseAmount: 0.0,
    );
  }
}

class DecisionEngine implements FinancialEngine {
  @override
  Future<FinancialContext> execute(FinancialContext context) async {
    final plan = context.plan;
    if (plan.intent != 'decision') {
      return context.copyWith(decision: DecisionResult.empty());
    }

    final price = AssistantAmounts.price(context.query) ?? plan.minAmount ?? plan.maxAmount ?? 0.0;

    DecisionResult answer(String text, String recommendation, {bool comfortable = false}) =>
        DecisionResult(
          isDecisionQuery: true,
          decisionText: text,
          recommendationText: recommendation,
          purchaseAmount: price,
          isComfortable: comfortable,
        );

    if (price <= 0) {
      return context.copyWith(
        decision: answer(
          "I couldn't identify the price of the item you want to purchase.",
          'Please ask again and include the price.',
        ),
      );
    }

    String money(int minor) => CoachingEngine.money(minor / 100);
    // Spendable money: active accounts other than cards (a card balance is debt)
    // and investments. Net worth also counts goal money, which is not spendable.
    final spendable = context.rawData.balances
        .where((b) => b['type'] != 'Credit Card' && b['type'] != 'Investment')
        .fold<int>(0, (sum, b) => sum + (((b['balance'] as num?) ?? 0) * 100).round());
    final priceMinor = (price * 100).round();
    // Typical spending is the average of the full months before the period, not
    // the part of this month that has passed.
    final months = context.rawData.fullMonthSpendMinor;
    final averageMinor = months.isEmpty ? 0 : (months.fold<int>(0, (a, b) => a + b) + months.length ~/ 2) ~/ months.length;
    final reserveMinor = averageMinor * 3;

    final DecisionResult result;
    if (spendable < priceMinor) {
      result = answer(
        'No. A purchase of ${money(priceMinor)} is more than your spendable balance of ${money(spendable)}.',
        'You would need ${money(priceMinor - spendable)} more.',
      );
    } else if (averageMinor <= 0) {
      result = answer(
        'A purchase of ${money(priceMinor)} is within your spendable balance of ${money(spendable)}.',
        'No spending is recorded in the full months before ${context.rawData.period}, so I cannot tell whether an emergency reserve would remain.',
      );
    } else {
      final span = '${months.length} full ${months.length == 1 ? 'month' : 'months'}';
      result = spendable >= priceMinor + reserveMinor
          ? answer(
              'Yes, you can comfortably afford this purchase of ${money(priceMinor)} from your spendable balance of ${money(spendable)}.',
              'A reserve of three times your average monthly spending (${money(averageMinor)} over $span, so ${money(reserveMinor)}) would remain, with ${money(spendable - priceMinor - reserveMinor)} on top.',
              comfortable: true,
            )
          : answer(
              'You have enough for ${money(priceMinor)}, but less than three times your average monthly spending (${money(reserveMinor)}) would be left.',
              'You would have ${money(spendable - priceMinor)} left. Saving another ${money(priceMinor + reserveMinor - spendable)} first would keep that reserve.',
            );
    }

    return context.copyWith(decision: result);
  }
}
