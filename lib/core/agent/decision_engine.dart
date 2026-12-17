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

    String money(num v) => CoachingEngine.money(v);
    final balance = context.rawData.netWorth;
    final expense = (context.metrics['totalExpense'] as num? ?? 0).toDouble();
    final period = context.rawData.period;

    final DecisionResult result;
    if (balance < price) {
      result = answer(
        'No. A purchase of ${money(price)} is more than your recorded net worth of ${money(balance)}.',
        'You would need ${money(price - balance)} more.',
      );
    } else if (expense <= 0) {
      result = answer(
        'A purchase of ${money(price)} is within your recorded net worth of ${money(balance)}.',
        'No spending is recorded for $period, so I cannot tell whether an emergency reserve would remain.',
      );
    } else {
      final reserve = expense * 3;
      result = balance >= price + reserve
          ? answer(
              'Yes, you can comfortably afford this purchase of ${money(price)}.',
              'A reserve of three times your spending in $period (${money(reserve)}) would remain, with ${money(balance - price - reserve)} on top.',
              comfortable: true,
            )
          : answer(
              'You have enough for ${money(price)}, but less than three times your spending in $period (${money(reserve)}) would be left.',
              'You would have ${money(balance - price)} left. Saving another ${money(price + reserve - balance)} first would keep that reserve.',
            );
    }

    return context.copyWith(decision: result);
  }
}
