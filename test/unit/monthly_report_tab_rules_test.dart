import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/core/analytics/monthly_report_generator.dart';

import 'real_ledger_support.dart';

/// The Analytics Monthly Reports tab (A11, MR-13, engines V3). Disposable INR data, in paise.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the tab opens on the newest month that is not after today', () {
    final today = DateTime(2026, 12, 24);
    expect(MonthlyReportGenerator.openingMonth(['2027-03', '2027-01', '2026-12', '2026-11'], today), '2026-12');
    expect(MonthlyReportGenerator.openingMonth(['2027-01', '2026-10'], today), '2026-10');
    expect(MonthlyReportGenerator.openingMonth(['2027-03'], today), '2027-03', reason: 'only entries dated ahead');
  });

  group('savings advice for a month that is still running', () {
    late RealLedger ledger;
    late int bank, rent;
    setUp(() async {
      ledger = await RealLedger.open();
      bank = await ledger.account('UAT_Bank');
      Future<int> category(String name) async =>
          (await ledger.db.query('category', where: 'name = ?', whereArgs: [name], limit: 1)).first['id']! as int;
      final salary = await category('Salary');
      rent = await category('Rent');
      // A salary of 80,000 on the 28th and 44,000 spent in each of three finished months.
      for (final month in ['2026-08', '2026-09', '2026-10']) {
        await ledger.entry(bank, salary, 'income', 8000000, date: '$month-28');
        await ledger.entry(bank, rent, 'expense', 4400000, date: '$month-05');
      }
    });
    tearDown(() => ledger.dispose());

    Future<List<String>> advice(int spentMinor, DateTime today) async {
      await ledger.entry(bank, rent, 'expense', spentMinor, date: '2026-11-05');
      return (await MonthlyReportGenerator.generateReportForMonth('2026-11', const [], 'INR', now: today))
          .suggestions;
    }

    test('gives no savings verdict before payday', () async {
      final suggestions = await advice(2000000, DateTime(2026, 11, 10));
      expect(suggestions.where((s) => s.contains('DEFICIT') || s.contains('SAVINGS')), isEmpty);
    });

    test('still warns once spending has passed the usual income', () async {
      expect((await advice(9000000, DateTime(2026, 11, 10))).any((s) => s.contains('CRITICAL DEFICIT')), isTrue);
    });

    test('calls a finished month with spending and no income a deficit', () async {
      expect((await advice(2000000, DateTime(2026, 12, 24))).any((s) => s.contains('CRITICAL DEFICIT')), isTrue);
    });
  });
}
