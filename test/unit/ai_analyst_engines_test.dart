import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/core/analytics/ai_analyst.dart';
import 'package:money_manager/models/savings_goal.dart';
import 'package:money_manager/models/transaction.dart';

/// AiAnalyst behind the Analytics forecast, anomalies and goal timelines, on invented INR data
/// (engines pass 1).
void main() {
  group('A5 goal timelines share the monthly savings between open goals', () {
    final now = DateTime.now();
    final due = DateTime(now.year, now.month + 6, now.day);
    SavingsGoal goal(int id, double saved, double target, DateTime? date) => SavingsGoal(
        id: id, name: 'UAT_Goal$id', targetAmount: target, currentAmount: saved, targetDate: date,
        color: 'FFFFFF', icon: 'x', createdAt: DateTime(2026, 1, 1));

    test('two 60,000 goals on 15,000 a month get 7,500 each and are not on track', () {
      final projections = AiAnalyst.projectSavingsTimeline(
          [goal(1, 0, 60000, due), goal(2, 0, 60000, due)], 15000, const [15000, 15000, 15000]);
      for (final p in projections) {
        expect(p.monthsRemaining, closeTo(8, 1e-9));
        expect(p.status, 'Lagging');
        expect(p.probability, 0);
      }
    });

    test('a reached goal takes no share', () {
      final projections = AiAnalyst.projectSavingsTimeline(
          [goal(1, 0, 60000, due), goal(2, 50000, 50000, null)], 15000, const [15000, 15000, 15000]);
      expect(projections.first.monthsRemaining, closeTo(4, 1e-9));
      expect(projections.first.status, 'On Track');
      expect(projections.last.status, 'Achieved');
    });
  });

  group('A9 a spike is measured against the other entries of its weekday', () {
    final now = DateTime.now();
    var id = 0;
    List<Transaction> fiveSaturdays(double last) => [
          for (final (k, amount) in [(4, 350.0), (3, 520.0), (2, 610.0), (1, 480.0), (0, last)])
            Transaction(
                id: ++id, accountId: 1, categoryId: 3, title: 'UAT_FoodOrder', amount: amount, type: 'expense',
                date: DateTime(now.year, now.month, now.day - 7 * k), isPrivate: false, createdAt: now),
        ];

    test('a 15,000 order after four of about 500 is flagged, an 800 one is not', () {
      final flagged = AiAnalyst.detectAnomalies(fiveSaturdays(15000), {3: 'Food'}, 'INR');
      expect(flagged.map((a) => a.amount), [15000]);
      expect(flagged.single.averageAmount, closeTo(490, 1e-9));
      expect(AiAnalyst.detectAnomalies(fiveSaturdays(800), {3: 'Food'}, 'INR'), isEmpty);
    });
  });
}
