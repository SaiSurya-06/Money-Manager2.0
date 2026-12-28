import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/core/analytics/advanced_analytics_queries.dart';

import 'real_ledger_support.dart';

/// Advanced Analytics year on year on the shipped ledger, invented INR data in paise (AN-03).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late RealLedger ledger;
  late int bank, category;

  setUp(() async {
    ledger = await RealLedger.open();
    bank = await ledger.account('UAT_Bank');
    category = await ledger.expenseCategory();
  });

  tearDown(() => ledger.dispose());

  List<int> spent(List<Map<String, dynamic>> rows) => [for (final r in rows) r['expense_minor'] as int];

  test('while December runs, earlier Decembers count the same days only', () async {
    for (final year in [2024, 2025]) {
      await ledger.entry(bank, category, 'expense', 750000, date: '$year-12-03');
      await ledger.entry(bank, category, 'expense', 3750000, date: '$year-12-20');
    }
    await ledger.entry(bank, category, 'expense', 750000, date: '2026-12-05');
    await ledger.entry(bank, category, 'expense', 2000000, date: '2026-12-28'); // rent entered ahead

    final running = await AdvancedAnalyticsQueries.yearOnYear(ledger.db, 2026, 12, today: DateTime(2026, 12, 5));
    expect(spent(running), [750000, 750000, 750000], reason: 'this year is counted to today too');

    final over = await AdvancedAnalyticsQueries.yearOnYear(ledger.db, 2026, 12, today: DateTime(2027, 1, 2));
    expect(spent(over), [4500000, 4500000, 2750000], reason: 'a month that is over is compared whole');
  });

  test('on 29 February an earlier February is counted to its last day', () async {
    await ledger.entry(bank, category, 'expense', 100000, date: '2027-02-28');
    final rows = await AdvancedAnalyticsQueries.yearOnYear(ledger.db, 2028, 2, today: DateTime(2028, 2, 29));
    expect(spent(rows), [0, 100000, 0]);
  });
}
