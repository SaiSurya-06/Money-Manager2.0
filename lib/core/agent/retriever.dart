import 'package:sqflite_common/sqlite_api.dart' show DatabaseExecutor;

import '../../models/transaction.dart';
import '../ai/finance_facts_loader.dart';
import '../analytics/recurrence_engine.dart';
import '../finance/net_worth.dart';
import '../finance/ledger_rules.dart';
import '../database/database.dart';
import 'execution_plan.dart';
import 'planner.dart';
import '../utils/date_helpers.dart';

class RetrievedData {
  final List<Map<String, dynamic>> transactions;
  final List<Map<String, dynamic>> budgets;
  final List<Map<String, dynamic>> goals;
  final List<Map<String, dynamic>> balances;
  final double netWorth;
  /// Stored recurring expense rules, for bill and subscription answers.
  final List<Map<String, dynamic>> recurring;
  /// Spending in paise for each full month just before the asked period, oldest
  /// first. Only filled for a purchase question, and only from the first full
  /// month the records cover, so an empty history does not lower the average.
  final List<int> fullMonthSpendMinor;
  /// FinanceFactsLoader figures, read only for an income-needed or goal answer.
  final Map<String, Object?> facts;
  /// Debts and loans still owed (name, balance, monthly payment), read with the balances.
  final List<Map<String, dynamic>> debts;
  final int? activeMonth;
  final int? activeYear;
  /// The day or week read when the plan asks for one (its time filter and RulePlanner.days),
  /// which is then the period.
  final ({String filter, DateTime from, DateTime until})? span;

  RetrievedData({
    required this.transactions,
    required this.budgets,
    required this.goals,
    required this.balances,
    required this.netWorth,
    this.recurring = const [],
    this.fullMonthSpendMinor = const [],
    this.facts = const {},
    this.debts = const [],
    this.activeMonth,
    this.activeYear,
    this.span,
  });

  static const _monthNames = [
    'January', 'February', 'March', 'April', 'May', 'June',
    'July', 'August', 'September', 'October', 'November', 'December'
  ];

  static String periodName(int? month, int? year) => month == null
      ? (year == null ? 'all recorded dates' : '$year')
      : '${_monthNames[month - 1]} $year';

  /// The period these rows were read for. Every answer names it.
  String get period {
    final s = span;
    if (s == null) return periodName(activeMonth, activeYear);
    String day(DateTime d) => '${d.day} ${periodName(d.month, d.year)}';
    final last = DateTime(s.until.year, s.until.month, s.until.day - 1);
    final days = s.from == last
        ? day(last)
        : s.from.year != last.year
            ? '${day(s.from)} – ${day(last)}'
            : s.from.month != last.month
                ? '${s.from.day} ${_monthNames[s.from.month - 1]} – ${day(last)}'
                : '${s.from.day}–${day(last)}';
    final weekday = s.filter.replaceFirst('last ', '');
    return switch (s.filter) {
      'week' => 'the last 7 days ($days)',
      'today' || 'yesterday' => '${s.filter} ($days)',
      // A weekday, capitalised: "Monday (21 December 2026)", also for "last Monday".
      _ => '${weekday[0].toUpperCase()}${weekday.substring(1)} ($days)',
    };
  }

  /// The period as it follows "spent": "in December 2026", "today (24 December 2026)",
  /// "on Monday (21 December 2026)".
  String get inPeriod => switch (span?.filter) {
        'today' || 'yesterday' => period,
        'week' || null => 'in $period',
        _ => 'on $period',
      };

  factory RetrievedData.empty() {
    return RetrievedData(
      transactions: [],
      budgets: [],
      goals: [],
      balances: [],
      netWorth: 0.0,
    );
  }
}

class DatabaseRetriever {
  static Future<RetrievedData> retrieve(ExecutionPlan plan) async {
    final db = await AppDatabase.instance.database;

    List<Map<String, dynamic>> txs = [];
    List<Map<String, dynamic>> budgets = [];
    List<Map<String, dynamic>> goals = [];
    List<Map<String, dynamic>> balances = [];
    List<Map<String, dynamic>> recurring = [];
    List<int> fullMonths = [];
    List<Map<String, dynamic>> debts = [];
    double netWorth = 0.0;

    // An empty month stays empty. It is never replaced by another month.
    final targetMonth = plan.targetMonth;
    final targetYear = plan.targetYear;
    // A day or week is read by its dates when no month or year is asked.
    final days = targetMonth == null && targetYear == null ? RulePlanner.days(plan.timeFilter, DateTime.now()) : null;

    final req = plan.requiredTools;

    if (req.contains('transaction') || plan.intent == 'search' || plan.intent == 'compare') {
      String sql = '''
        SELECT t.id, t.parent_id, t.transfer_to_account_id, t.title, t.amount, t.type, t.date, c.name as category, a.name as account, a.type AS account_type, t.note, t.tags, t.category_id, t.entry_kind,
          ${LedgerRules.amountMinorSql('t')} AS amount_minor,
          EXISTS (SELECT 1 FROM transaction_log p WHERE p.parent_id = t.id) AS has_parts,
          pt.title AS parent_title, pt.note AS parent_note, pt.type AS parent_type,
          pt.transfer_to_account_id AS parent_transfer_to_account_id, pt.entry_kind AS parent_entry_kind
        FROM transaction_log t
        LEFT JOIN category c ON t.category_id = c.id
        LEFT JOIN account a ON t.account_id = a.id
        LEFT JOIN transaction_log pt ON pt.id = t.parent_id
      ''';

      List<dynamic> args = [];
      List<String> conditions = [];

      if (targetMonth != null) {
        final monthStr = "$targetYear-${targetMonth.toString().padLeft(2, '0')}";
        if (targetYear != null) {
          // A date range lets SQLite use the date index (#83).
          conditions.add('t.date >= ? AND t.date < ?');
          args.addAll(DateHelpers.monthRange(monthStr));
        } else {
          conditions.add("strftime('%Y-%m', t.date) = ?");
          args.add(monthStr);
        }
      } else if (targetYear != null) {
        conditions.add('t.date >= ? AND t.date < ?');
        args.addAll(['$targetYear-01-01', '${targetYear + 1}-01-01']);
      } else if (days != null) {
        conditions.add('t.date >= ? AND t.date < ?');
        args.addAll([for (final d in [days.from, days.until]) d.toIso8601String().substring(0, 10)]);
      }
      // The latest entries over all dates: whole entries only, none dated after today (it has not
      // happened yet), and only the five shown when no filter is applied after the query.
      final latest = plan.responseType == 'recent_transactions' && targetMonth == null && targetYear == null;
      if (latest) conditions.add("t.parent_id IS NULL AND substr(t.date, 1, 10) <= date('now', 'localtime')");

      // A split part is as large as its split, so a split and its parts are kept or left together.
      if (plan.minAmount != null) {
        conditions.add("COALESCE(pt.amount, t.amount) >= ?");
        args.add(plan.minAmount);
      }
      if (plan.maxAmount != null) {
        conditions.add("COALESCE(pt.amount, t.amount) <= ?");
        args.add(plan.maxAmount);
      }

      // An answer that sets income against spending reads both, whatever words the question used
      // ("savings rate after expenses") or the earlier question left.
      final bothSides = const {'income_summary', 'savings_rate', 'budget_status', 'goal_progress'}
              .contains(plan.responseType) ||
          plan.intent == 'forecast';
      if (plan.targetType != null && !bothSides) {
        conditions.add("t.type = ?");
        args.add(plan.targetType);
      }
      // Spending listed as such ("What did I buy?") leaves out card bills and goal moves, judged by the split.
      if (plan.responseType == 'recent_transactions' && plan.targetType == 'expense') {
        conditions.add('COALESCE(t.parent_id, t.id) IN (SELECT r.id FROM ${LedgerRules.totalRows} r WHERE r.is_internal = 0)');
      }

      if (plan.timeFilter != null) {
        final tf = plan.timeFilter!.toLowerCase();
        if (tf == 'weekend') {
          conditions.add("strftime('%w', t.date) IN ('0', '6')");
        }
      }

      if (conditions.isNotEmpty) {
        sql += " WHERE ${conditions.join(" AND ")}";
      }

      sql += " ORDER BY t.date DESC, t.id DESC";
      if (latest && plan.merchant == null && plan.category == null && plan.paymentMethod == null) sql += ' LIMIT 5';

      final rawRows = await db.rawQuery(sql, args);

      // Perform matching in Dart
      List<Map<String, dynamic>> filtered = rawRows;
      if (plan.category != null) {
        filtered = filtered.where((tx) =>
            _fuzzyMatch(tx['category']?.toString() ?? '', plan.category!)).toList();
      }

      if (plan.merchant != null) {
        // A split part is also found by its split's title or note, so the parts stand in for it.
        filtered = filtered.where((tx) =>
            _fuzzyMatch(tx['title']?.toString() ?? '', plan.merchant!) ||
            _fuzzyMatch(tx['note']?.toString() ?? '', plan.merchant!) ||
            _fuzzyMatch(tx['parent_title']?.toString() ?? '', plan.merchant!) ||
            _fuzzyMatch(tx['parent_note']?.toString() ?? '', plan.merchant!) ||
            _fuzzyMatch(tx['category']?.toString() ?? '', plan.merchant!)).toList();
      }

      if (plan.paymentMethod != null) {
        final pm = plan.paymentMethod!.toLowerCase();
        filtered = filtered.where((tx) {
          final note = (tx['note']?.toString() ?? '').toLowerCase();
          final acc = (tx['account']?.toString() ?? '').toLowerCase();
          final tags = (tx['tags']?.toString() ?? '').toLowerCase();
          final title = (tx['title']?.toString() ?? '').toLowerCase();

          if (pm == 'upi') {
            return note.contains('upi') || tags.contains('upi') || title.contains('upi') || acc.contains('upi');
          }
          // The account type says how it was paid; otherwise the word itself, so "cashback" is not cash.
          final type = tx['account_type'];
          if ((pm == 'card' && type == 'Credit Card') || (pm == 'cash' && type == 'Cash')) return true;
          return RegExp('\\b${pm}s?\\b').hasMatch('$note $acc $title');
        }).toList();
      }

      txs = filtered;
    }

    // 2. Budget Tool Fetch. Budgets are monthly, so a period with no month (a year) reads none.
    if ((req.contains('budget') || plan.intent == 'budget') && targetMonth != null) {
      final monthStr = "$targetYear-${targetMonth.toString().padLeft(2, '0')}";
      budgets = await db.rawQuery('''
        SELECT b.limit_amount, c.name, b.category_id,
          COALESCE((SELECT SUM(r.amount_minor) / 100.0 FROM ${LedgerRules.categoryRows} r
            WHERE ${LedgerRules.budgetSpending('r')} AND r.category_id = b.category_id
              AND r.date >= b.month || '-01' AND r.date < date(b.month || '-01', '+1 month')), 0) AS spent
        FROM budget b
        JOIN category c ON b.category_id = c.id
        WHERE b.month = ?
      ''', [monthStr]);
    }

    // 3. Goal Tool Fetch
    if (req.contains('goal') || plan.intent == 'budget') {
      goals = await db.rawQuery('''
        SELECT name, target_amount, current_amount, target_date FROM savings_goal
      ''');
    }

    // 4. Account Balance & Net Worth Tool Fetch
    if (req.contains('account') || plan.intent == 'balance') {
      // The list is built from the same active accounts net worth counts, so
      // an archived account is in neither and the two figures agree.
      final worth = await NetWorth.load(db);
      netWorth = worth.minor / 100;
      balances = [
        for (final a in worth.accounts.toList()
          ..sort((x, y) => y.balanceMinorUnits.compareTo(x.balanceMinorUnits)))
          {'name': a.name, 'type': a.type, 'balance': a.balance}
      ];
      // A paid-off debt is not owed.
      debts = [
        for (final d in worth.debts)
          if (d.balanceMinorUnits > 0) {'name': d.name, 'balance': d.balance, 'monthly_payment': d.monthlyPayment}
      ];
    }

    if (req.contains('subscription')) {
      // A rule on an archived account is not recorded (postDueRecurrences), so it is left out.
      final rules = await db.rawQuery('''
        SELECT t.*, a.recurrence_resume_after AS account_resume_after
        FROM transaction_log t JOIN account a ON a.id = t.account_id
        WHERE t.parent_id IS NULL AND t.type = 'expense'
          AND t.recurrence != 'none' AND t.recurrence_template_id IS NULL
          AND (t.recurrence_end_date IS NULL OR date(t.recurrence_end_date) >= date('now', 'localtime'))
          AND a.is_archived = 0
        ORDER BY t.title
      ''');
      final today = DateTime.now();
      recurring = [
        for (final r in rules)
          if (!LedgerRules.isInternal(
              r['type'] as String, r['transfer_to_account_id'] as int?, r['note'] as String?))
            {...r, 'next_due': nextDue(r, today)}
      ];
    }

    if (plan.intent == 'decision') {
      final now = DateTime.now();
      fullMonths = await _fullMonthSpending(db, targetMonth ?? now.month, targetYear ?? now.year);
    }

    return RetrievedData(
      transactions: txs,
      budgets: budgets,
      goals: goals,
      balances: balances,
      netWorth: netWorth,
      recurring: recurring,
      fullMonthSpendMinor: fullMonths,
      facts: const {'income_needed', 'goal_progress'}.contains(plan.responseType)
          ? await FinanceFactsLoader.load(db)
          : const {},
      debts: debts,
      activeMonth: targetMonth,
      activeYear: targetYear,
      span: days == null ? null : (filter: plan.timeFilter!, from: days.from, until: days.until),
    );
  }

  /// The next day after [today] that postDueRecurrences records [rule] on (a transaction_log
  /// row with its account's recurrence_resume_after as account_resume_after), or null when
  /// it records no more. Days on or before either resume day are not recorded.
  static DateTime? nextDue(Map<String, Object?> rule, DateTime today) {
    final day = DateTime(today.year, today.month, today.day);
    final template = Transaction.fromMap(rule);
    final start = DateTime(template.date.year, template.date.month, template.date.day);
    // The rule's own entry is its first payment; datesThrough gives the ones after it.
    if (start.isAfter(day)) return start;
    final resumes = [rule['recurrence_resume_after'], rule['account_resume_after']].whereType<String>();
    for (final d in RecurrenceEngine.datesThrough(template, DateTime(day.year + 1, day.month, day.day + 3))) {
      final iso = d.toIso8601String().substring(0, 10);
      if (d.isAfter(day) && resumes.every((r) => iso.compareTo(r) > 0)) return d;
    }
    return null;
  }

  /// Spending (shared ledger rules) in each of the up to three full months before
  /// [month]/[year], oldest first. A month before the first full month of records
  /// is left out; the month the records start in counts only if it starts on the 1st.
  static Future<List<int>> _fullMonthSpending(DatabaseExecutor db, int month, int year) async {
    final first = (await db.rawQuery('SELECT MIN(date) AS d FROM transaction_log')).first['d'] as String?;
    if (first == null || first.length < 10) return [];
    final started = DateTime.parse(first.substring(0, 10));
    final firstFull = started.day == 1 ? DateTime(started.year, started.month) : DateTime(started.year, started.month + 1);
    final out = <int>[];
    for (var back = 3; back >= 1; back--) {
      final start = DateTime(year, month - back);
      if (start.isBefore(firstFull)) continue;
      final range = DateHelpers.monthRange('${start.year}-${start.month.toString().padLeft(2, '0')}');
      final rows = await db.rawQuery(
          'SELECT COALESCE(SUM(r.amount_minor), 0) AS spent FROM ${LedgerRules.totalRows} r '
          'WHERE ${LedgerRules.spending('r')} AND r.date >= ? AND r.date < ?',
          range);
      out.add(rows.first['spent'] as int);
    }
    return out;
  }

  /// Whether [text] is about [keyword]. A keyword matches at the start of a word
  /// ("swiggy" in "Swiggy order"), or as a word that is one typo away. Words that
  /// merely sound alike do not match, so "Shoes" and "Sushi" are not "swiggy"
  /// and "Oil change" is not "ola".
  static bool _fuzzyMatch(String text, String keyword) {
    final cleanText = text.toLowerCase();
    final cleanKeyword = keyword.toLowerCase();

    if (RegExp('(?:^|[^a-z0-9])${RegExp.escape(cleanKeyword)}').hasMatch(cleanText)) return true;

    final textWords = cleanText.replaceAll(RegExp(r'[^a-z\s]'), '').split(RegExp(r'\s+'));
    final kwWords = cleanKeyword.replaceAll(RegExp(r'[^a-z\s]'), '').split(RegExp(r'\s+'));

    for (final kw in kwWords) {
      if (kw.length < 3) continue;
      for (final tw in textWords) {
        if (tw.length < 3) continue;
        // A typo keeps the first letter, so "Tomato" is not "Zomato".
        if (tw.startsWith(kw) || (kw.length >= 5 && tw[0] == kw[0] && _withinOneEdit(tw, kw))) return true;
      }
    }

    return false;
  }

  static bool _withinOneEdit(String a, String b) {
    if ((a.length - b.length).abs() > 1) return false;
    var i = 0, j = 0, edits = 0;
    while (i < a.length && j < b.length) {
      if (a[i] == b[j]) {
        i++;
        j++;
        continue;
      }
      if (++edits > 1) return false;
      if (a.length > b.length) {
        i++;
      } else if (a.length < b.length) {
        j++;
      } else {
        i++;
        j++;
      }
    }
    return edits + (a.length - i) + (b.length - j) <= 1;
  }
}
