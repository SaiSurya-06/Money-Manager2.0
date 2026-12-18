import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/models/transaction.dart';
import 'package:money_manager/pages/analytics/widgets/chart_data.dart';
import 'package:money_manager/pages/dashboard/widgets/calendar_widget.dart';
import 'package:money_manager/pages/dashboard/widgets/chart_section.dart';
import 'package:money_manager/pages/dashboard/widgets/combined_credit_card_sheet.dart';

/// Day 6 charts, calendar and credit card view (#51 #65 #105 #106) on disposable INR rows.
Transaction _tx(int id, DateTime date, double amount,
        {String type = 'expense', int account = 1, int? to, String? note}) =>
    Transaction(
      id: id,
      accountId: account,
      categoryId: 1,
      title: 'UAT_$id',
      amount: amount,
      type: type,
      date: date,
      note: note,
      transferToAccountId: to,
      isPrivate: false,
      createdAt: DateTime(2026, 1, 1),
    );

void main() {
  group('#51 credit card view', () {
    // The app saves a card payment as an expense with the card as its destination (No. 43).
    final payment = _tx(1, DateTime(2026, 12, 5), 5000, account: 2, to: 7);
    final noteOnlyPayment = _tx(4, DateTime(2026, 12, 5), 800, account: 2,
        note: 'Credit Card Payment to target account ID: 7 (Card). Dec');
    final purchase = _tx(2, DateTime(2026, 12, 6), 1200, account: 7);
    final other = _tx(3, DateTime(2026, 12, 7), 300, account: 2);

    test('a selected card lists its purchases and the payments made into it', () {
      expect(cardSheetShowsTransaction(payment, 7), isTrue);
      expect(cardSheetShowsTransaction(noteOnlyPayment, 7), isTrue);
      expect(cardSheetShowsTransaction(purchase, 7), isTrue);
      expect(cardSheetShowsTransaction(other, 7), isFalse);
    });

    test('the month list holds purchases and payments into the cards, once each', () {
      final rows = cardSheetMonthRows(
          [payment, noteOnlyPayment, purchase, other], {7}, DateTime(2026, 12, 1), null);
      expect(rows.map((t) => t.id), unorderedEquals([1, 4, 2]));
      expect(cardSheetMonthRows([payment], {7}, DateTime(2026, 11, 1), null), isEmpty);
    });

    test('with no card selected every row stays', () {
      expect([payment, purchase, other].every((t) => cardSheetShowsTransaction(t, null)), isTrue);
    });
  });

  group('#65 charts', () {
    test('heatmap cells carry real dates under the right weekday', () {
      // 1 December 2026 is a Tuesday, so the first row starts with one blank.
      final weeks = heatmapWeeks([_tx(1, DateTime(2026, 12, 17), 209.40), _tx(2, DateTime(2026, 12, 17), 0.6)], DateTime(2026, 12, 15));
      expect(weeks.first.first.day, isNull);
      expect(weeks.first[1].day, 1);
      final day17 = weeks.expand((w) => w).firstWhere((c) => c.day == 17);
      expect(day17.amount, closeTo(210.0, 1e-9));
      expect(weeks.indexWhere((w) => w.any((c) => c.day == 17)), 2);
      expect(weeks.expand((w) => w).where((c) => c.day != null).length, 31);
      // 17 December 2026 is a Thursday.
      expect(weeks[2].indexWhere((c) => c.day == 17), 3);
    });

    test('income, transfers and other months are not counted', () {
      final weeks = heatmapWeeks([
        _tx(1, DateTime(2026, 12, 3), 500, type: 'income'),
        _tx(2, DateTime(2026, 11, 3), 500),
      ], DateTime(2026, 12, 1));
      expect(weeks.expand((w) => w).every((c) => c.amount == 0), isTrue);
    });

    test('remaining categories are grouped as Other', () {
      final sorted = [for (var i = 0; i < 7; i++) MapEntry('c$i', 100.0 - i)];
      final grouped = topWithOther(sorted);
      expect(grouped.length, 5);
      expect(grouped.last.key, 'Other categories');
      expect(grouped.last.value, closeTo(96 + 95 + 94, 1e-9));
      expect(topWithOther(sorted.take(3).toList()).length, 3);
    });

    test('weekday bars scale to the data, in any currency', () {
      expect(barFraction(50000, 50000), 1.0);
      expect(barFraction(25000, 50000), 0.5);
      expect(barFraction(0, 0), 0);
    });

    test('every visible filter is wired: the unused date range is gone', () {
      expect(File('lib/pages/analytics/analytics_advanced_page.dart').readAsStringSync(), isNot(contains('_customRange')));
    });
  });

  group('#105 calendar bands', () {
    test('levels follow the month\'s busiest day, whatever the currency', () {
      for (final busiest in [500.0, 50000.0, 5000000.0]) {
        expect(calendarSpendLevel(0, busiest), 0);
        expect(calendarSpendLevel(busiest * 0.05, busiest), 1);
        expect(calendarSpendLevel(busiest * 0.2, busiest), 2);
        expect(calendarSpendLevel(busiest * 0.5, busiest), 3);
        expect(calendarSpendLevel(busiest * 0.7, busiest), 4);
        expect(calendarSpendLevel(busiest, busiest), 5);
      }
    });
  });

  group('#106 net worth chart', () {
    test('a line of negative values stays inside the axis', () {
      final b = netWorthChartBounds(-9000, -3000);
      expect(b.min, lessThan(-9000));
      expect(b.max, greaterThan(-3000));
    });

    test('a flat negative line is visible and positive ones keep a zero base', () {
      final flat = netWorthChartBounds(-500, -500);
      expect(flat.min, lessThan(-500));
      expect(flat.max, 0);
      final up = netWorthChartBounds(1000, 5000);
      expect((up.min, up.max > 5000), (0, true));
    });
  });

  test('#117 brand colours come from AppColors, not screen literals', () {
    final offenders = [
      for (final f in Directory('lib').listSync(recursive: true).whereType<File>())
        if (f.path.endsWith('.dart') &&
            !f.path.replaceAll('\\', '/').endsWith('theme/app_theme.dart') &&
            RegExp(r'Color\(0xFF(E53935|D4AF37|00E676|2ECC71|FFD700)\)').hasMatch(f.readAsStringSync()))
          f.path,
    ];
    expect(offenders, isEmpty);
  });

  test('#118 no screen names a font that is not bundled', () {
    final offenders = [
      for (final f in Directory('lib').listSync(recursive: true).whereType<File>())
        if (f.path.endsWith('.dart') && RegExp(r"fontFamily: '(Inter|Roboto)'").hasMatch(f.readAsStringSync())) f.path,
    ];
    expect(offenders, isEmpty);
  });
}
