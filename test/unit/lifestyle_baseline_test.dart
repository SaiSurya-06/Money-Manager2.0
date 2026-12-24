import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/models/transaction.dart';
import 'package:money_manager/pages/analytics/widgets/lifestyle_inflation_tab.dart';

/// AN-04: a Lifestyle baseline leaves out the months before the ledger's first entry, so a new
/// user is not shown +100% or +200% creep against months that were never recorded.
/// Fixed dates and disposable INR data, in rupees.
void main() {
  final now = DateTime(2026, 12, 24);
  final previousMonth = [DateTime(2026, 11)];
  final sameMonthLastYear = [DateTime(2025, 12)]; // also the end of the yearly view's baseline
  final threeMonths = [DateTime(2026, 11), DateTime(2026, 10), DateTime(2026, 9)];

  Transaction spend(int id, double amount, DateTime date) => Transaction(
      id: id, accountId: 1, categoryId: 1, title: 'UAT_Dining', amount: amount, type: 'expense',
      date: date, isPrivate: false, createdAt: date);

  test('a user since November is compared with November only, not with empty months', () {
    final first = DateTime(2026, 11, 1);
    final rows = [
      spend(1, 15000, first), spend(2, 15000, DateTime(2026, 11, 20)), // 30,000 on 1-24 Nov
      spend(3, 15000, DateTime(2026, 12, 2)), spend(4, 15000, DateTime(2026, 12, 20)), // 30,000 on 1-24 Dec
    ];
    final kept = lifestyleBaselineMonths(threeMonths, now, first);
    expect(kept, [DateTime(2026, 11)]);
    final average = kept.fold(0.0,
            (sum, m) => sum + lifestyleSpendIn(rows, 1, now, m.year, m.month, wholeYear: false)) / kept.length;
    expect(average, 30000, reason: 'the same 30,000 as December: 0%, not +200% against 10,000');
    expect(lifestyleBaselineMonths(previousMonth, now, first), previousMonth);
    expect(lifestyleBaselineMonths(sameMonthLastYear, now, first), isEmpty,
        reason: 'Not enough history, not +100% against a December that was never recorded');
  });

  test('a baseline month counts once its compared days reach the first entry', () {
    final first = DateTime(2026, 11, 26);
    expect(lifestyleBaselineMonths(previousMonth, now, first), isEmpty, reason: '1-24 Nov holds nothing');
    expect(lifestyleBaselineMonths(previousMonth, DateTime(2026, 12, 27), first), previousMonth);
    // February is compared up to its last day when today is the 30th.
    expect(lifestyleBaselineMonths([DateTime(2027, 2)], DateTime(2027, 3, 30), DateTime(2027, 3, 1)), isEmpty);
    expect(lifestyleBaselineMonths([DateTime(2027, 2)], DateTime(2027, 3, 30), DateTime(2027, 2, 28)),
        [DateTime(2027, 2)]);
  });

  test('a ledger older than a year keeps every baseline month; an empty one has none', () {
    final first = DateTime(2025, 11, 10, 18, 30);
    expect(lifestyleBaselineMonths(sameMonthLastYear, now, first), sameMonthLastYear);
    expect(lifestyleBaselineMonths(threeMonths, now, first), threeMonths);
    expect(lifestyleBaselineMonths(threeMonths, now, null), isEmpty);
  });

  test('AN-15 each period is summed once for every category, with the same figures', () {
    Transaction row(int id, int cat, double amount, DateTime date, {String type = 'expense'}) => Transaction(
        id: id, accountId: 1, categoryId: cat, title: 'UAT_Spend$id', amount: amount, type: type,
        date: date, isPrivate: false, createdAt: date);
    final rows = [
      row(1, 1, 1200, DateTime(2026, 12, 3)),
      row(2, 1, 800, DateTime(2026, 12, 24)),
      row(3, 1, 500, DateTime(2026, 12, 25)), // after today's day: not compared yet
      row(4, 2, 25000, DateTime(2026, 12, 1)),
      row(5, 2, 9000, DateTime(2026, 12, 2), type: 'income'),
      row(6, 1, 700, DateTime(2026, 11, 20)),
      row(7, 2, 25000, DateTime(2025, 6, 1)),
    ];
    final december = lifestyleSpendByCategory(rows, now, 2026, 12, wholeYear: false);
    expect(december, {1: 2000.0, 2: 25000.0});
    expect(lifestyleSpendByCategory(rows, now, 2026, 0, wholeYear: true), {1: 2700.0, 2: 25000.0});
    for (final cat in [1, 2, 3]) {
      expect(december[cat] ?? 0.0, lifestyleSpendIn(rows, cat, now, 2026, 12, wholeYear: false));
      expect(lifestyleSpendByCategory(rows, now, 2025, 0, wholeYear: true)[cat] ?? 0.0,
          lifestyleSpendIn(rows, cat, now, 2025, 0, wholeYear: true));
    }
  });
}
