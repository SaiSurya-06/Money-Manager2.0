import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/core/services/blueprint_pdf_service.dart';

/// Budgeting Blueprint checks on invented INR figures (major units).
void main() {
  String money(double v) => 'Rs ${v.toStringAsFixed(0)}';

  BlueprintFigures figures({required double fixed, required double goal}) => BlueprintFigures(
        strategy: 'UAT_50/30/20 Rule', income: 50000, fixedExpenses: fixed, savingsGoal: goal,
        targetNeeds: 25000, targetWants: 15000, targetSavings: 10000,
        actualNeedsAvg: 0, actualWantsAvg: 0,
      );

  group('BP-3 fixed costs and savings goal against the plan shares', () {
    test('fixed costs above the Needs share and a goal above the Savings share are both named', () {
      final warnings = figures(fixed: 40000, goal: 15000).shareWarnings(money);
      expect(warnings, hasLength(2));
      expect(warnings[0], contains("Your fixed costs (Rs 40000) are above this plan's Needs share (Rs 25000)"));
      expect(warnings[1], "Your savings goal (Rs 15000) is above this plan's Savings share (Rs 10000).");
    });

    test('figures within the shares give no warning', () {
      expect(figures(fixed: 25000, goal: 10000).shareWarnings(money), isEmpty);
    });
  });
}
