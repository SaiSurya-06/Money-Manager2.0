import 'package:sqflite/sqflite.dart' show DatabaseExecutor;
import '../finance/ledger_rules.dart';
import '../utils/date_helpers.dart';

/// The three Advanced Analytics queries (More > Advanced Analytics). They are
/// built from the shared ledger fragments, so a split counts once and card
/// payments and transfers are never spending (Audit v2 #8). Amounts are paise.
class AdvancedAnalyticsQueries {
  AdvancedAnalyticsQueries._();

  /// 'yyyy-MM-dd' of the day after [day] of [year]-[month], or the 1st of the next month when that
  /// month is shorter: the end of a range that stops at [day].
  static String _dayAfter(int year, int month, int day) {
    final next = DateTime(year, month, day + 1);
    final end = next.month == month ? next : DateTime(year, month + 1);
    return '${end.year.toString().padLeft(4, '0')}-${end.month.toString().padLeft(2, '0')}-'
        '${end.day.toString().padLeft(2, '0')}';
  }

  /// Spending per category for [month] ('yyyy-MM'), largest first, up to [throughDay] of it when
  /// given. Person categories are left out, as in the dashboard's category list.
  static Future<List<Map<String, dynamic>>> categorySpending(DatabaseExecutor db, String month, {int? throughDay}) {
    final range = DateHelpers.monthRange(month);
    if (throughDay != null) {
      final start = DateHelpers.parseMonthString(month);
      range[1] = _dayAfter(start.year, start.month, throughDay);
    }
    return db.rawQuery('''
      SELECT c.name AS name, c.color AS color, SUM(r.amount_minor) AS total_minor
      FROM ${LedgerRules.categoryRows} r
      INNER JOIN category c ON r.category_id = c.id
      WHERE ${LedgerRules.spending('r')} AND r.date >= ? AND r.date < ? AND c.type != 'person'
      GROUP BY r.category_id
      ORDER BY total_minor DESC
    ''', range);
  }

  /// Compare tab: two months side by side. While [month1] is still running on [today], both count
  /// only up to today's day of the month, so 1-5 December is not set against all of November and a
  /// bill entered ahead is not counted yet (AN-03), as on the year on year tab.
  static Future<Map<String, List<Map<String, dynamic>>>> periodComparison(
      DatabaseExecutor db, String month1, String month2, {DateTime? today}) async {
    final now = today ?? DateTime.now();
    final day = month1 == DateHelpers.toMonthString(now) ? now.day : null;
    return {
      'period1': await categorySpending(db, month1, throughDay: day),
      'period2': await categorySpending(db, month2, throughDay: day),
    };
  }

  /// Year-on-year tab: income and spending of [month] (1-12) for [year] and the two years before,
  /// oldest first. Totals match the dashboard (person categories included, as there). While that
  /// month is still running on [today], every year counts only the same days, up to today's day
  /// of the month, so 1-5 December is not set against whole Decembers and a bill entered ahead
  /// is not set against a year without it (AN-03), as on the Trend Analytics card.
  static Future<List<Map<String, dynamic>>> yearOnYear(DatabaseExecutor db, int year, int month,
      {DateTime? today}) async {
    final now = today ?? DateTime.now();
    final running = now.year == year && now.month == month;
    final data = <Map<String, dynamic>>[];
    for (var offset = 2; offset >= 0; offset--) {
      final y = year - offset;
      final range = DateHelpers.monthRange('$y-${month.toString().padLeft(2, '0')}');
      if (running) range[1] = _dayAfter(y, month, now.day);
      final rows = await db.rawQuery('''
        SELECT
          COALESCE(SUM(CASE WHEN ${LedgerRules.income('r')} THEN r.amount_minor END), 0) AS income_minor,
          COALESCE(SUM(CASE WHEN ${LedgerRules.spending('r')} THEN r.amount_minor END), 0) AS expense_minor
        FROM ${LedgerRules.totalRows} r
        WHERE r.date >= ? AND r.date < ?
      ''', range);
      final income = (rows.first['income_minor'] as num).toInt();
      final expense = (rows.first['expense_minor'] as num).toInt();
      data.add({
        'year': y.toString(),
        'month': month,
        'income_minor': income,
        'expense_minor': expense,
        'income': income / 100,
        'expenses': expense / 100,
        'net': (income - expense) / 100,
      });
    }
    return data;
  }

  /// Category timeline tab: monthly spending per category for the six months up to and including [now]'s month.
  static Future<List<Map<String, dynamic>>> categoryTimeline(DatabaseExecutor db, DateTime now) {
    final start = DateTime(now.year, now.month - 5, 1);
    String ym(DateTime d) => '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}';
    return db.rawQuery('''
      SELECT c.id AS id, c.name AS name, c.color AS color, substr(r.date, 1, 7) AS month,
             SUM(r.amount_minor) AS total_minor
      FROM ${LedgerRules.categoryRows} r
      INNER JOIN category c ON r.category_id = c.id
      WHERE ${LedgerRules.spending('r')} AND r.date >= ? AND r.date < ? AND c.type != 'person'
      GROUP BY c.id, month
      ORDER BY month ASC
    ''', [DateHelpers.monthRange(ym(start)).first, DateHelpers.monthRange(ym(now)).last]);
  }
}
