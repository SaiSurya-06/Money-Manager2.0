import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/core/utils/currency_formatter.dart';

void main() {
  group('BUG-002 compact currency (Indian K / L / Cr)', () {
    const cases = <int, String>{
      0: '₹0',
      5000: '₹50',
      10000: '₹100',
      99900: '₹999',
      100000: '₹1K',
      130000: '₹1.3K',
      150000: '₹1.5K',
      1000000: '₹10K',
      2500000: '₹25K',
      10000000: '₹1L',
      15000000: '₹1.5L',
      100000000: '₹10L',
      1000000000: '₹1Cr',
      -130000: '-₹1.3K',
      // rounding boundaries
      99950: '₹1K', // 999.50 rounds half-up to 1,000
      99940: '₹999',
      9995000: '₹1L', // 99,950 -> promoted, never "100K"
      999499900: '₹1Cr',
      99999000: '₹10L',
      -20: '₹0', // -0.20 rounds to zero without a sign
    };
    cases.forEach((minor, expected) {
      test('$minor paise -> $expected', () {
        expect(CurrencyFormatter.formatCompactMinorUnits(minor, 'INR'), expected);
      });
    });

    test('non-Indian currencies use K / M / B', () {
      expect(CurrencyFormatter.formatCompactMinorUnits(130000, 'USD'), '\$1.3K');
      expect(CurrencyFormatter.formatCompactMinorUnits(250000000, 'USD'), '\$2.5M');
      expect(CurrencyFormatter.formatCompactMinorUnits(120000000000, 'USD'), '\$1.2B');
    });

    test('never emits the ICU "T" thousands label', () {
      for (var minor = 100000; minor < 10000000; minor += 123457) {
        expect(CurrencyFormatter.formatCompactMinorUnits(minor, 'INR'), isNot(contains('T')));
      }
    });
  });
}
