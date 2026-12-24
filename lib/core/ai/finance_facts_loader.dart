import 'dart:math' as math;

import 'package:sqflite_common/sqlite_api.dart' show DatabaseExecutor;

import '../finance/ledger_rules.dart';
import '../finance/net_worth.dart';
import 'finance_facts.dart';

/// Reads the user's figures for their own AI. Only called when the user asks
/// a question with sharing on; the result goes to the AI service they
/// connected and is never logged or stored.
///
/// Sent: balances, debts, goals, this month's budgets, recurring rules, income
/// and spending per month and per category for recent months, and recent
/// records. Never sent: notes, tags, the profile, the PIN or the key. A record
/// marked Private counts in totals, and on its own is sent as its amount only.
class FinanceFactsLoader {
  FinanceFactsLoader._();

  static const _monthsBack = 6;
  static const _recentDays = 60;
  static const _recentCap = 60;

  static Future<Map<String, Object?>> load(DatabaseExecutor db, {DateTime? today, String currency = 'INR'}) async {
    final now = today ?? DateTime.now();
    final from = FinanceFacts.monthKey(DateTime(now.year, now.month - _monthsBack));
    final rupees = FinanceFacts.rupees;
    String day(DateTime d) => d.toIso8601String().substring(0, 10);
    // A record dated after today has not happened yet: no total, month or recent record holds it.
    final tomorrow = day(DateTime(now.year, now.month, now.day + 1));

    final firstRow = (await db.rawQuery('SELECT MIN(date) AS d FROM transaction_log')).first['d'] as String?;
    final firstRecord = firstRow == null || firstRow.length < 10 ? null : DateTime.tryParse(firstRow.substring(0, 10));

    final monthRows = await db.rawQuery('''
      SELECT strftime('%Y-%m', r.date) AS m,
        COALESCE(SUM(CASE WHEN ${LedgerRules.income('r')} THEN r.amount_minor END), 0) AS income,
        COALESCE(SUM(CASE WHEN ${LedgerRules.spending('r')} THEN r.amount_minor END), 0) AS spent
      FROM ${LedgerRules.totalRows} r
      WHERE r.date >= ? AND r.date < ?
      GROUP BY m ORDER BY m
    ''', ['$from-01', tomorrow]);
    final months = [
      for (final r in monthRows) MonthTotals(r['m'] as String, r['income'] as int, r['spent'] as int)
    ];

    final categoryRows = await db.rawQuery('''
      SELECT strftime('%Y-%m', r.date) AS m, r.type AS type, COALESCE(c.name, 'Uncategorised') AS category,
        SUM(r.amount_minor) AS total
      FROM ${LedgerRules.categoryRows} r LEFT JOIN category c ON c.id = r.category_id
      WHERE r.is_internal = 0 AND r.type IN ('expense', 'income') AND r.date >= ? AND r.date < ?
      GROUP BY m, r.type, category ORDER BY m, total DESC
    ''', ['${FinanceFacts.monthKey(DateTime(now.year, now.month - 2))}-01', tomorrow]);
    final byMonth = <String, Map<String, Map<String, double>>>{};
    for (final r in categoryRows) {
      final kind = r['type'] == 'income' ? 'income_by_category' : 'spending_by_category';
      byMonth.putIfAbsent(r['m'] as String, () => {}).putIfAbsent(kind, () => {})[r['category'] as String] =
          rupees(r['total'] as int);
    }

    // Last month from the 1st through today's day (or its own last day), to set this month against.
    final lastStart = DateTime(now.year, now.month - 1);
    final sameDays = [
      day(lastStart),
      day(DateTime(lastStart.year, lastStart.month, math.min(now.day, DateTime(now.year, now.month, 0).day) + 1)),
    ];
    final sameTotals = (await db.rawQuery('''
      SELECT COALESCE(SUM(CASE WHEN ${LedgerRules.income('r')} THEN r.amount_minor END), 0) AS income,
        COALESCE(SUM(CASE WHEN ${LedgerRules.spending('r')} THEN r.amount_minor END), 0) AS spent
      FROM ${LedgerRules.totalRows} r WHERE r.date >= ? AND r.date < ?
    ''', sameDays)).first;
    final sameCategories = await db.rawQuery('''
      SELECT COALESCE(c.name, 'Uncategorised') AS category, SUM(r.amount_minor) AS total
      FROM ${LedgerRules.categoryRows} r LEFT JOIN category c ON c.id = r.category_id
      WHERE ${LedgerRules.spending('r')} AND r.date >= ? AND r.date < ?
      GROUP BY category ORDER BY total DESC
    ''', sameDays);

    final worth = await NetWorth.load(db);
    final debts = [
      for (final d in worth.debts)
        if (d.balanceMinorUnits <= 0)
          {'name': d.name, 'type': d.type, 'status': 'paid off'}
        else
          {
            'name': d.name,
            'type': d.type,
            'balance': d.balance,
            'interest_rate_percent_per_year': d.interestRate,
            'monthly_payment': d.monthlyPayment,
            'months_to_pay_off': d.monthsToPayoff < 0 ? 'never at this payment' : d.monthsToPayoff,
          }
    ];
    // A paid-off debt asks for nothing more. A payment on a debt linked to an active account is
    // recorded as a transfer, so average spending leaves it out.
    final open = [for (final d in worth.debts) if (d.balanceMinorUnits > 0) d];
    final activeAccounts = {for (final a in worth.accounts) a.id};
    final debtPayments = open.fold<int>(0, (s, d) => s + d.monthlyPaymentMinorUnits);
    final debtPaymentsOutsideSpending = open
        .where((d) => activeAccounts.contains(d.linkedAccountId))
        .fold<int>(0, (s, d) => s + d.monthlyPaymentMinorUnits);

    var goalsNeed = 0;
    final goals = <Map<String, Object?>>[];
    for (final g in worth.goals) {
      final left = g.targetAmountMinorUnits - g.currentAmountMinorUnits;
      int? perMonth;
      final due = g.targetDate;
      if (left > 0 && due != null && due.isAfter(now)) {
        final monthsLeft = (due.year - now.year) * 12 + due.month - now.month;
        perMonth = left ~/ (monthsLeft < 1 ? 1 : monthsLeft);
        goalsNeed += perMonth;
      }
      goals.add({
        'name': g.name,
        'target': g.targetAmount,
        'saved': g.currentAmount,
        'target_date': due == null ? null : FinanceFacts.monthKey(due),
        'saving_needed_per_month': perMonth == null ? null : rupees(perMonth),
      });
    }

    final budgets = await db.rawQuery('''
      SELECT c.name AS category, b.limit_amount AS limit_amount,
        COALESCE((SELECT SUM(r.amount_minor) FROM ${LedgerRules.categoryRows} r
          WHERE ${LedgerRules.budgetSpending('r')} AND r.category_id = b.category_id
            AND r.date >= b.month || '-01' AND r.date < date(b.month || '-01', '+1 month')), 0) AS spent
      FROM budget b JOIN category c ON b.category_id = c.id
      WHERE b.month = ?
    ''', [FinanceFacts.monthKey(now)]);

    final rules = await db.rawQuery('''
      SELECT title, ${LedgerRules.amountMinorSql('t')} AS amount_minor, type, recurrence, note,
        transfer_to_account_id, is_private
      FROM transaction_log t
      WHERE parent_id IS NULL AND type IN ('expense', 'income')
        AND recurrence != 'none' AND recurrence_template_id IS NULL
        AND (recurrence_end_date IS NULL OR date(recurrence_end_date) >= date(?))
      ORDER BY title
    ''', [now.toIso8601String().substring(0, 10)]);
    var billsPerMonth = 0;
    final recurring = <Map<String, Object?>>[];
    for (final r in rules) {
      if (LedgerRules.isInternal(r['type'] as String, r['transfer_to_account_id'] as int?, r['note'] as String?)) {
        continue;
      }
      final monthly = FinanceFacts.monthlyMinor(r['amount_minor'] as int, r['recurrence'] as String);
      if (r['type'] == 'expense') billsPerMonth += monthly;
      recurring.add({
        'title': r['is_private'] == 1 ? 'Private record' : r['title'],
        'type': r['type'],
        'amount': rupees(r['amount_minor'] as int),
        'repeats': r['recurrence'],
        'per_month': rupees(monthly),
      });
    }

    final recent = await db.rawQuery('''
      SELECT r.title AS title, r.is_private AS is_private, r.type AS type, substr(r.date, 1, 10) AS day,
        r.amount_minor AS amount_minor, COALESCE(c.name, 'Uncategorised') AS category, a.name AS account
      FROM ${LedgerRules.totalRows} r
        LEFT JOIN category c ON c.id = r.category_id
        LEFT JOIN account a ON a.id = r.account_id
      WHERE r.is_internal = 0 AND r.type IN ('expense', 'income') AND r.date >= ? AND r.date < ?
      ORDER BY r.date DESC, r.id DESC
      LIMIT $_recentCap
    ''', [now.subtract(const Duration(days: _recentDays)).toIso8601String().substring(0, 10), tomorrow]);

    return {
      'currency': currency,
      'summary': FinanceFacts.summary(
        today: now,
        firstRecord: firstRecord,
        months: months,
        billsPerMonthMinor: billsPerMonth,
        goalsPerMonthMinor: goalsNeed,
        debtPaymentsPerMonthMinor: debtPayments,
        debtPaymentsOutsideSpendingMinor: debtPaymentsOutsideSpending,
        lastMonthSameDays:
            MonthTotals(FinanceFacts.monthKey(lastStart), sameTotals['income'] as int, sameTotals['spent'] as int),
        lastMonthSameDaysByCategory: {
          for (final r in sameCategories) r['category'] as String: rupees(r['total'] as int),
        },
      ),
      'net_worth': rupees(worth.minor),
      'accounts': [
        for (final a in worth.accounts) {'name': a.name, 'type': a.type, 'balance': a.balance}
      ],
      'months': [
        for (final m in months)
          {
            'month': m.month,
            'income': rupees(m.incomeMinor),
            'spending': rupees(m.spentMinor),
            ...?byMonth[m.month],
          }
      ],
      'budgets_this_month': [
        for (final b in budgets)
          {'category': b['category'], 'limit': b['limit_amount'], 'spent': rupees(b['spent'] as int)}
      ],
      'goals': goals,
      'debts': debts,
      'recurring': recurring,
      'recent_records': [
        for (final r in recent)
          // A record marked Private is sent as its amount only, as the Connect screen says.
          if (r['is_private'] == 1)
            {'title': 'Private record', 'type': r['type'], 'amount': rupees(r['amount_minor'] as int)}
          else
            {
              'date': r['day'],
              'type': r['type'],
              'title': r['title'],
              'amount': rupees(r['amount_minor'] as int),
              'category': r['category'],
              'account': r['account'],
            }
      ],
    };
  }
}
