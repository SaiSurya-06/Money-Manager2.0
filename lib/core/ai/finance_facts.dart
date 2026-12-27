import 'dart:math' as math;

import '../agent/planner.dart';
import '../utils/money.dart';

/// Income and spending of one calendar month, in paise, counted with the
/// shared ledger rules (transfers, card payments and goal moves left out,
/// split parts counted once).
class MonthTotals {
  final String month; // yyyy-MM
  final int incomeMinor;
  final int spentMinor;
  const MonthTotals(this.month, this.incomeMinor, this.spentMinor);
}

/// The figures worked out on the phone for the user's own AI, so the AI
/// reasons over checked totals instead of adding up rows itself.
class FinanceFacts {
  /// Said to the user as it is: a light model reads out any instruction put here.
  static const noTotal = "I don't have a checked total for exactly that. Ask me about one thing and one month at a time, "
      'such as "food in November", and I can give you one.';

  FinanceFacts._();

  static double rupees(int minor) => minor / 100;

  /// Monthly cost of a recurring rule of [amountMinor] that repeats [recurrence].
  static int monthlyMinor(int amountMinor, String recurrence) => switch (recurrence) {
        'daily' => amountMinor * 365 ~/ 12,
        'weekly' => amountMinor * 52 ~/ 12,
        'yearly' => amountMinor ~/ 12,
        _ => amountMinor,
      };

  static String monthKey(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}';

  /// Whole calendar months of records before [today]'s month. The month the
  /// records start in counts only when it starts on the 1st.
  static int fullMonths(DateTime? firstRecord, DateTime today) {
    if (firstRecord == null) return 0;
    final firstFull = firstRecord.day == 1
        ? DateTime(firstRecord.year, firstRecord.month)
        : DateTime(firstRecord.year, firstRecord.month + 1);
    final current = DateTime(today.year, today.month);
    final n = (current.year - firstFull.year) * 12 + current.month - firstFull.month;
    return n < 0 ? 0 : n;
  }

  /// The headline figures: averages over the full months in [months], this
  /// month so far, and what income would cover spending (and goals).
  /// [lastMonthSameDays] is last month from the 1st through today's day, with
  /// each category set against this month, in words, in [lastMonthSameDaysByCategory].
  /// [thisMonthToDate] is this month through today, when [months] holds the
  /// whole month with records dated later in it.
  static Map<String, Object?> summary({
    required DateTime today,
    required DateTime? firstRecord,
    required List<MonthTotals> months,
    required int billsPerMonthMinor,
    required int goalsPerMonthMinor,
    required int debtPaymentsPerMonthMinor,
    int debtPaymentsOutsideSpendingMinor = 0,
    MonthTotals? thisMonthToDate,
    MonthTotals? lastMonthSameDays,
    Map<String, String> lastMonthSameDaysByCategory = const {},
  }) {
    final current = monthKey(today);
    final full = fullMonths(firstRecord, today);
    final firstFullKey = firstRecord == null
        ? current
        : monthKey(firstRecord.day == 1
            ? DateTime(firstRecord.year, firstRecord.month)
            : DateTime(firstRecord.year, firstRecord.month + 1));
    // A month holding only moves between the user's own accounts counts like an empty one.
    final past = [
      for (final m in months)
        if (m.month.compareTo(current) < 0 && m.month.compareTo(firstFullKey) >= 0 &&
            (m.incomeMinor != 0 || m.spentMinor != 0))
          m
    ];
    final whole = months.where((m) => m.month == current).firstOrNull ?? MonthTotals(current, 0, 0);
    final now = thisMonthToDate ?? whole;
    final daysInMonth = DateTime(today.year, today.month + 1, 0).day;
    // When last month is a full month of records, the rest of this month is expected to cost what
    // the rest of last month did, so rent paid early is not multiplied; otherwise by days passed.
    // Never below what the month already holds, records dated later in it included.
    final last = past.where((m) => m.month == lastMonthSameDays?.month).firstOrNull;
    final projected = math.max(
        whole.spentMinor,
        last != null && lastMonthSameDays != null
            ? now.spentMinor + last.spentMinor - lastMonthSameDays.spentMinor
            : now.spentMinor * daysInMonth ~/ today.day);

    int? average(int Function(MonthTotals) f) =>
        past.isEmpty ? null : past.fold<int>(0, (s, m) => s + f(m)) ~/ past.length;
    final avgIncome = average((m) => m.incomeMinor);
    final avgSpent = average((m) => m.spentMinor);
    final spendBase = avgSpent ?? projected;
    final above = past.where((m) => m.spentMinor > m.incomeMinor).length;
    // With no month to average, a pace from the first days multiplies early bills such as rent.
    final early = past.isEmpty && today.day < 15;

    return {
      'full_months_of_records': full,
      'months_averaged': past.length,
      'average_monthly_income': avgIncome == null ? null : rupees(avgIncome),
      'average_monthly_spending': avgSpent == null ? null : rupees(avgSpent),
      'average_monthly_surplus': avgIncome == null || avgSpent == null ? null : rupees(avgIncome - avgSpent),
      // Counted here: from one or two such months Flash-Lite wrote "frequently".
      if (past.isNotEmpty) 'full_months_spending_was_above_income': 
            above == 0 ? 'never' : '$above of ${past.length}${above * 2 < past.length ? ', so not often' : ''}',
      // The surplus is before the loan payments made by transfer, which still leave the accounts.
      if (avgIncome != null && avgSpent != null && debtPaymentsOutsideSpendingMinor > 0)
        'average_left_after_loan_payments': rupees(avgIncome - avgSpent - debtPaymentsOutsideSpendingMinor),
      'this_month': {
        'month': current,
        'income_so_far': rupees(now.incomeMinor),
        'spending_so_far': rupees(now.spentMinor),
        // The whole month, as the Dashboard and the month figures count it.
        'spending_in_month': rupees(whole.spentMinor),
        'days_passed': today.day,
        'days_in_month': daysInMonth,
        'spending_projected_for_month': rupees(projected),
        // The same days of last month, to compare like with like.
        if (last != null && lastMonthSameDays != null)
          'same_days_last_month': {
            // Without its dates Flash-Lite took it for the month before last.
            'days': '${last.month}-01 to ${last.month}-'
                '${math.min(today.day, DateTime(today.year, today.month, 0).day).toString().padLeft(2, '0')}',
            'income': rupees(lastMonthSameDays.incomeMinor),
            'spending': rupees(lastMonthSameDays.spentMinor),
            if (lastMonthSameDaysByCategory.isNotEmpty) 'spending_by_category': lastMonthSameDaysByCategory,
          },
      },
      'recurring_bills_per_month': rupees(billsPerMonthMinor),
      'goal_saving_needed_per_month': rupees(goalsPerMonthMinor),
      'debt_payments_per_month': rupees(debtPaymentsPerMonthMinor),
      // Loan payments made as transfers to a linked account are not spending, but still need income.
      'debt_payments_not_in_spending_per_month': rupees(debtPaymentsOutsideSpendingMinor),
      'income_needed_to_cover_spending': early ? null : rupees(spendBase + debtPaymentsOutsideSpendingMinor),
      'income_needed_to_cover_spending_and_goals':
          early ? null : rupees(spendBase + debtPaymentsOutsideSpendingMinor + goalsPerMonthMinor),
    };
  }
}

/// How far an answer can be trusted, worked out on the phone: never only the
/// AI's own word.
class AnswerConfidence {
  final int percent;
  final String reason;
  const AnswerConfidence(this.percent, this.reason);

  String get label => percent >= 80 ? 'High' : percent >= 55 ? 'Medium' : 'Low';

  /// The line shown under an answer.
  String get line => 'Confidence: $label ($percent%) · $reason';

  /// A money figure: a currency mark before the number or a word such as
  /// "rupees" after it, with any k, lakh or crore ("1.2 lakh", "95k", "Rs.500").
  /// The look-behind keeps a match from starting inside a number such as 65,000.50.
  static RegExp _moneyFigure(String symbol) => RegExp(
      r'(?:(₹|[$€£¥]|\brs\.?|\binr' '${symbol.isEmpty ? '' : '|${RegExp.escape(symbol)}'}' r')\s*|(?<![\d,])(?<!\d\.))'
      r'(\d[\d,]*(?:\.\d+)?)(?:\s*(k|thousand|lakhs?|lacs?|l|crores?|cr)\b)?(?:\s*(rupees?\b|rs\b\.?|inr\b))?',
      caseSensitive: false);

  static double? _figureValue(RegExpMatch m, {bool bare = false}) {
    if (!bare && m[1] == null && m[4] == null) return null; // a bare number is a count or a date, not money
    final unit = (m[3] ?? '').toLowerCase();
    final times = unit.isEmpty ? 1 : unit == 'k' || unit == 'thousand' ? 1e3 : unit.startsWith('c') ? 1e7 : 1e5;
    final n = double.tryParse(m[2]!.replaceAll(',', ''));
    return n == null ? null : n * times;
  }

  /// From the months of records behind the answer, the share of its money
  /// figures found in [facts] (or the sum or difference of two siblings there,
  /// or shown in the answer as the sum or difference of two checked figures),
  /// and the AI's own rating when it gave one.
  static AnswerConfidence rate({
    required int fullMonths,
    String? answer,
    Object? facts,
    int? aiRating,
    bool unmatchedQuestion = false,
  }) {
    // The figures rest only on the months averaged; with none, on part of this month alone: never High.
    final Object? summary = facts is Map ? facts['summary'] : null;
    final averaged = summary is Map ? summary['months_averaged'] : null;
    final months = averaged is int ? math.min(averaged, fullMonths) : fullMonths;
    var percent = months >= 6
        ? 92
        : months >= 3
            ? 85
            : months >= 1
                ? 72
                : 55;
    final reasons = <String>[
      months == 0
          ? 'less than one full month of records'
          : 'based on $months full month${months == 1 ? '' : 's'} of records',
    ];
    if (unmatchedQuestion) {
      percent = percent < 40 ? percent : 40;
      reasons.insert(0, 'I could not match this question exactly, so this is your month overview');
    }
    if (answer != null && facts != null) {
      final unchecked = _figures(answer, facts).unchecked.length;
      if (unchecked > 0) {
        // A figure not in the records is never rated High.
        percent = (percent - 12 * unchecked).clamp(0, 79);
        reasons.add('$unchecked figure${unchecked == 1 ? ' is' : 's are'} the AI\'s own estimate');
      }
    }
    if (facts is Map && facts['no_total'] != null) {
      percent = math.min(percent, 50);
      reasons.insert(0, 'no checked total for this question');
    }
    if (aiRating != null && aiRating >= 0 && aiRating < percent) percent = aiRating;
    return AnswerConfidence(percent.clamp(15, 95), reasons.join('; '));
  }

  /// The facts written as sentences by the app. Every other text in them (titles, names) is the user's own.
  static const _ourSentences = {
    'finished_total', 'spending_in_all_compared', 'could_spend_less_on', 'purchase_sum', 'same_days_last_month',
  };

  /// Whether [answer] to [question], asked after [before], is wrong about a total the app has stated: it gives an
  /// amount that is not in [facts], one of something else there (a habit's total for a month's, one shop's for the
  /// category's), or says that nothing was recorded. An amount to the paisa is never a rounding, so it is always one
  /// the AI made up; where nothing was recorded, so is any other.
  static bool madeUp(String answer, Map<String, Object?> facts, String question, {String? before}) {
    final Object? matching = facts['matching_records'];
    if (matching is! Map || !asksSpending(question, before: before)) return false;
    final Object? finished = matching['finished_total'];
    final Object? total = finished ?? matching['spending_in_all_compared'];
    if (total is! String) return false;
    final none = total.startsWith(nothingRecorded);
    final saysNone = _saysNone.hasMatch(answer);
    final given = _figures(answer, facts, question: question);
    if (given.all.isEmpty) return !none && saysNone;
    if (given.unchecked.any((x) => none || _toThePaisa(x))) return true;
    if (none) return !saysNone;
    if (_asksUsual.hasMatch(question)) return false;
    // The first amount is the answer itself; a budget or a usual amount may stand beside it, not instead of it.
    if (given.unchecked.contains(given.all.first)) return true;
    final elsewhere = _figures(answer, {
      for (final k in const ['currency', 'matching_records']) k: facts[k],
    }, question: question).unchecked;
    if (elsewhere.length == given.all.length) return true;
    // Of the records found by meaning the AI may count some; a category of the user's own has one total.
    if (finished is! String || !finished.contains(', on all of ') || matching['by_month_from'] != null) return false;
    final whole = _figures(finished.split(', on ').first, const {}).all.firstOrNull;
    return whole != null && !given.all.any((x) => (x - whole).abs() <= math.max(1, whole * 0.01));
  }

  static final _saysNone = RegExp(r"(?:\b(?:no|not|nothing|never|none)\b|n't\b)[^.\n]{0,60}\b(?:record|spen[dt]|found)|"
      r"\b(?:record|spen[dt])\w*[^.\n]{0,20}\b(?:nothing|none)\b|[₹$€£¥] ?0(?:\.0+)?(?![\d,.]*\d)", caseSensitive: false);

  /// Whether [question] asks what was spent, which only a total of those records answers: not one for advice, a
  /// reason or a list, nor about what is due, left, owed, planned or earned, as other figures answer those. A
  /// follow-up ("and shopping?") is about what [before] asked.
  static bool asksSpending(String question, {String? before}) {
    if (_neverSpending.hasMatch(question)) return false;
    if (_spent.hasMatch(question)) return true;
    if (_otherThanSpending.hasMatch(question)) return false;
    if (before != null && _followsOn.hasMatch(question)) return asksSpending(before);
    // "Rent amount" and "netflix price" name no period, and ask for no total.
    return _total.hasMatch(question) || !_sentence.hasMatch(question) && RulePlanner.namesPeriod(question);
  }

  static final _followsOn = RegExp(r'^\s*(?:and|also|then|what about|how about|same)\b', caseSensitive: false);
  static final _neverSpending = RegExp(
      r'\b(?:why|how to|overspen\w*|due|outstanding|pending|upcoming|next|earn(?:ed)?)\b', caseSensitive: false);
  static final _spent = RegExp(
      r'\b(?:spent|(?:did|do) (?:i|we) spend|how much (?:(?:did|do|have|had) )?(?:i|we) (?:pay|paid)|'
      r'what (?:did|have) (?:i|we) (?:pay|paid))\b', caseSensitive: false);
  static final _otherThanSpending = RegExp(
      r'\b(?:saved?|savings?|cut|reduce|spend less|should|(?:can|could|must) i(?! (?:know|see|get)\b)|afford|buy|advice|advi[sc]e|suggest|recommend|think|manage|'
      r'improve|control|plan|better|worth|enough|ok|okay|fine|good|bad|left|remaining|remains|balance|owe[ds]?|debts?|lent|'
      r'borrow(?:ed)?|emis?|loans?|highest|biggest|largest|lowest|goals?|funds?|budgets?|income|salary|received|refunds?)\b',
      caseSensitive: false);
  static final _total = RegExp(
      r'\b(?:how much(?! (?:is|are|am|was|were|do|does|should|can|could|will|would|money|of|more|cash|(?:i|we) (?:have|need|got))\b)|total|spend(?:ings?)?|expenses?)\b',
      caseSensitive: false);

  static final _asksUsual = RegExp(r'\b(?:average|usual|usually|typical|typically|normally|often|habits?)\b', caseSensitive: false);

  /// Starts as a sentence, unlike "food last month" or "swiggy vs zomato".
  static final _sentence = RegExp(
      r'^\s*(?:is|am|are|was|were|when|which|what|how|who|where|does|do|did|will|show|list|tell|give|has|have|can|could|that|this|you|it|i|my)\b',
      caseSensitive: false);

  /// How a finished total of no records begins.
  static const nothingRecorded = 'nothing recorded';

  static final _amountShape = RegExp(r'\d,\d{3}(?!\d)|\.\d\d$');
  static final _divided = RegExp(r'^\W*[/÷]\s*(\d{1,4})\b[^\d=]*=');

  static bool _toThePaisa(double x) => (x - x.roundToDouble()).abs() > 0.001;

  static ({List<double> all, List<double> unchecked}) _figures(String answer, Object facts, {String question = ''}) {
    final known = <double>[];
    // Sums and differences of siblings: the numbers under one map, or under one key across a
    // list ("target − saved", "November − October", "bank + cash").
    final pairs = <double>[];
    void pair(List<double> g) {
      for (var i = 0; i < g.length; i++) {
        for (var j = i + 1; j < g.length; j++) {
          pairs..add((g[i] + g[j]).abs())..add((g[i] - g[j]).abs());
        }
      }
    }

    final Object? code = facts is Map ? facts['currency'] : null;
    final money = _moneyFigure(code is String ? Money.getSymbol(code).trim() : '');
    void walk(Object? v, {bool siblings = true, bool ours = false}) {
      if (v is String && ours) {
        // The app's own finished sentences hold figures too, but not a title at the end of one, which the user typed.
        for (final m in money.allMatches(v.split(', on ').first)) {
          if (_figureValue(m) case final x?) known.add(x);
        }
      } else if (v is num) {
        // An answer writes an amount owed or short without its minus ("the card owes 60,000").
        known.add(v.toDouble().abs());
      } else if (v is Map) {
        if (siblings) pair([for (final x in v.values) if (x is num) x.toDouble()]);
        // Two of the latest records, habits or matching groups added together are no figure the user asked for,
        // and so many pairs would pass an invented amount as found in the records.
        v.forEach((k, x) => walk(x,
            siblings: siblings && !const {'recent_records', 'usual_spending', 'groups'}.contains(k),
            ours: ours || _ourSentences.contains(k)));
      } else if (v is List) {
        final maps = v.whereType<Map>();
        for (final k in siblings ? {for (final m in maps) ...m.keys} : const <Object?>{}) {
          pair([for (final m in maps) if (m[k] case final num x) x.toDouble()]);
        }
        for (final x in v) {
          walk(x, siblings: siblings, ours: ours);
        }
      }
    }

    walk(facts);
    for (final m in money.allMatches(question)) {
      if (_figureValue(m, bare: true) case final x?) known.add(x);
    }
    final figures = <double>[];
    final before = <String>[]; // the text between each figure and the one before it
    var end = 0;
    for (final m in money.allMatches(answer)) {
      // Written as an amount, though without its symbol: "7,340.50", never a share such as "12.50%".
      final bare = _amountShape.hasMatch(m[2]!) && !answer.startsWith('%', m.end);
      if (_figureValue(m, bare: bare) case final x? when x > 0) {
        figures.add(x);
        before.add(answer.substring(end, m.start));
        end = m.end;
      }
    }
    // An amount to the paisa must be the same one: near one of hundreds of others proves nothing.
    bool near(double a, double b, double share) =>
        (a - b).abs() <= (_toThePaisa(a) ? 0.011 : math.max(1, b.abs() * share));
    final checked = [
      for (final x in figures) known.any((k) => near(x, k, 0.01)) || pairs.any((p) => near(x, p, 0.001))
    ];
    // A sum or difference of two checked figures the answer shows is checked too
    // ("65,000 + 16,000 = 81,000"), and so is a longer sum written out with its result
    // ("1,000 + 2,000 + 3,000 = 6,000"); a chain of sums is checked over the rounds.
    bool addsUp(int i) {
      if (i == 0 || !before[i].contains('=') || before[i].contains('\n')) return false;
      var j = i - 1;
      // "2,000 / 3 orders = 666.67".
      if (_divided.firstMatch(before[i]) case final m?) {
        final n = int.parse(m[1]!);
        return checked[j] && n > 0 && (figures[i] * n - figures[j]).abs() <= math.max(1, n * 0.011);
      }
      var sum = figures[j];
      var all = checked[j];
      while (j > 0 && before[j].contains('+') && !before[j].contains('\n')) {
        j--;
        sum += figures[j];
        all = all && checked[j];
      }
      return all && near(figures[i], sum, 0.001);
    }

    for (var grew = true; grew;) {
      grew = false;
      for (var i = 0; i < figures.length; i++) {
        if (!checked[i] && addsUp(i)) checked[i] = grew = true;
        for (var j = 0; j < figures.length && !checked[i]; j++) {
          for (var k = j + 1; k < figures.length && !checked[i]; k++) {
            if (i == j || i == k || !checked[j] || !checked[k]) continue;
            final (a, b) = (figures[j], figures[k]);
            if (near(figures[i], a + b, 0.001) || near(figures[i], (a - b).abs(), 0.001)) checked[i] = grew = true;
          }
        }
      }
    }
    return (all: figures, unchecked: [for (final (i, x) in figures.indexed) if (!checked[i]) x]);
  }
}
