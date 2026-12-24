import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/models/savings_goal.dart';
import 'package:money_manager/providers/analytics_provider.dart';

/// AN-04: the goal edit sheet's monthly saving is the one the goal cards project with: the last
/// three counted finished months, not the running month or months before the first record.
/// Disposable INR data, in rupees.
void main() {
  MonthlyComparison m(String month, double income, double expense) =>
      MonthlyComparison(month: month, income: income, expense: expense);

  test('months before the first salary and the running month are not savings of zero', () {
    // Jul-Sep before the first record, then Rs 1,00,000 in and Rs 80,000 out each month.
    final completed = [m('Jul', 0, 0), m('Aug', 0, 0), m('Sep', 0, 0), m('Oct', 100000, 80000), m('Nov', 100000, 80000)];
    final monthlyData = [...completed, m('Dec', 0, 40000)]; // salary not in yet
    expect(goalSavingsVelocity(completed, monthlyData), 20000,
        reason: 'not (20,000 + 20,000 - 40,000) / 3 = 0 with December counted');
  });

  test('the last three counted months are averaged', () {
    final completed = [m('Aug', 90000, 80000), m('Sep', 90000, 60000), m('Oct', 90000, 70000), m('Nov', 90000, 30000)];
    expect(goalSavingsVelocity(completed, [...completed, m('Dec', 0, 0)]), (30000 + 20000 + 60000) / 3);
  });

  test('in a first month the running month is read, and nothing gives 0', () {
    expect(goalSavingsVelocity(const [], [m('Dec', 60000, 25000)]), 35000);
    expect(goalSavingsVelocity(const [], const []), 0);
  });

  test('with two goals open, each gets half the saving, as on the goal cards', () {
    SavingsGoal g(String name, double target, double saved) =>
        SavingsGoal(name: name, targetAmount: target, currentAmount: saved,
            color: '4CAF50', icon: 'savings', createdAt: DateTime(2026, 1, 1));
    final completed = [m('Oct', 100000, 80000), m('Nov', 100000, 80000)];
    final velocity = goalSavingsVelocity(completed, [...completed, m('Dec', 0, 0)]);
    expect(velocity, 20000);
    final bike = g('UAT_Bike', 100000, 40000);
    final trip = g('UAT_Trip', 50000, 10000);
    final done = g('UAT_Phone', 30000, 30000);
    expect(goalShareOfSavings(velocity, [bike, trip, done]), 10000, reason: 'the reached goal takes no share');
    expect(goalShareOfSavings(velocity, [bike, done]), 20000);
    expect(goalShareOfSavings(velocity, const []), 20000);
  });
}
