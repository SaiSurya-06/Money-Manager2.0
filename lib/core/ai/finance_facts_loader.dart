import 'dart:math' as math;

import 'package:sqflite_common/sqlite_api.dart' show DatabaseExecutor;

import '../../models/transaction.dart';
import '../analytics/recurrence_engine.dart';
import '../finance/ledger_rules.dart';
import '../finance/net_worth.dart';
import '../utils/currency_formatter.dart';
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

  /// The full months sent before this one: the most the averages can cover.
  static const monthsBack = 6;
  static const _recentDays = 60;
  static const _recentCap = 60;

  static String _day(DateTime d) => d.toIso8601String().substring(0, 10);

  /// [merchant], [category], [month] and [year] are what the question asks
  /// about, read on the phone; with them the facts also carry `asked_about`. [purchaseMinor] is the price in a
  /// purchase question; with it the summary also carries the app's yes or no.
  static Future<Map<String, Object?>> load(DatabaseExecutor db,
      {DateTime? today,
      String currency = 'INR',
      String? merchant,
      String? category,
      int? month,
      int? year,
      int? purchaseMinor}) async {
    final now = today ?? DateTime.now();
    final from = FinanceFacts.monthKey(DateTime(now.year, now.month - monthsBack));
    final rupees = FinanceFacts.rupees;
    // This month counts whole, as the Dashboard and budgets do; a later month is not sent, and the
    // projection and recent records stop at today.
    final tomorrow = _day(DateTime(now.year, now.month, now.day + 1));
    final nextMonth = _day(DateTime(now.year, now.month + 1));

    final firstRow = (await db.rawQuery('SELECT MIN(date) AS d FROM transaction_log')).first['d'] as String?;
    final firstRecord = firstRow == null || firstRow.length < 10 ? null : DateTime.tryParse(firstRow.substring(0, 10));

    final monthRows = await db.rawQuery('''
      SELECT strftime('%Y-%m', r.date) AS m,
        COALESCE(SUM(CASE WHEN ${LedgerRules.income('r')} THEN r.amount_minor END), 0) AS income,
        COALESCE(SUM(CASE WHEN ${LedgerRules.spending('r')} THEN r.amount_minor END), 0) AS spent,
        COALESCE(SUM(CASE WHEN ${LedgerRules.income('r')} AND r.date < ? THEN r.amount_minor END), 0) AS income_to_date,
        COALESCE(SUM(CASE WHEN ${LedgerRules.spending('r')} AND r.date < ? THEN r.amount_minor END), 0) AS spent_to_date
      FROM ${LedgerRules.totalRows} r
      WHERE r.date >= ? AND r.date < ?
      GROUP BY m ORDER BY m
    ''', [tomorrow, tomorrow, '$from-01', nextMonth]);
    final months = [
      for (final r in monthRows) MonthTotals(r['m'] as String, r['income'] as int, r['spent'] as int)
    ];
    final thisMonth = monthRows.where((r) => r['m'] == FinanceFacts.monthKey(now)).firstOrNull;

    final categoryRows = await db.rawQuery('''
      SELECT strftime('%Y-%m', r.date) AS m, r.type AS type, COALESCE(c.name, 'Uncategorised') AS category,
        SUM(r.amount_minor) AS total
      FROM ${LedgerRules.categoryRows} r LEFT JOIN category c ON c.id = r.category_id
      WHERE r.is_internal = 0 AND r.type IN ('expense', 'income') AND r.date >= ? AND r.date < ?
      GROUP BY m, r.type, category ORDER BY m, total DESC
    ''', ['${FinanceFacts.monthKey(DateTime(now.year, now.month - 2))}-01', nextMonth]);
    final byMonth = <String, Map<String, Map<String, double>>>{};
    for (final r in categoryRows) {
      final kind = r['type'] == 'income' ? 'income_by_category' : 'spending_by_category';
      byMonth.putIfAbsent(r['m'] as String, () => {}).putIfAbsent(kind, () => {})[r['category'] as String] =
          rupees(r['total'] as int);
    }

    // Last month from the 1st through today's day (or its own last day), to set this month against.
    final lastStart = DateTime(now.year, now.month - 1);
    final sameDays = [
      _day(lastStart),
      _day(DateTime(lastStart.year, lastStart.month, math.min(now.day, DateTime(now.year, now.month, 0).day) + 1)),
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
    final accountNames = {for (final a in worth.accounts) a.id: a.name};
    final debts = <Map<String, Object?>>[];
    for (final d in worth.debts) {
      // A debt linked to an active account owes what that account owes, as net worth and the
      // Debts page count it: its balance is that account's, already in accounts, so it is named,
      // not repeated.
      final owed = d.withLinkedBalance(worth.accounts);
      if (owed.balanceMinorUnits <= 0) {
        debts.add({'name': d.name, 'type': d.type, 'status': 'paid off'});
        continue;
      }
      final linked = accountNames[d.linkedAccountId];
      final months = owed.monthsToPayoff;
      debts.add({
        'name': d.name,
        'type': d.type,
        if (linked != null) 'balance_is_account': linked else 'balance': d.balance,
        'interest_rate_percent_per_year': d.interestRate,
        'monthly_payment': d.monthlyPayment,
        if (owed.balanceMinorUnits > 0 && d.monthlyPaymentMinorUnits > 0)
          'months_to_pay_off': months < 0 ? 'never at this payment' : months,
        if (months > 0 && owed.totalInterestPaid > 0) 'interest_left': owed.totalInterestPaid,
      });
    }
    // A paid-off debt asks for nothing more. A payment on a debt linked to an active account is
    // recorded as a transfer, so average spending leaves it out.
    // shortcut: a linked loan's EMI typed as a plain expense instead is then counted twice; no rule
    // tells it apart without comparing names, which NetWorth forbids. Revisit if such entries get tagged.
    final open = [for (final d in worth.debts) if (d.withLinkedBalance(worth.accounts).balanceMinorUnits > 0) d];
    final activeAccounts = {for (final a in worth.accounts) a.id};
    final debtPayments = open.fold<int>(0, (s, d) => s + d.monthlyPaymentMinorUnits);
    final debtPaymentsOutsideSpending = open
        .where((d) => activeAccounts.contains(d.linkedAccountId))
        .fold<int>(0, (s, d) => s + d.monthlyPaymentMinorUnits);

    // Money put into each goal less money taken out, per month, over the last 3 full months.
    final goalMoves = await db.rawQuery('''
      SELECT entry_owner_id AS goal, strftime('%Y-%m', date) AS m,
        SUM(CASE WHEN entry_kind = '${LedgerRules.goalContribution}' THEN 1 ELSE -1 END * amount_minor) AS net
      FROM transaction_log
      WHERE parent_id IS NULL AND entry_kind IN ('${LedgerRules.goalContribution}', '${LedgerRules.goalWithdrawal}')
        AND date >= ? AND date < ?
      GROUP BY goal, m
    ''', ['${FinanceFacts.monthKey(DateTime(now.year, now.month - 3))}-01', '${FinanceFacts.monthKey(now)}-01']);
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
      // Only full months since both the records and the goal began.
      final start = firstRecord != null && firstRecord.isAfter(g.createdAt) ? firstRecord : g.createdAt;
      final paceMonths = math.min(3, FinanceFacts.fullMonths(start, now));
      final since = FinanceFacts.monthKey(DateTime(now.year, now.month - paceMonths));
      final pace = paceMonths == 0
          ? 0
          : goalMoves
                  .where((r) => r['goal'] == g.id && (r['m'] as String).compareTo(since) >= 0)
                  .fold<int>(0, (s, r) => s + (r['net'] as int)) ~/
              paceMonths;
      goals.add({
        'name': g.name,
        'target': g.targetAmount,
        'saved': g.currentAmount,
        'target_date': due == null ? null : FinanceFacts.monthKey(due),
        'saving_needed_per_month': perMonth == null ? null : rupees(perMonth),
        if (left > 0 && paceMonths > 0) ...{
          'saved_per_month_recently': rupees(pace),
          if (pace > 0) 'months_to_target_at_that_pace': (left + pace - 1) ~/ pace,
        },
      });
    }

    final budgets = await db.rawQuery('''
      SELECT c.name AS category, b.limit_amount AS limit_amount,
        ${LedgerRules.budgetSpentMinor('b', 'c')} AS spent
      FROM budget b JOIN category c ON b.category_id = c.id
      WHERE b.month = ?
    ''', [FinanceFacts.monthKey(now)]);

    // A rule on an archived account is not recorded (postDueRecurrences), so it is left out.
    final rules = await db.rawQuery('''
      SELECT t.*, ${LedgerRules.amountMinorSql('t')} AS minor, a.recurrence_resume_after AS account_resume_after
      FROM transaction_log t JOIN account a ON a.id = t.account_id
      WHERE t.parent_id IS NULL AND t.type IN ('expense', 'income')
        AND t.recurrence != 'none' AND t.recurrence_template_id IS NULL
        AND (t.recurrence_end_date IS NULL OR date(t.recurrence_end_date) >= date(?))
        AND a.is_archived = 0
      ORDER BY t.title
    ''', [_day(now)]);
    final day = DateTime(now.year, now.month, now.day);
    final monthEnd = DateTime(now.year, now.month + 1, 0);
    var billsPerMonth = 0;
    var billsLeftThisMonth = 0;
    final recurring = <Map<String, Object?>>[];
    for (final r in rules) {
      if (LedgerRules.isInternal(r['type'] as String, r['transfer_to_account_id'] as int?, r['note'] as String?)) {
        continue;
      }
      final minor = r['minor'] as int;
      final monthly = FinanceFacts.monthlyMinor(minor, r['recurrence'] as String);
      final due = _dueAfter(r, day, DateTime(day.year + 1, day.month, day.day + 3));
      final next = due.firstOrNull;
      if (r['type'] == 'expense') {
        billsPerMonth += monthly;
        if (next != null && !next.isAfter(monthEnd)) {
          billsLeftThisMonth += minor * due.takeWhile((d) => !d.isAfter(monthEnd)).length;
        }
      }
      recurring.add({
        'title': r['is_private'] == 1 ? 'Private record' : r['title'],
        'type': r['type'],
        'amount': rupees(minor),
        'repeats': r['recurrence'],
        'per_month': rupees(monthly),
        if (r['is_private'] != 1 && next != null) 'next_due': _day(next),
      });
    }

    final recent = await db.rawQuery('''
      SELECT r.title AS title, r.is_private AS is_private, r.type AS type, substr(r.date, 1, 10) AS day,
        r.amount_minor AS amount_minor, a.name AS account,
        -- A split went to its parts' categories, as the category totals count it.
        COALESCE((SELECT 'Split: ' || group_concat(name, ', ') FROM (SELECT DISTINCT pc.name AS name
            FROM transaction_log s JOIN category pc ON pc.id = s.category_id WHERE s.parent_id = r.id ORDER BY pc.name)),
          c.name, 'Uncategorised') AS category
      FROM ${LedgerRules.totalRows} r
        LEFT JOIN category c ON c.id = r.category_id
        LEFT JOIN account a ON a.id = r.account_id
      WHERE r.is_internal = 0 AND r.type IN ('expense', 'income') AND r.date >= ? AND r.date < ?
      ORDER BY r.date DESC, r.id DESC
      LIMIT $_recentCap
    ''', [now.subtract(const Duration(days: _recentDays)).toIso8601String().substring(0, 10), tomorrow]);

    // The offline assistant's rule: active accounts other than cards (debt) and investments.
    final spendable = worth.accounts
        .where((a) => a.type != 'Credit Card' && a.type != 'Investment')
        .fold<int>(0, (s, a) => s + a.balanceMinorUnits);
    // What the cards owe is paid from that money. A card account a loan is paid into is that loan, not a card bill.
    final loanAccounts = {for (final d in worth.debts) d.linkedAccountId};
    final cardsOwed = worth.accounts
        .where((a) => a.type == 'Credit Card' && a.balanceMinorUnits < 0 && !loanAccounts.contains(a.id))
        .fold<int>(0, (s, a) => s - a.balanceMinorUnits);
    final left = spendable - billsLeftThisMonth - cardsOwed;
    String money(int minor) =>
        CurrencyFormatter.formatMinorUnits(minor, currency, locale: currency == 'INR' ? 'en_IN' : null);

    final asked = await _askedAbout(db, '$from-01', nextMonth,
        merchant: merchant, category: category, month: month, year: year);

    return {
      'currency': currency,
      if (asked != null) 'asked_about': asked,
      'summary': FinanceFacts.summary(
        today: now,
        firstRecord: firstRecord,
        months: months,
        billsPerMonthMinor: billsPerMonth,
        goalsPerMonthMinor: goalsNeed,
        debtPaymentsPerMonthMinor: debtPayments,
        debtPaymentsOutsideSpendingMinor: debtPaymentsOutsideSpending,
        thisMonthToDate: thisMonth == null
            ? null
            : MonthTotals(thisMonth['m'] as String, thisMonth['income_to_date'] as int, thisMonth['spent_to_date'] as int),
        lastMonthSameDays:
            MonthTotals(FinanceFacts.monthKey(lastStart), sameTotals['income'] as int, sameTotals['spent'] as int),
        lastMonthSameDaysByCategory: {
          for (final r in sameCategories) r['category'] as String: rupees(r['total'] as int),
        },
      )
        ..['spendable_balance'] = rupees(spendable)
        ..['bills_still_due_this_month'] = rupees(billsLeftThisMonth)
        ..['credit_cards_owed'] = rupees(cardsOwed)
        ..['left_after_bills_and_cards'] = rupees(left)
        // A purchase asked about gets the app's own yes or no, so no model works it out differently.
        ..addAll({
          if (purchaseMinor != null) ...{
            'purchase': rupees(purchaseMinor),
            'left_after_purchase': rupees(left - purchaseMinor),
            'can_afford': left - purchaseMinor > 0,
            // Written here, symbols and all: Flash-Lite left the symbols out and wrote field names.
            'purchase_sum': '${money(left)} - ${money(purchaseMinor)} = ${money(left - purchaseMinor)}',
          },
        }),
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
      // Only the latest records, back to this day: never a month's total.
      'recent_records_from': [for (final r in recent) if (r['is_private'] != 1) r['day']].lastOrNull,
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

  /// The days after [day] that postDueRecurrences records [rule] on, through [through], as
  /// DatabaseRetriever.nextDue reads them: the rule's own date when it is still ahead, then
  /// its repeats, leaving out days on or before the rule's or its account's resume day.
  static Iterable<DateTime> _dueAfter(Map<String, Object?> rule, DateTime day, DateTime through) sync* {
    final template = Transaction.fromMap(rule);
    final start = DateTime(template.date.year, template.date.month, template.date.day);
    if (start.isAfter(day)) yield start;
    final resumes = [rule['recurrence_resume_after'], rule['account_resume_after']].whereType<String>();
    for (final d in RecurrenceEngine.datesThrough(template, through)) {
      final iso = _day(d);
      if (d.isAfter(day) && resumes.every((r) => iso.compareTo(r) > 0)) yield d;
    }
  }

  /// Totals over every record for what the question names: spending at a
  /// merchant (by title, never a record marked Private) or in a category, or
  /// income and spending for a period that starts before [windowStart], the
  /// first month sent. Records end before [until], as the months sent do.
  /// Null when it names none of these or nothing matches.
  static Future<Map<String, Object?>?> _askedAbout(DatabaseExecutor db, String windowStart, String until,
      {String? merchant, String? category, int? month, int? year}) async {
    final start = year == null ? null : DateTime(year, month ?? 1);
    final lower = start == null ? '' : _day(start);
    final end = year == null ? until : _day(DateTime(year, month == null ? 13 : month + 1));
    final upper = end.compareTo(until) < 0 ? end : until;
    final period = start == null ? 'all dates' : month == null ? '$year' : FinanceFacts.monthKey(start);
    bool names(Object? text, String word) =>
        text is String && RegExp('(?:^|[^a-z0-9])${RegExp.escape(word.toLowerCase())}').hasMatch(text.toLowerCase());

    Future<Map<String, Object?>?> spending(String? title, String? group) async {
      final rows = await db.rawQuery('''
        SELECT r.id AS id, r.parent_id AS parent_id, r.title AS title, r.is_private AS is_private,
          c.name AS category, r.amount_minor AS amount_minor
        FROM ${group == null ? LedgerRules.totalRows : LedgerRules.categoryRows} r
          LEFT JOIN category c ON c.id = r.category_id
        WHERE ${LedgerRules.spending('r')} AND r.date >= ? AND r.date < ?
          AND instr(lower(${group == null ? 'r.title' : 'c.name'}), ?) > 0
      ''', [lower, upper, (group ?? title)!.toLowerCase()]);
      final hits = [
        for (final r in rows)
          if ((group == null || names(r['category'], group)) &&
              (title == null || (r['is_private'] != 1 && names(r['title'], title))))
            r
      ];
      if (hits.isEmpty) return null;
      return {
        if (title != null) 'merchant': title,
        if (group != null) 'category': group,
        'period': period,
        'spending': FinanceFacts.rupees(hits.fold<int>(0, (s, r) => s + (r['amount_minor'] as int))),
        // A split counts once, however many of its parts match.
        'records': {for (final r in hits) r['parent_id'] ?? r['id']}.length,
      };
    }

    if (merchant != null || category != null) {
      // A word read as a merchant can be the user's own category ("spent on shopping").
      final found = await spending(merchant, category) ?? (category == null ? await spending(null, merchant) : null);
      // A shop name nothing matched is said, so the AI does not guess the app keeps no shop names. A category
      // the planner named may not be the user's own name for it, and the months hold its total, so none is sent.
      if (found != null || category != null) return found;
      return {'merchant': merchant, 'period': period, 'spending': 0.0, 'records': 0};
    }
    if (start == null || lower.compareTo(windowStart) >= 0) return null; // the months sent hold it
    final t = (await db.rawQuery('''
      SELECT COALESCE(SUM(CASE WHEN ${LedgerRules.income('r')} THEN r.amount_minor END), 0) AS income,
        COALESCE(SUM(CASE WHEN ${LedgerRules.spending('r')} THEN r.amount_minor END), 0) AS spent,
        COUNT(CASE WHEN r.is_internal = 0 AND r.type IN ('expense', 'income') THEN 1 END) AS records
      FROM ${LedgerRules.totalRows} r WHERE r.date >= ? AND r.date < ?
    ''', [lower, upper])).first;
    if (t['records'] == 0) return null;
    return {
      'period': period,
      'income': FinanceFacts.rupees(t['income'] as int),
      'spending': FinanceFacts.rupees(t['spent'] as int),
      'records': t['records'],
    };
  }
}
