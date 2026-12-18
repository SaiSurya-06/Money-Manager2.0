/// Shared input rules for money forms (Day 2: #47, #48, #46).
class InputRules {
  InputRules._();

  // The pattern caps an amount at 12 whole digits, far below 2^53 minor units.
  static final _amount = RegExp(r'^\d{1,12}(\.\d{1,2})?$');

  /// Error text for an amount field, or null when it is a valid money amount:
  /// digits with at most two decimals, above zero, capped.
  static String? amountError(String? text) {
    final value = (text ?? '').trim();
    if (value.isEmpty) return 'Please enter an amount';
    if (!_amount.hasMatch(value)) {
      return 'Enter digits with up to 2 decimals, for example 250.50';
    }
    if (minorUnits(value)! <= 0) return 'Amount must be greater than zero';
    return null;
  }

  static final _balance = RegExp(r'^-?\d{1,12}(\.\d{1,2})?$');

  /// Error text for an account balance: like an amount, but zero and a leading
  /// minus (money owed) are allowed.
  static String? balanceError(String? text) {
    final value = (text ?? '').trim();
    if (value.isEmpty) return 'Please enter a balance';
    if (!_balance.hasMatch(value)) {
      return 'Enter digits with up to 2 decimals, for example 250.50 (a minus sign means money owed)';
    }
    return null;
  }

  /// Exact minor units of a text that passed [amountError]; no floating point.
  static int? minorUnits(String? text) {
    final value = (text ?? '').trim();
    if (!_amount.hasMatch(value)) return null;
    final parts = value.split('.');
    final fraction = parts.length > 1 ? parts[1].padRight(2, '0') : '00';
    return int.parse(parts[0]) * 100 + int.parse(fraction);
  }

  /// Date picker limits that always contain [current], so a saved date outside
  /// the usual window can still be opened and edited.
  static ({DateTime first, DateTime last}) dateLimits(DateTime? current, {DateTime? today}) {
    final now = today ?? DateTime.now();
    var first = DateTime(now.year - 20);
    var last = DateTime(now.year + 20, 12, 31);
    if (current != null) {
      if (current.isBefore(first)) first = DateTime(current.year);
      if (current.isAfter(last)) last = DateTime(current.year, 12, 31);
    }
    return (first: first, last: last);
  }

  static final _generatedPrefix = RegExp(
      r'^(?:Transfer to target account ID|Credit Card payment to (?:target )?account ID):\s*\d+(?:\s*\(.*?\))?\.\s?',
      caseSensitive: false);

  /// The note as the user typed it: the generated destination prefix is removed.
  static String userNote(String? note) =>
      (note ?? '').replaceFirst(_generatedPrefix, '').trim();
}
