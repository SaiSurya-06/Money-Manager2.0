import '../../models/transaction.dart';
import 'ledger_rules.dart';

/// Income and spending for a set of rows, in paise. Every screen that adds up a
/// period from loaded transactions (Account Comparison, calendar, card usage)
/// calls this so it counts the same rows as the dashboard (Audit v2 #6, #36).
class PeriodTotals {
  const PeriodTotals(this.incomeMinor, this.expenseMinor);
  final int incomeMinor;
  final int expenseMinor;
  int get netMinor => incomeMinor - expenseMinor;

  static const zero = PeriodTotals(0, 0);

  static DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

  /// Totals for rows dated from [from] to [to], both days inclusive (a date
  /// range picker's end day is a whole day). [accountIds] limits to those accounts.
  /// Rows follow [LedgerRules.totalTransactions]: top-level, not internal moves.
  static PeriodTotals of(
    Iterable<Transaction> transactions, {
    required DateTime from,
    required DateTime to,
    Set<int>? accountIds,
  }) {
    final start = _day(from), end = _day(to);
    var income = 0, expense = 0;
    for (final t in LedgerRules.totalTransactions(transactions)) {
      final d = _day(t.date);
      if (d.isBefore(start) || d.isAfter(end)) continue;
      if (accountIds != null && !accountIds.contains(t.accountId)) continue;
      if (t.type == 'income') {
        income += t.amountMinorUnits;
      } else if (t.type == 'expense') {
        expense += t.amountMinorUnits;
      }
    }
    return PeriodTotals(income, expense);
  }

  /// The calendar month containing [day].
  static PeriodTotals ofMonth(Iterable<Transaction> transactions, DateTime day, {Set<int>? accountIds}) =>
      of(transactions,
          from: DateTime(day.year, day.month, 1),
          to: DateTime(day.year, day.month + 1, 0),
          accountIds: accountIds);

  /// Daily totals keyed 'yyyy-MM-dd' (the calendar).
  static Map<String, PeriodTotals> byDay(Iterable<Transaction> transactions) {
    final days = <String, PeriodTotals>{};
    for (final t in LedgerRules.totalTransactions(transactions)) {
      final key = t.date.toIso8601String().substring(0, 10);
      final cur = days[key] ?? zero;
      days[key] = t.type == 'income'
          ? PeriodTotals(cur.incomeMinor + t.amountMinorUnits, cur.expenseMinor)
          : t.type == 'expense'
              ? PeriodTotals(cur.incomeMinor, cur.expenseMinor + t.amountMinorUnits)
              : cur;
    }
    return days;
  }
}
