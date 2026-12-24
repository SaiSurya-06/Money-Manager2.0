import '../../models/transaction.dart';
import '../finance/ledger_rules.dart';

/// What spending may come to by the last day of [today]'s month, in paise: what is spent up to
/// today, plus the larger of what is already entered for later days and what the last three
/// earlier months with spending spent, on average, on the days still to come. A rent paid on the
/// 1st then counts once, not once for every day of the month (A1). Null when no earlier month has
/// spending, so the caller keeps its own estimate. [spends] are the date and paise of spending
/// rows from any month.
int? monthEndSpendMinor(Iterable<({DateTime date, int minor})> spends, DateTime today) {
  final month = today.year * 12 + today.month;
  final lastDay = DateTime(today.year, today.month + 1, 0).day;
  var throughToday = 0;
  var enteredLater = 0;
  final later = <int, int>{}; // earlier month -> what it spent on the days still to come
  for (final s in spends) {
    final m = s.date.year * 12 + s.date.month;
    final toCome = s.date.day > today.day && s.date.day <= lastDay;
    if (m == month) {
      if (toCome) {
        enteredLater += s.minor;
      } else {
        throughToday += s.minor;
      }
    } else if (m < month) {
      later[m] = (later[m] ?? 0) + (toCome ? s.minor : 0);
    }
  }
  if (later.isEmpty) return null;
  final recent = (later.keys.toList()..sort()).reversed.take(3).toList();
  final usual = (recent.fold<int>(0, (sum, m) => sum + later[m]!) / recent.length).round();
  return throughToday + (enteredLater > usual ? enteredLater : usual);
}

/// Date and paise of each spending entry in [rows]: every entry once, no internal moves.
List<({DateTime date, int minor})> spendingRows(List<Transaction> rows) => [
      for (final t in LedgerRules.totalTransactions(rows))
        if (t.type == 'expense') (date: t.date, minor: t.amountMinorUnits),
    ];
