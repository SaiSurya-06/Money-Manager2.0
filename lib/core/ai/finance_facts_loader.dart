import 'dart:math' as math;

import 'package:sqflite_common/sqlite_api.dart' show DatabaseExecutor;

import '../../models/transaction.dart';
import '../agent/planner.dart';
import '../analytics/recurrence_engine.dart';
import '../finance/ledger_rules.dart';
import '../finance/net_worth.dart';
import '../utils/app_logger.dart';
import '../utils/currency_formatter.dart';
import 'finance_facts.dart';
import 'record_index.dart';

/// Reads the user's figures for their own AI. Only called when the user asks
/// a question with sharing on; the result goes to the AI service they
/// connected and is never logged or stored.
///
/// Sent: balances, debts, goals, this month's budgets, recurring rules, income
/// and spending per month and per category for recent months, recent records,
/// what the user usually spends on, and totals of older records that match the
/// question. Never sent: notes, tags, the profile, the PIN or the key. A record
/// marked Private counts in totals, and on its own is sent as its amount only.
class FinanceFactsLoader {
  FinanceFactsLoader._();

  /// The full months sent before this one: the most the averages can cover.
  static const monthsBack = 6;
  static const _recentDays = 60;
  static const _recentCap = 60;
  static const _matchingCap = 8;
  static const _usualCap = 12;

  static String _day(DateTime d) => d.toIso8601String().substring(0, 10);

  /// [merchant], [category], [month] and [year] are what the question asks
  /// about, read on the phone; with them the facts also carry `asked_about`. [purchaseMinor] is the price in a
  /// purchase question; with it the summary also carries the app's yes or no.
  /// [question] is the message as typed; with it the facts also carry `matching_records`, found by meaning
  /// on the phone. [days] is the day or week it asks about, which those are then totalled over; leave
  /// [question] out for a filter the totals cannot follow (weekends). [earlier] is the questions before it
  /// in this chat, oldest first: "and last month?" looks for what the one before it named. [otherMonth] and
  /// [otherYear] are the month a comparison sets [month] against. [filtered] says the question asks for some of
  /// the records only ("by UPI", "above 500"), so the total of all of them is not said to be its answer.
  static Future<Map<String, Object?>> load(DatabaseExecutor db,
      {DateTime? today,
      String currency = 'INR',
      String? merchant,
      String? category,
      int? month,
      int? year,
      int? otherMonth,
      int? otherYear,
      int? purchaseMinor,
      bool filtered = false,
      String? question,
      List<String> earlier = const [],
      ({DateTime from, DateTime until})? days}) async {
    final now = today ?? DateTime.now();
    if (question != null) question = RulePlanner.plain(question);
    final when = question == null ? null : _periodWords(question, earlier);
    // A range is totalled here, so the AI has no months to add up. One in the question's own words goes before the
    // days a follow-up kept from the question before it.
    // Of two days named ("today vs yesterday") the plan holds one, whose total is not the answer.
    final missed = question != null && RulePlanner.unreadPeriod(question);
    final span = question == null || missed
        ? null
        : RulePlanner.span(question, now) ?? (days == null ? RulePlanner.span(when!, now) : null);
    days = missed ? null : span ?? days;
    // A follow-up that names nothing is about what the question before it named, unless it asks for the whole.
    var about = question;
    for (var i = earlier.length - 1;
        i >= 0 && _followUp.hasMatch(about!) && !_whole.hasMatch(about) && !RecordIndex.namesSomething(about);
        i--) {
      about = earlier[i];
    }
    final owned = about == null ? const <String>{} : await _ownCategories(db, about);
    final own = owned.length == 1 ? owned.single : null;
    // "Without rent" or "food and shopping" is a total of no one thing: the months hold each category's part.
    // Nor are the records found all of "food by UPI" or "payments above 500".
    final mixed = filtered || owned.length > 1 || question != null && _leavesOut.hasMatch(question);
    if (about != null) {
      // The planner files a word under a broad category ("coffee" under Food): that total is not the answer, and
      // the records are found by meaning instead. A name kept from an earlier question is not asked about now.
      final words = about.toLowerCase();
      if (own != null) (merchant, category) = (null, own);
      if (merchant != null && !words.contains(merchant.toLowerCase())) merchant = null;
      if (category != null && !words.contains(category.toLowerCase())) category = null;
    }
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
    final thisMonthKey = FinanceFacts.monthKey(now);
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
      SELECT COALESCE(c.name, 'Uncategorised') AS category,
        SUM(CASE WHEN r.date < ? THEN r.amount_minor ELSE 0 END) AS total,
        SUM(CASE WHEN r.date >= ? THEN r.amount_minor ELSE 0 END) AS so_far
      FROM ${LedgerRules.categoryRows} r LEFT JOIN category c ON c.id = r.category_id
      WHERE ${LedgerRules.spending('r')} AND ((r.date >= ? AND r.date < ?) OR (r.date >= ? AND r.date < ?))
      GROUP BY category ORDER BY total DESC, so_far DESC
    ''', [sameDays[1], '$thisMonthKey-01', ...sameDays, '$thisMonthKey-01', tomorrow]);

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
    // More or less is decided here: Flash-Lite read two right figures the wrong way round.
    String against(int a, String inA, int b, String inB) => switch (a - b) {
          0 => '${money(a)} $inA, the same as $inB',
          final d => '${money(a)} $inA, ${money(d.abs())} ${d > 0 ? 'more' : 'less'} than the ${money(b)} $inB',
        };

    // "Swiggy or Zomato?" asks about each: one total of both, or one comparison of months, is not the answer.
    final sides = about != null && _setsThings(about);
    final other = otherMonth == null ? null : DateTime(otherYear ?? now.year, otherMonth);
    final pair = when == null || days != null || sides
        ? null
        : _monthPair(when, now, year == null || month == null ? null : DateTime(year, month), other);
    // A period that is named but not read gets no total, as any total would be of other days.
    final unread = missed && pair == null ||
        when != null && days == null && pair == null && (RulePlanner.unreadPeriod(when) || _namesYearsOnly(when));
    Future<Map<String, Object?>?> matchingOf(String about, String? own,
            {bool sides = false, void Function(int spent, Set<Object?> found)? onSpent}) =>
        _matching(db, about, now, nextMonth,
            firstRecord: firstRecord,
            month: month,
            year: year,
            pair: pair,
            unread: unread,
            sides: sides,
            days: days,
            when: when!,
            own: own,
            against: against,
            money: money,
            onSpent: onSpent,
            isSpan: span != null);
    // "Food and petrol", one of them a category, is a sum of two totals.
    final joined = own == null && !sides && about != null && await _joins(db, about);
    final eachSide = (sides || joined) && !unread && !filtered && !_leavesOut.hasMatch(question!)
        ? await _eachSide(db, about, matchingOf, against, joined ? money : null)
        : null;
    final matching = eachSide ?? (question == null || mixed || joined ? null : await matchingOf(about!, own, sides: sides));
    final found = (matching?['groups'] as List?)?.isNotEmpty == true;
    // The total by the word alone gives way to the records found, so one question never gets two totals.
    final asked = found || unread || mixed || joined
        ? null
        : await _askedAbout(db, '$from-01', nextMonth,
            merchant: merchant, category: category, month: month, year: year, days: days);

    // The full months the averages can cover. A split is one visit, under its own title.
    final since = DateTime(now.year, now.month - math.min(monthsBack, FinanceFacts.fullMonths(firstRecord, now)));
    // Only those that hold records count, as months_averaged does.
    final habitMonths = months
        .where((m) =>
            m.month.compareTo(FinanceFacts.monthKey(since)) >= 0 &&
            m.month.compareTo(thisMonthKey) < 0 &&
            (m.incomeMinor != 0 || m.spentMinor != 0))
        .length;
    final usual = await db.rawQuery('''
      SELECT MAX(r.title) AS title, COUNT(*) AS records, SUM(r.amount_minor) AS total
      FROM ${LedgerRules.totalRows} r
      WHERE ${LedgerRules.spending('r')} AND r.is_private = 0 AND r.date >= ? AND r.date < ?
      GROUP BY lower(trim(r.title))
      HAVING COUNT(*) > 1 AND COUNT(DISTINCT substr(r.date, 1, 7)) >= ?
      ORDER BY total DESC LIMIT $_usualCap
    ''', [
      _day(since),
      _day(DateTime(now.year, now.month)),
      math.min(2, habitMonths), // seen in more than one month, once there is more than one
    ]);

    // What to cut is picked and worked out here: told not to, Flash-Lite still said to cut deposits and money
    // sent to family.
    final choices = <String, (int, int, Set<String>)>{};
    if (habitMonths > 0) {
      for (final r in await db.rawQuery('''
        SELECT MAX(r.title) AS title, COALESCE(c.name, '') AS category, substr(r.date, 1, 7) AS m,
          COUNT(*) AS records, SUM(r.amount_minor) AS total
        FROM ${LedgerRules.totalRows} r LEFT JOIN category c ON c.id = r.category_id
        WHERE ${LedgerRules.spending('r')} AND r.is_private = 0 AND r.date >= ? AND r.date < ?
        GROUP BY lower(trim(r.title)), r.category_id, m
      ''', [_day(since), _day(DateTime(now.year, now.month))])) {
        if (RecordIndex.choice(r['title'] as String, r['category'] as String) case final name?) {
          final (records, total, seen) = choices[name] ?? (0, 0, <String>{});
          choices[name] = (records + (r['records'] as int), total + (r['total'] as int), seen..add(r['m'] as String));
        }
      }
    }
    // A habit, not one event: in half the months at least, two when there are two, and seen of late.
    final lately = FinanceFacts.monthKey(DateTime(now.year, now.month - 3));
    bool habit(Set<String> seen) =>
        seen.length >= math.max(math.min(2, habitMonths), (habitMonths / 2).ceil()) &&
        seen.any((m) => m.compareTo(lately) >= 0);
    String cut(String name, int records, int total) {
      final weekly = records > 5 * habitMonths; // more than once a week
      final each = total ~/ records;
      return 'You spend about ${money(total ~/ habitMonths)} a month on ${name.toLowerCase()}, around ${money(each)} '
          'each time; one less a ${weekly ? 'week' : 'month'} would save you about '
          '${money(weekly ? each * 52 ~/ 12 : each)} a month.';
    }

    final cuts = (choices.entries.where((e) => habit(e.value.$3)).toList()
          ..sort((a, b) => b.value.$2.compareTo(a.value.$2)))
        .take(5);

    // Another month asked about on its own is no comparison with this one: Flash-Lite took last month's first
    // days for the month before it.
    final comparesThisMonth = when == null ||
        year == null ||
        (year == now.year && month == now.month) ||
        _thisMonth.hasMatch(when) ||
        pair?.$1 == DateTime(now.year, now.month);
    final summary = FinanceFacts.summary(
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
        for (final r in sameCategories) r['category'] as String: 
              against(r['so_far'] as int, _soFar, r['total'] as int, _sameDaysOfLast),
      },
    );
    if (!comparesThisMonth) (summary['this_month'] as Map).remove('same_days_last_month');
    final spending = question != null && AnswerConfidence.asksSpending(question, before: earlier.lastOrNull);
    // Said in words: sent nothing, or groups without a total, Flash-Lite made a total up.
    if (matching != null && !found && !unread && eachSide == null && spending &&
        (asked == null || asked['records'] == 0)) {
      matching['finished_total'] = '${AnswerConfidence.nothingRecorded} for this, ${matching['period']}';
    }
    final noTotal = purchaseMinor == null && eachSide == null && (mixed || unread || joined || sides && found) && spending;
    // "How much did I spend this month?" gets its total in words too, as a light model takes one of another month.
    final plain = matching == null && !noTotal && spending && !mixed && !unread && pair == null && merchant == null &&
            category == null && !RecordIndex.namesSomething(about!) && RulePlanner.namesPeriod(when!) && !_severalMonths(when) &&
            !_notWhole.hasMatch(question) && !(_followUp.hasMatch(question) && _whole.hasMatch(question)) && (days != null || month != null && year != null)
        ? await _spentInAll(db, tomorrow, money, days: days, month: month, year: year)
        : null;
    return {
      'currency': currency,
      if (noTotal) 'no_total': FinanceFacts.noTotal,
      if (asked != null) 'asked_about': asked,
      if (matching ?? plain case final records?) 'matching_records': records,
      'summary': summary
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
      if (usual.isNotEmpty)
        'usual_spending': [
          for (final r in usual)
            {
              'title': r['title'],
              'records': r['records'],
              'average_amount': rupees((r['total'] as int) ~/ (r['records'] as int)),
              'average_per_month': rupees((r['total'] as int) ~/ habitMonths),
              'total': rupees(r['total'] as int),
            }
        ],
      if (cuts.isNotEmpty)
        'could_spend_less_on': [for (final MapEntry(key: name, value: (records, total, _)) in cuts) cut(name, records, total)],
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

  /// The first day of [month] in [year] (all of [year], or all dates, without them), the day after its last, never
  /// past [until], and its name in the facts.
  static ({String lower, String upper, String period}) _period(int? year, int? month, String until) {
    if (year == null) return (lower: '', upper: until, period: 'all dates');
    final start = DateTime(year, month ?? 1);
    final end = _day(DateTime(year, month == null ? 13 : month + 1));
    return (
      lower: _day(start),
      upper: end.compareTo(until) < 0 ? end : until,
      period: month == null ? '$year' : FinanceFacts.monthKey(start),
    );
  }

  static ({String lower, String upper, String period}) _daysPeriod(({DateTime from, DateTime until}) days) => (
        lower: _day(days.from),
        upper: _day(days.until),
        period: '${_day(days.from)} to ${_day(DateTime(days.until.year, days.until.month, days.until.day - 1))}',
      );

  /// [exchanges] of a chat without those that name a record the user has marked Private since: a title that no
  /// other record has. The figures leave such titles out, so the chat must not send them again either.
  static Future<List<({String question, String answer})>> withoutPrivate(
      DatabaseExecutor db, List<({String question, String answer})> exchanges) async {
    if (exchanges.isEmpty) return exchanges;
    final private = <String>{};
    final open = <String>{};
    for (final r in await db.rawQuery(
        'SELECT title, MIN(is_private) AS is_private FROM transaction_log WHERE parent_id IS NULL GROUP BY title')) {
      (r['is_private'] == 1 ? private : open).add((r['title'] as String).trim().toLowerCase());
    }
    final hidden = [
      for (final t in private.difference(open))
        if (t.isNotEmpty) RegExp('(?<![\\p{L}\\p{N}])${RegExp.escape(t)}(?![\\p{L}\\p{N}])', unicode: true),
    ];
    return [
      for (final e in exchanges)
        if (!hidden.any('${e.question}\n${e.answer}'.toLowerCase().contains)) e,
    ];
  }

  /// The question whose words give [question] its period: itself, or for a follow-up that names none, the one it
  /// continues ("groceries this month?", "and cabs?").
  static String _periodWords(String question, List<String> earlier) {
    var when = question;
    for (var i = earlier.length - 1;
        i >= 0 && _followUp.hasMatch(when) && !RulePlanner.namesPeriod(when) && !_severalMonths(when);
        i--) {
      when = RulePlanner.plain(earlier[i]);
    }
    return when;
  }

  /// The user's own categories that [text] asks for, in small letters: its full name stands in [text], or it is
  /// the only one with "food" in its name ("Food & Dining"). A single one counts only when nothing else to
  /// look for stands there: "electricity bills" is not all of Bills, nor "food on swiggy" all of Food.
  static Future<Set<String>> _ownCategories(DatabaseExecutor db, String text) async {
    var rest = text.toLowerCase();
    RegExp spelt(String name) => RegExp('(?<![\\p{L}\\p{N}])${RegExp.escape(name)}(?![\\p{L}\\p{N}])', unicode: true);
    // The longest first, so "Food" is not found again inside "Food & Dining".
    final rows = await db.rawQuery('''
      SELECT lower(trim(name)) AS name, MAX(EXISTS (SELECT 1 FROM transaction_log t WHERE t.category_id = c.id)) AS used
      FROM category c WHERE name != 'Total Budget' AND trim(name) != '' GROUP BY lower(trim(name)) ORDER BY length(name) DESC
    ''');
    final names = [for (final r in rows) if (r['used'] == 1) r['name'] as String];
    final own = <String>{};
    void findIn(String name) {
      final word = spelt(name);
      if (!word.hasMatch(rest)) return;
      // A name that is also an everyday word ("Other", "Health") counts only where a category would stand.
      if (!RecordIndex.namesSomething(name) &&
          !RegExp('\\b(?:on|under|for) ${RegExp.escape(name)}(?=\\s*(?:\$|[?.!,]|(?:this|last|in|since|from|till|and|category|compared|vs|during)\\b))')
              .hasMatch(rest) &&
          (name.startsWith('other') || !RegExp('\\b${RegExp.escape(name)} (?:expenses?|spendings?|category)\\b').hasMatch(rest))) {
        return;
      }
      own.add(name);
      rest = rest.replaceAll(word, ' ');
    }

    names.forEach(findIn);
    final parts = <String, Set<String>>{};
    for (final name in names) {
      final words = {for (final m in RegExp(r'[\p{L}\p{N}]+', unicode: true).allMatches(name)) m[0]!};
      if (words.length > 1) {
        // Only "food", which the search by meaning does not know: "fuel" is a part of "Transport & Fuel", never the
        // metro in it, and it finds that part itself.
        if (words.contains('food')) (parts['food'] ??= {}).add(name);
      }
    }
    for (final MapEntry(key: w, value: of) in parts.entries) {
      if (of.length == 1 && spelt(w).hasMatch(rest)) {
        own.add(of.single);
        rest = rest.replaceAll(spelt(w), ' ');
      }
    }
    // One with no records, such as a built-in "Food" beside the "Food & Dining" in use, answers nothing alone.
    for (final r in rows) {
      if (r['used'] != 1) findIn(r['name'] as String);
    }
    return own.length == 1 && (RecordIndex.namesSomething(rest) || !names.contains(own.single)) ? const {} : own;
  }

  static const _soFar = 'this month so far';
  static const _sameDaysOfLast = 'in the same days of last month';

  static final _followUp = RegExp(r'^\s*(?:and|also|what about|how about|same|only|just|compare\s+(?:it\s+|this\s+|that\s+)?(?:with|to|against))\b',
      caseSensitive: false);
  static final _whole = RegExp(r'\b(?:total|overall|everything|altogether)\b', caseSensitive: false);
  static final _leavesOut = RegExp(
      r'\b(?:without|except|excluding|exclude|(?:but|and) not|not (?:including|counting|on|for)|other than|apart from|aside from|besides|leaving|minus|(?:left|remaining|remains) after)\b|, ?not\b|\w that is not\b|\b(?:everything|all\b[^,?.]*) but\b|\bbut no\b|'
      // "Food not swiggy", but not "or not", "is not", "not going down" or "not paid yet".
      r'''(?<!\b(?:or|is|am|are|was|were|did|do|does|has|have|had|can|could|will|would|should|that|it|i|you|we|why|\w+'s) )'''
      r'(?<=\w )not (?!(?:going|correct|right|that|too|so|paid|able|sure|working|counted|showing|yet|in|spen\w+|pay\w*)\b)',
      caseSensitive: false);

  static final _range = RegExp(
      r'\b(?:since|between|until|till|onwards?|to (?:now|date|today)|months|monthly|(?:each|every|per|by|which|what) month)\b',
      caseSensitive: false);
  static final _monthNear = RegExp(r'\b(?:this|last|previous) month\b', caseSensitive: false);
  static final _thisMonth = RegExp(r'\bthis month\b', caseSensitive: false);
  // "More than my budget last month" is no comparison of months.
  static final _otherMeasure = RegExp(
      r'\bthan (?:my |the |what i )?(?:budget|usual|average|normal|income|salary|limit|earn\w*)\b', caseSensitive: false);
  static final _dayNamed = RegExp(r'\b(?:today|yesterday|(?:mon|tues|wednes|thurs|fri|satur|sun)days?)\b', caseSensitive: false);
  // Not 2000 or 2050, which are amounts more often than years.
  static final _yearNamed = RegExp(r'\b(?:(this|last) year|(20[12]\d))\b', caseSensitive: false);
  static final _wordOrSo = RegExp('[a-z]+', caseSensitive: false);

  /// Whether [question] is about more than one month: "this month than last month", "since October",
  /// "October to December", "last 3 months".
  static bool _severalMonths(String question) =>
      _range.hasMatch(question) ||
      _yearNamed.allMatches(question).length > 1 ||
      _monthNear.allMatches(question).length +
              _wordOrSo.allMatches(question).where((w) => RulePlanner.namesMonth(w[0]!)).length >
          1;

  /// Whether [text] sets two things to look for against each other: "more on Swiggy than Zomato", "compare petrol and cabs".
  static bool _setsThings(String text) => _thingsSet(text).length > 1;

  static List<String> _thingsSet(String text) => _partsSet(text).where(RecordIndex.namesSomething).toList();

  static List<String> _partsSet(String text) {
    final split = RegExp(r'\bcompar|\bdifferen', caseSensitive: false).hasMatch(text)
        ? RegExp(r'\b(?:than|vs|versus|or|against|and|with|to)\b|&', caseSensitive: false)
        : RegExp(r'\b(?:than|vs|versus|or|against)\b', caseSensitive: false);
    return text.split(split);
  }

  /// Whether [about] adds one of the user's categories to something else: "food and petrol", never "Food & Dining".
  static Future<bool> _joins(DatabaseExecutor db, String about) async {
    final things = about.split(_and).where(RecordIndex.namesSomething).toList();
    if (things.length < 2) return false;
    for (final thing in things) {
      if ((await _ownCategories(db, thing)).isNotEmpty) return true;
    }
    return false;
  }

  static final _and = RegExp(r'\band\b|&', caseSensitive: false);

  static final _notWhole = RegExp(
      r'\b(?:than|vs|versus|compar\w*|differen\w*|more|less|most|least|average|usual\w*|per|each|every|by|category|categories|where|times|many|other|others|rest|else|only|just)\b',
      caseSensitive: false);

  /// Everything spent in one month or [days], up to today, in words.
  static Future<Map<String, Object?>> _spentInAll(DatabaseExecutor db, String tomorrow, String Function(int minor) money,
      {({DateTime from, DateTime until})? days, int? month, int? year}) async {
    final (:lower, :upper, :period) = days == null ? _period(year, month, tomorrow) : _daysPeriod(days);
    final t = (await db.rawQuery('''
      SELECT COALESCE(SUM(r.amount_minor), 0) AS spent, COUNT(*) AS records FROM ${LedgerRules.totalRows} r
      WHERE ${LedgerRules.spending('r')} AND r.date >= ? AND r.date < ?
    ''', [lower, upper.compareTo(tomorrow) < 0 ? upper : tomorrow])).first;
    final records = t['records'] as int;
    return {
      'period': period,
      'finished_total': records == 0
          ? '${AnswerConfidence.nothingRecorded} for this, $period'
          : '${money(t['spent'] as int)} spent, $records record${records == 1 ? '' : 's'}, $period, on all of your spending',
    };
  }

  /// The records of each of the two things [about] sets against each other, and which had more. Null when they are
  /// not two, or share a record, so neither has a total of its own. When only one is known at all ("petrol or
  /// diesel"), or both are the same records, those alone. With [sum], the two are added up instead.
  static Future<Map<String, Object?>?> _eachSide(
      DatabaseExecutor db,
      String about,
      Future<Map<String, Object?>?> Function(String about, String? own, {void Function(int spent, Set<Object?> found)? onSpent})
          matchingOf,
      String Function(int a, String inA, int b, String inB) against,
      String Function(int minor)? sum) async {
    final things = sum == null ? _thingsSet(about) : about.split(_and).where(RecordIndex.namesSomething).toList();
    // "Compare food and petrol with last month" sets months against each other, not only the two things.
    if (things.length != 2 || sum == null && _partsSet(about).any((p) => !RecordIndex.namesSomething(p) && RulePlanner.namesPeriod(p))) {
      return null;
    }
    Map<String, Object?>? alone;
    final sides = <({String name, int spent, Set<Object?> found, Map<String, Object?> matching})>[];
    for (final thing in things) {
      final owned = await _ownCategories(db, thing);
      if (owned.length > 1) return null;
      (int, Set<Object?>)? spent;
      final matching = await matchingOf(thing, owned.firstOrNull, onSpent: (total, found) => spent = (total, found));
      if (matching == null) continue;
      if (spent == null) return null;
      alone = matching;
      final groups = (matching['groups'] as List).cast<Map<String, Object?>>();
      // Money received is no spending of 0.
      if (spent!.$2.isEmpty && groups.isNotEmpty) return null;
      final words = [for (final m in RegExp(r'[\p{L}\p{M}\p{N}]+', unicode: true).allMatches(thing))
        if (RecordIndex.namesSomething(m[0]!)) m[0]!];
      // Found by meaning only: what was counted is said, as no record names it.
      final named = groups.isEmpty || groups.any((g) => words.any((w) =>
          '${g['title']} ${g['category']}'.toLowerCase().contains(w.toLowerCase().replaceFirst(RegExp(r's$'), ''))));
      final counted = named ? const <Object?>[] : [for (final g in groups) if (!'${g['title']}'.contains(RegExp(r'\d'))) g['title']];
      final name = owned.firstOrNull ??
          '${words.join(' ')}${counted.isEmpty ? '' : ' (${counted.take(3).join(', ')}${groups.length > 3 ? ' and more' : ''})'}';
      sides.add((name: name, spent: spent!.$1, found: spent!.$2, matching: matching));
    }
    if (sum != null && sides.length < 2) return null;
    if (sides.length < 2 || sum == null && sides[0].found.isNotEmpty && sides[0].found.length == sides[1].found.length &&
        sides[0].found.containsAll(sides[1].found)) {
      return alone?['finished_total'] == null ? null : alone;
    }
    final [a, b] = sides;
    if (a.found.intersection(b.found).isNotEmpty || a.found.isEmpty && b.found.isEmpty) return null;
    return {
      'period': a.matching['period'],
      if (sum != null)
        'finished_total': '${sum(a.spent + b.spent)} spent: ${sum(a.spent)} on ${a.name} + ${sum(b.spent)} on ${b.name}, '
            '${a.matching['period']}'
      else
        'spending_in_all_compared':
            '${against(a.spent, 'on ${a.name}', b.spent, 'on ${b.name}')}, ${a.matching['period']}',
      'groups': [for (final s in sides) ...(s.matching['groups'] as List).take(_matchingCap ~/ 2)],
    };
  }

  /// Whether [question] sets whole years against each other, or a month against a year, which no total here covers.
  static bool _namesYearsOnly(String question) =>
      !RulePlanner.namesMonth(question) &&
      _yearNamed.hasMatch(question) &&
      (_yearNamed.allMatches(question).length > 1 || _monthNear.hasMatch(question));

  /// The two months [question] sets against each other, the later first: those the plan read, [asked] and [other],
  /// or those its own words name. Null when it compares no months.
  static (DateTime, DateTime)? _monthPair(String question, DateTime now, DateTime? asked, DateTime? other) {
    if (_otherMeasure.hasMatch(question) || RulePlanner.hasAmountBound(question) || _namesYearsOnly(question) || _dayNamed.hasMatch(question)) return null;
    if (asked == null || other == null) {
      if (RulePlanner.monthPair(question, now) case (final a, final b)) {
        (asked, other) = (a, b);
      } else {
        return null;
      }
    }
    return asked == other ? null : asked.isAfter(other) ? (asked, other) : (other, asked);
  }

  /// The user's records that mean something like [about], or all of their category [own], by title and category,
  /// each with its exact total over the period asked: [days], or [month] and [year], or all dates when the
  /// question names no period and the plan only fell back to this month. A question about several months, or
  /// about the [pair] it sets against each other, gets all dates and each month's part. Totals in words are
  /// sent only for a period that was read. No groups means nothing like it was recorded in that period; null,
  /// that it matches nothing at all. A failure here only leaves them out.
  static Future<Map<String, Object?>?> _matching(DatabaseExecutor db, String about, DateTime now, String until,
      {required String when,
      required String Function(int a, String inA, int b, String inB) against,
      required String Function(int minor) money,
      required DateTime? firstRecord,
      required bool unread,
      required bool sides,
      int? month,
      int? year,
      (DateTime, DateTime)? pair,
      ({DateTime from, DateTime until})? days,
      String? own,
      void Function(int spent, Set<Object?> found)? onSpent,
      bool isSpan = false}) async {
    try {
      final longer = <String, double>{};
      var scores = own == null ? await RecordIndex.search(db, about, longer: longer) : const <String, double>{};
      if (scores.isEmpty && own == null) return null;
      // A category's own total counts its Private records, as the months and budgets do; their titles stay out.
      final rows = own == null ? RecordIndex.rows : RecordIndex.allRows;
      bool fits(Map<String, Object?> r) =>
          own == null ? scores.containsKey(r['text']) : (r['text'] as String).endsWith('\n$own');
      final thisMonth = DateTime(now.year, now.month);
      final fellBack = year == now.year && month == now.month && !RulePlanner.namesPeriod(when);
      final several = days != null
          ? isSpan && DateTime(days.until.year, days.until.month, days.until.day - 1).month != days.from.month
          : pair != null || unread || _severalMonths(when);
      final (:lower, :upper, :period) =
          days == null ? _period(fellBack || several ? null : year, month, until) : _daysPeriod(days);
      Future<List<Map<String, Object?>>> grouped() async => [
        // Every group is totalled in SQL and picked here, so no total is a sample and no list is too long to bind.
        for (final r in await db.rawQuery('''
          SELECT r.text AS text, r.type AS type, r.is_private AS is_private, MAX(r.title) AS title,
            MAX(r.category) AS category, COUNT(DISTINCT r.record) AS records, SUM(r.amount_minor) AS total,
            COALESCE(SUM(CASE WHEN r.date >= ? THEN r.amount_minor END), 0) AS this_month,
            MIN(substr(r.date, 1, 10)) AS first, MAX(substr(r.date, 1, 10)) AS last
          FROM $rows r WHERE r.date >= ? AND r.date < ?
          GROUP BY r.text, r.type, r.is_private
        ''', [_day(thisMonth), lower, upper]))
          if (fits(r)) r
      ];
      var groups = await grouped();
      if (groups.isEmpty && longer.isNotEmpty) {
        scores = longer;
        groups = await grouped();
      }
      // The closest first; among those about as close, where the most money went.
      groups.sort((a, b) {
        int close(Map<String, Object?> r) => ((scores[r['text']] ?? 0) * 10).round();
        final byMeaning = close(b).compareTo(close(a));
        return own == null && byMeaning != 0 ? byMeaning : (b['total'] as int).compareTo(a['total'] as int);
      });
      final spent = [for (final r in groups) if (r['type'] == 'expense') r];
      int sum(String column) => spent.fold(0, (s, r) => s + (r[column] as int));
      double inAll(String column) => FinanceFacts.rupees(sum(column));
      final open = [for (final r in groups) if (r['is_private'] != 1) r];
      final titles = {for (final r in spent) if (r['is_private'] != 1) r['title'] as String};
      final names = '${titles.take(5).join(', ')}${titles.length > 5 || spent.any((r) => r['is_private'] == 1) ? ' and more' : ''}';
      // A bill split over two of the groups is one record.
      var records = sum('records');
      if (spent.length > 1) {
        final parts = [
          for (final r in await db.rawQuery('''
            SELECT DISTINCT r.text AS text, r.is_private AS is_private, r.record AS record FROM $rows r
            WHERE r.is_part = 1 AND r.type = 'expense' AND r.date >= ? AND r.date < ?
          ''', [lower, upper]))
            if (fits(r)) r['record']
        ];
        records -= parts.length - parts.toSet().length;
      }

      Future<int> spentIn(DateTime from, DateTime until) async => [
            for (final r in await db.rawQuery('''
              SELECT r.text AS text, SUM(r.amount_minor) AS total FROM $rows r
              WHERE r.type = 'expense' AND r.date >= ? AND r.date < ? GROUP BY r.text
            ''', [_day(from), _day(until)]))
              if (fits(r)) r['total'] as int
          ].fold<int>(0, (a, b) => a + b);
      final tomorrow = DateTime(now.year, now.month, now.day + 1);
      final monday = DateTime(now.year, now.month, now.day - now.weekday + 1);
      final lastMonday = DateTime(monday.year, monday.month, monday.day - 7);
      // Nothing recorded yet is not nothing spent.
      bool recordedFrom(DateTime d) => firstRecord != null && !firstRecord.isAfter(d);
      final weeks = isSpan && RulePlanner.setsWeeks(when);
      String? compared;
      if (sides) {
        // Each group's own total is compared.
      } else if (weeks) {
        if (recordedFrom(lastMonday)) {
          compared = against(await spentIn(monday, tomorrow), 'this week so far (from Monday)',
              await spentIn(lastMonday, DateTime(lastMonday.year, lastMonday.month, lastMonday.day + now.weekday)),
              'in the same days of last week');
        }
      } else if (isSpan && _thisMonth.hasMatch(when) && days!.until == thisMonth && recordedFrom(days.from)) {
        final n = (thisMonth.year - days.from.year) * 12 + thisMonth.month - days.from.month;
        compared = against(await spentIn(thisMonth, tomorrow), _soFar, await spentIn(days.from, days.until) ~/ n,
            'a month on average over $period');
      } else if (pair case (final a, final b) when recordedFrom(b)) {
        compared = a == thisMonth
            ? against(await spentIn(a, tomorrow), _soFar,
                await spentIn(b, DateTime(b.year, b.month, math.min(now.day, DateTime(b.year, b.month + 1, 0).day) + 1)),
                b == DateTime(now.year, now.month - 1) ? _sameDaysOfLast : 'in the same days of ${FinanceFacts.monthKey(b)}')
            : against(await spentIn(a, DateTime(a.year, a.month + 1)), 'in ${FinanceFacts.monthKey(a)}',
                await spentIn(b, DateTime(b.year, b.month + 1)), 'in ${FinanceFacts.monthKey(b)}');
      }
      // A total of all dates is no answer to a question that names its period.
      final total = !unread && !sides && !weeks && pair == null && !(period == 'all dates' && RulePlanner.namesPeriod(when));
      if (total) onSpent?.call(sum('total'), {for (final r in spent) r['text']});

      // Each month's part, from the earliest month asked about or the first month sent, whichever is earlier.
      final since = !several
          ? null
          : FinanceFacts.monthKey(isSpan ? days!.from : [
              DateTime(now.year, now.month - monthsBack),
              if (pair != null) pair.$2,
              if (year != null) DateTime(year, month ?? 1),
              for (final m in _yearNamed.allMatches(when))
                DateTime(m[2] != null ? int.parse(m[2]!) : now.year - (m[1]!.toLowerCase() == 'last' ? 1 : 0)),
            ].reduce((a, b) => b.isBefore(a) ? b : a));
      final parts = <(Object?, Object?), Map<String, double>>{};
      final spentByMonth = <String, int>{};
      if (since != null) {
        for (final r in await db.rawQuery('''
          SELECT r.text AS text, r.type AS type, substr(r.date, 1, 7) AS m, SUM(r.amount_minor) AS total
          FROM $rows r WHERE r.date >= ? AND r.date < ? GROUP BY r.text, r.type, m ORDER BY m
        ''', [isSpan ? lower : '$since-01', isSpan ? upper : until])) {
          if (!fits(r)) continue;
          final (m, total) = (r['m'] as String, r['total'] as int);
          (parts[(r['text'], r['type'])] ??= {})[m] = FinanceFacts.rupees(total);
          if (r['type'] == 'expense') spentByMonth[m] = (spentByMonth[m] ?? 0) + total;
        }
      }
      return {
        'period': period,
        if (since != null) 'by_month_from': since,
        // In words, to be said as it is: Flash-Lite added some of the groups itself and got it wrong.
        if (spent.isNotEmpty && total)
          'finished_total': '${money(sum('total'))} spent, $records record${records == 1 ? '' : 's'}, '
              '${period == 'all dates' ? 'all dates (${money(sum('this_month'))} of it this month)' : period}, on '
              '${own == null ? names : 'all of ${spent.first['category']}${titles.isEmpty ? '' : ' ($names)'}'}',
        if (compared != null) 'spending_in_all_compared': compared,
        // Added up here, listed or not, so the AI has no long sum to get wrong.
        if (spent.length > 1) ...{
          if (total) 'spending_in_all': inAll('total'),
          if (total && period == 'all dates') 'spending_in_all_this_month': inAll('this_month'),
          if (since != null)
            'spending_in_all_by_month': {
              for (final MapEntry(key: m, value: total) in spentByMonth.entries) m: FinanceFacts.rupees(total),
            },
        },
        'groups': [
          for (final r in open.take(_matchingCap))
            {
              'title': r['title'],
              'category': r['category'],
              'type': r['type'],
              'records': r['records'],
              'total': FinanceFacts.rupees(r['total'] as int),
              if (period == 'all dates') 'this_month': FinanceFacts.rupees(r['this_month'] as int),
              if (since != null) 'by_month': parts[(r['text'], r['type'])] ?? const <String, double>{},
              'first': r['first'],
              'last': r['last'],
            }
        ],
        // Said, so the groups shown are never taken for all of it.
        if (open.length > _matchingCap) 'more_groups': open.length - _matchingCap,
      };
    } catch (e) {
      // The error type only: its SQL holds the user's titles.
      AppLogger.w('Matching records left out: ${e.runtimeType}', tag: 'FinanceFactsLoader');
      return null;
    }
  }

  /// Totals over every record for what the question names: spending at a
  /// merchant (by title, never a record marked Private) or in a category, or
  /// income and spending for a period that starts before [windowStart], the
  /// first month sent. Records end before [until], as the months sent do.
  /// Null when it names none of these or nothing matches.
  static Future<Map<String, Object?>?> _askedAbout(DatabaseExecutor db, String windowStart, String until,
      {String? merchant, String? category, int? month, int? year, ({DateTime from, DateTime until})? days}) async {
    final (:lower, :upper, :period) = days == null ? _period(year, month, until) : _daysPeriod(days);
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
    // The months sent hold a whole month in them, but no days or range of months.
    if (days == null && (year == null || lower.compareTo(windowStart) >= 0)) return null;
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
