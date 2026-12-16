import 'money.dart';

class CurrencyFormatter {
  /// The active profile's currency, for text built far from any provider.
  /// Set by the app root whenever the profile changes (#44).
  static String displayCurrency = 'USD';

  static String get symbol => Money.getSymbol(displayCurrency);

  /// Amounts are stored as hundredths whatever the currency; this converts
  /// them to [currencyCode]'s own minor units (JPY and KRW have none) (#52).
  static int fromStored(int hundredths, String currencyCode) =>
      (hundredths * Money.factorFor(currencyCode) / 100).round();

  /// Rounds amount according to currency exponent.
  static double roundAmount(double amount, [String currencyCode = 'INR']) {
    return Money.fromMajorUnits(amount, currencyCode).toMajorUnits();
  }

  /// Formats major unit amount with the correct symbol and decimal digits according to currency rules.
  static String format(double amount, String currencyCode, {String? locale}) {
    return Money.fromMajorUnits(amount, currencyCode).format(locale: locale);
  }

  /// Formats exact integer minor units directly.
  static String formatMinorUnits(int minorUnits, String currencyCode, {String? locale}) {
    return Money.fromMinorUnits(minorUnits, currencyCode).format(locale: locale);
  }

  /// Compact display for tight spaces such as calendar cells, computed with
  /// integer arithmetic on exact minor units.
  ///
  /// INR uses Indian grouping (K, L, Cr): 1,300 -> ₹1.3K, 1,50,000 -> ₹1.5L,
  /// 1,00,00,000 -> ₹1Cr. Other currencies use K, M, B. Values that round up
  /// to the next unit are promoted (₹99,950 -> ₹1L, never "100K"). The
  /// authoritative stored amount is never changed.
  ///
  /// ICU's `en_IN` compact pattern labels thousands as "T", which is why a
  /// ₹1,300 spend used to render as "1.3T"; the locale is deliberately not
  /// used here.
  static String formatCompactMinorUnits(int minorUnits, String currencyCode) {
    final symbol = Money.getSymbol(currencyCode);
    final factor = Money.factorFor(currencyCode);
    final isIndian = currencyCode.toUpperCase() == 'INR';
    final units = isIndian
        ? const [(10000000, 'Cr'), (100000, 'L'), (1000, 'K')]
        : const [(1000000000, 'B'), (1000000, 'M'), (1000, 'K')];

    final absolute = minorUnits.abs();
    final wholeMajor = (absolute + factor ~/ 2) ~/ factor; // half-up
    var body = '$wholeMajor';
    if (wholeMajor >= 1000) {
      // Largest unit whose rounded value reaches 1.0 wins, which also
      // promotes e.g. 99,950 (99.95K) to 1L instead of printing "100K".
      for (final (size, suffix) in units) {
        final unitMinor = size * factor;
        final tenths = (absolute * 20 + unitMinor) ~/ (unitMinor * 2);
        if (tenths < 10) continue;
        final whole = tenths ~/ 10;
        final fraction = tenths % 10;
        body = '${fraction == 0 ? whole : '$whole.$fraction'}$suffix';
        break;
      }
    }
    final isZero = body == '0';
    return '${minorUnits < 0 && !isZero ? '-' : ''}$symbol$body';
  }

  /// Returns the currency symbol for the given currency code.
  static String getSymbol(String currencyCode) {
    return Money.getSymbol(currencyCode);
  }
}
