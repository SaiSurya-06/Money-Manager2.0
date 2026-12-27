import '../finance/input_rules.dart';
import 'execution_plan.dart';

abstract class Planner {
  Future<ExecutionPlan> plan(String query, ConversationMemory memory);
}

/// Amounts as people type them: 50000, 50,000, 1,50,000.50, 2.5k, Rs. 2 lakh, 5 thousand, 1 crore, 500/-.
class AssistantAmounts {
  AssistantAmounts._();

  static final _amount = RegExp(
      r'(₹|\brs\b\.?|\binr\b|\brupees\b)?\s*(?<![\d.,])(\d{1,3}(?:,\d{2,3})+|\d+)(\.\d{1,2})?(?:\s*(k|thousands?|hazaa?r|lakhs?|lacs?|crores?)\b)?(?:\s*/-)?',
      caseSensitive: false);

  static double? _value(RegExpMatch m) {
    final minor = InputRules.minorUnits(
        '${m.group(2)!.replaceAll(',', '')}${m.group(3) ?? ''}');
    if (minor == null) return null;
    final times = switch ((m.group(4) ?? '').toLowerCase()) {
      '' => 1,
      'k' || 'thousand' || 'thousands' || 'hazar' || 'hazaar' => 1000,
      'crore' || 'crores' => 10000000,
      _ => 100000, // lakh, lac
    };
    // At most the 12 whole digits a form accepts, after the unit too.
    if (minor > 99999999999999 ~/ times) return null;
    return minor * times / 100;
  }

  /// A number before "cr" (also a bank's credit mark) or "l" (lakh or litres) is not clear enough to
  /// be a price or a bound. [all] keeps it, so EntryParser can still tell an unclear record.
  static final _unclearUnit = RegExp(r'^\s*(?:cr|l)\b', caseSensitive: false);

  static bool _unclear(String text, RegExpMatch m) => _unclearUnit.hasMatch(text.substring(m.end));

  static double? first(String text) {
    for (final m in _amount.allMatches(text)) {
      if (!_unclear(text, m)) return _value(m);
    }
    return null;
  }

  /// A bare four-digit number after a month name or a word such as "in" or
  /// "by" is a year, not an amount ("a phone in 2026").
  static final _yearCue = RegExp(
      '\\b(?:in|by|during|since|until|till|before|after|year|${RulePlanner._months.keys.join('|')})\\s*\$',
      caseSensitive: false);

  static bool _isYear(String text, RegExpMatch m) =>
      m.group(1) == null &&
      m.group(3) == null &&
      m.group(4) == null &&
      !m.group(0)!.endsWith('/-') &&
      RegExp(r'^(19|20)\d{2}$').hasMatch(m.group(2)!) &&
      _yearCue.hasMatch(text.substring(0, m.start));

  /// Every amount in [text] that is not a year, with where it was found.
  static List<({double value, int start, int end})> all(String text) => [
        for (final m in _amount.allMatches(text))
          if (!_isYear(text, m) && _value(m) != null)
            (value: _value(m)!, start: m.start, end: m.end)
      ];

  /// The price in a question: the first amount marked as money, otherwise the
  /// largest number, so "iPhone 15 for 80,000" is 80,000.
  static double? price(String text) {
    double? largest;
    for (final m in _amount.allMatches(text)) {
      final v = _value(m);
      if (v == null || _isYear(text, m) || _unclear(text, m)) continue;
      if (m.group(1) != null) return v;
      if (largest == null || v > largest) largest = v;
    }
    return largest;
  }
}

class RulePlanner implements Planner {
  final DateTime Function() now;

  RulePlanner({DateTime Function()? now}) : now = now ?? DateTime.now;

  static const _months = {
    'january': 1, 'jan': 1,
    'february': 2, 'feb': 2,
    'march': 3, 'mar': 3,
    'april': 4, 'apr': 4,
    'may': 5,
    'june': 6, 'jun': 6,
    'july': 7, 'jul': 7,
    'august': 8, 'aug': 8,
    'september': 9, 'sept': 9, 'sep': 9,
    'october': 10, 'oct': 10,
    'november': 11, 'nov': 11,
    'december': 12, 'dec': 12,
  };

  static final _monthWord = RegExp(
      '\\b(${_months.keys.join('|')})\\b(?:\\s+(20\\d{2}))?');

  static bool _isModalMay(String clean, RegExpMatch m) =>
      m.group(1) == 'may' &&
      m.group(2) == null &&
      (RegExp(r'\b(i|we|it|you|this|that|they)\s+$').hasMatch(clean.substring(0, m.start)) ||
          RegExp(r'^\s+(i|we|be|have|need)\b').hasMatch(clean.substring(m.end)));

  static List<RegExpMatch> _monthMatches(String clean) => [
        for (final m in _monthWord.allMatches(clean))
          if (!_isModalMay(clean, m)) m
      ];

  /// A year named on its own: "this year", "last year", "in 2025". A number marked as money
  /// ("for 2000 rupees", "in 2000 rs", "2000/-", "2000.50") is an amount, as in AssistantAmounts.
  static final _yearWord = RegExp(
      r'\b(this|last) year\b|\b(?:in|for|during)\s+(20\d{2})\b(?!\.\d|\s*(?:/-|(?:rupees?|rs|inr|k|thousands?|hazaa?r|lakhs?|lacs?|crores?)\b))');

  /// Answers about one month, or about no period, which a named year or day does not change.
  static const monthAnswers = {'budget_status', 'goal_progress', 'comparison', 'affordability', 'income_needed'};

  /// Whether the question itself names a period.
  static bool namesPeriod(String query) {
    final clean = query.toLowerCase();
    return _monthMatches(clean).isNotEmpty ||
        RegExp(r'\b(this|last) month\b').hasMatch(clean) ||
        _yearWord.hasMatch(clean) ||
        _dayWord.hasMatch(clean);
  }

  /// A day or week read as the period: "today", "yesterday" or "last night", "this week",
  /// "past week" or "last 7 days" (the last 7 days, today included), and a weekday: "on Monday" is
  /// the latest Monday, today included, and "last Monday" the one before today, as EntryParser
  /// dates a record. One end of a range ("since yesterday", "till today"), a day ahead ("next
  /// Monday", "by Friday") and a repeating day ("every Monday", "on Mondays") are not read.
  static final _dayWord = RegExp(r'(?<!\b(?:since|till|until|upto|to|from|before|after|every|each|next|by|last)\s+)'
      r'\b(?:(today)|(yesterday|last night)|(?:this|past) week|(?:last|past) 7 days|'
      r'((?:last )?(?:monday|tuesday|wednesday|thursday|friday|saturday|sunday)))\b');

  static const _weekdays = ['monday', 'tuesday', 'wednesday', 'thursday', 'friday', 'saturday', 'sunday'];

  static String _dayFilter(RegExpMatch m) => m[1] != null ? 'today' : m[2] != null ? 'yesterday' : m[3] ?? 'week';

  /// Whether [timeFilter] is a day or week, which is then the period (see [days]), rather than a
  /// filter within the period ("weekend").
  static bool readsDays(String? timeFilter) => days(timeFilter, DateTime(2000)) != null;

  /// The days a day or week [timeFilter] covers, counted back from [today]: the first day and the
  /// day after the last. Null for any other filter.
  static ({DateTime from, DateTime until})? days(String? timeFilter, DateTime today) {
    DateTime back(int n) => DateTime(today.year, today.month, today.day - n);
    final last = timeFilter?.startsWith('last ') ?? false;
    final weekday = _weekdays.indexOf(last ? timeFilter!.substring(5) : timeFilter ?? '');
    if (weekday >= 0) {
      var n = (today.weekday - 1 - weekday) % 7; // DateTime.monday is 1
      if (last && n == 0) n = 7;
      return (from: back(n), until: back(n - 1));
    }
    return switch (timeFilter) {
      'today' => (from: back(0), until: back(-1)),
      'yesterday' => (from: back(1), until: back(0)),
      'week' => (from: back(6), until: back(-1)),
      _ => null,
    };
  }

  /// Whether the question names a month ("November"), as opposed to "last month".
  static bool namesMonth(String query) => _monthMatches(query.toLowerCase()).isNotEmpty;

  static final _sinceMonth = RegExp(r'\bsince\s+$');
  static final _toMonth = RegExp(r'^\s*(?:to|till|until|through|-|–)\s*$');
  static final _betweenMonths = RegExp(r'\bbetween\s+$');
  static final _lastMonths = RegExp(r'\b(?:last|past|previous) (\d{1,2}|two|three|four|five|six) months\b');

  /// The whole months a range in [query] covers ("since October", "October to December", "last 3 months", which
  /// are the full ones before this): the first day and the day after the last. Null when it names no range.
  static ({DateTime from, DateTime until})? monthSpan(String query, DateTime today) {
    final clean = query.toLowerCase();
    if (_lastMonths.firstMatch(clean)?[1] case final n?) {
      final count = int.tryParse(n) ?? const ['two', 'three', 'four', 'five', 'six'].indexOf(n) + 2;
      return (from: DateTime(today.year, today.month - count), until: DateTime(today.year, today.month));
    }
    final named = _monthMatches(clean);
    if (named.isEmpty) return null;
    DateTime start(RegExpMatch m) {
      final month = _months[m[1]]!;
      return DateTime(m[2] != null ? int.parse(m[2]!) : month > today.month ? today.year - 1 : today.year, month);
    }

    final first = named.first;
    var from = start(first);
    final before = clean.substring(0, first.start);
    if (named.length == 2) {
      final joined = clean.substring(first.end, named.last.start);
      if (!_toMonth.hasMatch(joined) && !(_betweenMonths.hasMatch(before) && joined.trim() == 'and')) return null;
      final to = start(named.last);
      // "November to January" starts in the year before.
      if (from.isAfter(to) && first[2] == null) from = DateTime(to.year - 1, from.month);
      return from.isAfter(to) ? null : (from: from, until: DateTime(to.year, to.month + 1));
    }
    if (named.length > 1 || !_sinceMonth.hasMatch(before)) return null;
    return (from: from, until: DateTime(today.year, today.month + 1));
  }

  static final _amountBound = RegExp(
      r'(?:\b(above|below|more than|less than|greater than|over|under)\b|(>=|<=|>|<))\s*(?=(?:₹|rs\b\.?|inr\b|rupees\b)?\s*\d)');

  /// Whether [text] sets an amount bound ("above 500", "less than 2000"), which makes it a
  /// question about records rather than a record to add.
  static bool hasAmountBound(String text) => _amountBound.hasMatch(text.toLowerCase());

  /// A day, a week, a date or a range of time. A plan holds these only as a time filter, so
  /// without one the answer is for the whole month.
  static final _spanWord = RegExp('\\b(?:today|tonight|yesterday|last night|(?:this|last|past|previous|next) week|'
      'next (?:month|year)|(?:last|past|previous|next) (?:few|\\d+) (?:days|weeks|months)|(?:a|per|each|every) (?:day|week)|'
      'daily|weekly|(?:mon|tues|wednes|thurs|fri|satur|sun)days?|since|between|until|till|\\d{1,2}(?:st|nd|rd|th)|'
      '\\d{1,2}\\s+(?:of\\s+)?(?:${_months.keys.join('|')})|(?:${_months.keys.join('|')})\\s+\\d{1,2})\\b');

  /// Questions the overview itself answers.
  static final _overviewWord = RegExp(r'\b(?:review|summary|overview|health|report|status|how am i doing|doing|breakdown|'
      r'where (?:did|does) (?:all )?(?:my|the) money go|save more|save money|spend less|cut (?:back|down))\b');

  /// Whether [plan] answers [question] with the overview only because the planner could not read
  /// it: a review with no filter and no overview word, or one for another day, week or year than
  /// the question names. A period alone does not count as read: "grocery spending this month".
  static bool unmatched(String question, ExecutionPlan plan) {
    final clean = question.toLowerCase();
    // The largest record does not answer which month was the most expensive.
    if (plan.responseType == 'largest_transaction' && _has(clean, '(?:which|what) (?:month|day|week|year)')) return true;
    // A what-if question is answered by the simulation, not the overview.
    if (plan.responseType != 'financial_review' || _has(clean, 'what if|simulate|suppose')) return false;
    // The day or week the plan holds is read; any other day, week or date is not.
    final day = _dayWord.firstMatch(clean);
    final missedSpan = _spanWord.hasMatch(
        day != null && _dayFilter(day) == plan.timeFilter ? clean.replaceRange(day.start, day.end, ' ') : clean);
    final missedYear = _yearWord
            .allMatches(clean)
            .any((m) => m[2] == null ? plan.targetMonth != null : int.parse(m[2]!) != plan.targetYear) ||
        AssistantAmounts._amount
            .allMatches(clean)
            .any((m) => AssistantAmounts._isYear(clean, m) && int.parse(m[2]!) != plan.targetYear);
    final filtered = plan.merchant != null ||
        plan.category != null ||
        plan.minAmount != null ||
        plan.maxAmount != null ||
        plan.paymentMethod != null ||
        plan.timeFilter != null ||
        plan.targetType != null;
    // The review gives totals, never an average ("average spending on upi").
    return missedSpan || missedYear || _has(clean, 'average') || (!filtered && !_overviewWord.hasMatch(clean));
  }

  static const _spendWords = 'spend|spent|spending|paid|pay|how much';

  static bool _has(String clean, String words) =>
      RegExp('\\b(?:$words)\\b').hasMatch(clean);

  /// "last month" as one side of a pair ("compare with last month", "this month vs last month"),
  /// which a comparison sets against this month.
  static final _lastMonthPaired = RegExp(r'\bthis month\b|\b(?:with|to|vs|versus|against|than|and)\s+last month\b|'
      r'\blast month\s+(?:with|to|vs|versus|against|than|and)\b');

  @override
  Future<ExecutionPlan> plan(String query, ConversationMemory memory) async {
    final clean = query.toLowerCase();
    final today = now();

    // A month later than the current one, with no year typed, is last year's.
    (int, int) resolve(RegExpMatch m) {
      final month = _months[m.group(1)]!;
      final typed = m.group(2);
      return (month, typed != null ? int.parse(typed) : (month > today.month ? today.year - 1 : today.year));
    }

    final named = _monthMatches(clean);
    // "earn vs spend" or "compare income and expenses" sets income against spending, which the income
    // answer shows, unless two months are named or paired ("... this month vs last month").
    final incomeVsSpending = named.length < 2 &&
        !(_has(clean, 'last month') && _lastMonthPaired.hasMatch(clean)) &&
        _has(clean, 'income|earn|earned|earning|earnings|salary') &&
        _has(clean, 'spend|spending|spent|expense|expenses');
    final isComparison = (!incomeVsSpending && _has(clean, 'compare|compared|comparison|vs|versus')) ||
        (_has(clean, 'why') && _has(clean, 'increase|increased|decrease|decreased'));

    int targetMonth = today.month;
    int targetYear = today.year;
    int? comparisonMonth;
    int? comparisonYear;

    final lastMonth = DateTime(today.year, today.month - 1);
    if (named.isNotEmpty) {
      (targetMonth, targetYear) = resolve(named.first);
    } else if (_has(clean, 'last month') && !(isComparison && _lastMonthPaired.hasMatch(clean))) {
      // "Why did my expenses increase last month?" asks about last month, against the one before.
      targetMonth = lastMonth.month;
      targetYear = lastMonth.year;
    }

    if (isComparison) {
      if (named.length > 1) {
        (comparisonMonth, comparisonYear) = resolve(named[1]);
      } else {
        final before = DateTime(targetYear, targetMonth - 1);
        comparisonMonth = before.month;
        comparisonYear = before.year;
      }
    }

    double? minAmount;
    double? maxAmount;
    final bound = _amountBound.firstMatch(clean);
    if (bound != null) {
      final value = AssistantAmounts.first(clean.substring(bound.end));
      final op = bound.group(1) ?? bound.group(2)!;
      if (const {'above', 'more than', 'greater than', 'over', '>', '>='}.contains(op)) {
        minAmount = value;
      } else {
        maxAmount = value;
      }
    }

    String? targetType;
    if (_has(clean, 'spend|spent|expense|expenses|paid')) {
      targetType = 'expense';
    }

    String? paymentMethod;
    for (final method in const ['upi', 'cash', 'card']) {
      if (_has(clean, method)) {
        paymentMethod = method;
        break;
      }
    }

    const semanticSynonyms = {
      'Transport': ['goa', 'vacation', 'holiday', 'trip', 'fuel', 'flight', 'hotel', 'train', 'bus', 'uber', 'ola', 'travel', 'transport'],
      'Food': ['coffee', 'cafe', 'latte', 'starbucks', 'ccd', 'barista', 'swiggy', 'zomato', 'pizza', 'kfc', 'mcdonalds', 'burger', 'dining', 'restaurant', 'food', 'delivery', "domino's", 'dominos'],
      'Utilities': ['electricity', 'water', 'gas', 'power', 'internet', 'wifi', 'recharge', 'bill', 'utilities'],
      'Entertainment': ['netflix', 'spotify', 'movie', 'cinema', 'youtube', 'prime', 'game', 'playstation', 'entertainment']
    };

    String? category;
    for (final entry in semanticSynonyms.entries) {
      if (_has(clean, '(?:${entry.value.map(RegExp.escape).join('|')})s?')) {
        category = entry.key;
        break;
      }
    }

    String? merchant;
    for (final m in const ["domino's", 'domino', 'swiggy', 'zomato', 'netflix', 'spotify', 'starbucks', 'amazon', 'uber', 'ola']) {
      if (_has(clean, RegExp.escape(m))) {
        merchant = m;
        // A named merchant is searched by name, whatever category it was filed under.
        category = null;
        break;
      }
    }

    if (merchant == null && category == null) {
      // Only a name introduced by "at", "from" or "on" is a search term.
      const notNames = {
        'the', 'my', 'this', 'last', 'all', 'each', 'every', 'average', 'month',
        'account', 'accounts', 'weekends', 'weekend', 'upi', 'cash', 'card',
        'salary', 'income', 'what', 'which', 'today', 'yesterday', 'first',
      };
      for (final m in RegExp(r"\b(?:at|from|on)\s+([a-z][a-z0-9'&]*)").allMatches(clean)) {
        final word = m.group(1)!;
        // A weekday ("on Monday", "on Sundays") is a day, never a name.
        if (notNames.contains(word) || _months.containsKey(word) || _weekdays.contains(word.replaceFirst(RegExp(r's$'), ''))) {
          continue;
        }
        if (const {'rent', 'health', 'other'}.contains(word)) {
          category = word;
        } else {
          merchant = word;
        }
        break;
      }
    }

    String intent = 'search';
    String responseType = 'financial_review';

    if (_has(clean, 'what if|simulate|suppose')) {
      intent = 'forecast';
    } else if (isComparison) {
      intent = 'compare';
      responseType = 'comparison';
    } else if (_has(clean, 'budget|budgets')) {
      intent = 'budget';
      responseType = 'budget_status';
    } else if (_has(clean, 'afford') || (_has(clean, 'buy') && !_has(clean, 'did (?:i|we) buy'))) {
      intent = 'decision';
      responseType = 'affordability';
      // A purchase question is about all of the user's money, not about rows
      // that happen to match the item or its price.
      merchant = category = paymentMethod = targetType = null;
      minAmount = maxAmount = null;
    } else if ((_has(clean, 'earn|earning|earnings|income|salary') && _has(clean, 'need|needed|should|enough|meet|cover')) ||
        (_has(clean, 'average') &&
            _has(clean, 'spend|spending|spent|expense|expenses') &&
            // Only the plain monthly average: an average of some payments, or over a period or
            // days of its own, is answered from those rows.
            merchant == null &&
            category == null &&
            paymentMethod == null &&
            minAmount == null &&
            maxAmount == null &&
            !namesPeriod(query) &&
            !_has(clean, 'weekends?|days?|daily|weeks?|weekly|years?|yearly'))) {
      // Worked out from the full-month averages, not from this month's rows.
      responseType = 'income_needed';
      merchant = category = paymentMethod = targetType = null;
      minAmount = maxAmount = null;
    } else if (_has(clean, '(?:savings?|saving) rate|rate of saving') ||
        (_has(clean, 'did i save|have i saved|how much (?:did|have) i save') && !_has(clean, 'goal|goals'))) {
      // How much of income was kept, not progress toward goals.
      responseType = 'savings_rate';
    } else if (_has(clean, 'save more|save money|spend less|cut (?:back|down)') && !_has(clean, 'goal|goals')) {
      // How to save is about where the money goes, not the goal list: the spending named, or
      // the month overview.
      if (merchant != null) {
        intent = responseType = 'merchant_search';
      } else if (category != null) {
        intent = responseType = 'category_spending';
      } else {
        targetType = null;
      }
    } else if (_has(clean, 'goal|goals|save|saving|savings(?! account)')) {
      intent = 'budget';
      responseType = 'goal_progress';
    } else if (_has(clean, 'big|biggest|large|largest|max|highest|most expensive')) {
      responseType = 'largest_transaction';
    } else if (_has(clean, 'balance|balances|available cash|money left|wallet|bank|checkings?|savings account|how much do i have|how much money|'
        'net worth|networth')) {
      intent = 'balance';
      responseType = 'account_balance';
    } else if (_has(clean, 'recent|latest|last payments|history|transaction log|past transactions|last transaction|did (?:i|we) buy')) {
      responseType = 'recent_transactions';
      // What was bought is the spending only.
      if (_has(clean, 'did (?:i|we) buy')) targetType = 'expense';
    } else if (_has(clean, 'bill|bills|due|upcoming') &&
        // Spending on a named utility ("spent on electricity bill") is answered as that spending.
        !(_has(clean, 'electricity|water|gas|power|internet|wifi|recharge|utilities') &&
            _has(clean, _spendWords) &&
            !_has(clean, 'due|upcoming|when|next'))) {
      responseType = 'bills_due';
      merchant = category = targetType = null;
    } else if (_has(clean, 'owe|loans?|debts?|emis?') && targetType == null && merchant == null) {
      // What is still owed. Spending on a loan ("spent on EMI") is answered as spending.
      intent = 'balance';
      responseType = 'account_balance';
    } else if (_has(clean, 'salary|income|earn|earning|earnings|earned|received|got')) {
      // Money from a name ("got from freelancing") is searched by that name; salary stays income.
      if (merchant != null && !_has(clean, 'salary') && _has(clean, 'from ${RegExp.escape(merchant)}')) {
        intent = responseType = 'merchant_search';
      } else {
        responseType = 'income_summary';
        merchant = category = targetType = null;
      }
    } else if (_has(clean, 'subscription|subscriptions|recurring') ||
        // "spent on Netflix" is the Netflix spending, not the list of recurring payments.
        (_has(clean, 'netflix|spotify') && !_has(clean, _spendWords))) {
      responseType = 'subscription_summary';
      merchant = category = targetType = null;
    } else if (merchant != null) {
      intent = 'merchant_search';
      responseType = 'merchant_search';
    } else if (category != null) {
      intent = 'category_spending';
      responseType = 'category_spending';
    }

    // With no month named, a year named on its own is the period, and so is a day or week.
    final ownPeriod = named.isEmpty && !_has(clean, 'this month|last month') && intent != 'forecast' &&
        !monthAnswers.contains(responseType);
    final year = ownPeriod ? _yearWord.firstMatch(clean) : null;
    var day = ownPeriod && year == null ? _dayWord.firstMatch(clean) : null;
    // "How am I doing today?" means now: the month overview answers it.
    if (day?[1] != null &&
        responseType == 'financial_review' &&
        targetType == null &&
        _overviewWord.hasMatch(clean) &&
        !_has(clean, '$_spendWords|bought|buy|income|earn|earned|earning|earnings|salary|money go')) {
      day = null;
    }
    // A day or week is read by its dates. The latest entries are the latest of all, so a month just
    // begun still shows the last ones.
    final allDates = day != null || (responseType == 'recent_transactions' && !namesPeriod(query));

    return ExecutionPlan(
      intent: intent,
      responseType: responseType,
      merchant: merchant,
      category: category,
      minAmount: minAmount,
      maxAmount: maxAmount,
      targetMonth: year == null && !allDates ? targetMonth : null,
      targetYear: allDates
          ? null
          : year == null
              ? targetYear
              : year[2] != null
                  ? int.parse(year[2]!)
                  : today.year - (year[1] == 'last' ? 1 : 0),
      comparisonMonth: comparisonMonth,
      comparisonYear: comparisonYear,
      paymentMethod: paymentMethod,
      // Records have dates but no reliable time of day, so there is no night filter.
      timeFilter: day != null
          ? _dayFilter(day)
          : _has(clean, 'weekend|weekends')
              ? 'weekend'
              : null,
      targetType: targetType,
      requiredTools: responseType == 'account_balance'
          ? ['account']
          : ['transaction', 'budget', 'goal', 'account', 'subscription'],
      requiredStrategies: ['comparison', 'anomaly'],
      needsForecast: true,
      needsDecision: intent == 'decision',
      needsCoaching: true,
      confidence: 1.0,
    );
  }
}
