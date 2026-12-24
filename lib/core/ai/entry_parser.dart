import '../../models/account.dart';
import '../agent/planner.dart';
import '../finance/input_rules.dart';

/// A record the user typed, such as "spent 100 on pani puri". The category is
/// chosen afterwards, on the phone, from the user's own history.
class ParsedEntry {
  final String type; // expense, income or transfer
  final double amount;
  final String title;
  final DateTime date;

  /// The account the money left (expense, transfer) or arrived in (income),
  /// when the text named one.
  final int? accountId;

  /// Where a transfer went, when the text named it.
  final int? toAccountId;

  const ParsedEntry({
    required this.type,
    required this.amount,
    required this.title,
    required this.date,
    this.accountId,
    this.toAccountId,
  });
}

/// Reads a typed record without any network call. Returns null when the text
/// is a question, or when it is not certain what was typed, so nothing is
/// ever saved from a guess.
class EntryParser {
  EntryParser._();

  static const _expenseVerbs = {
    'spent', 'spend', 'paid', 'pay', 'bought', 'purchased', 'gave', 'kharcha', 'kharch', 'kharche', 'bhara',
  };
  static const _incomeVerbs = {'received', 'got', 'earned', 'credited'};
  static const _transferVerbs = {'transferred', 'transfer', 'moved', 'move', 'sent'};
  // Verbs that say someone paid, without "transfer" and "move", which are also nouns ("via bank transfer").
  static const _payingVerbs = {..._expenseVerbs, 'transferred', 'moved', 'sent'};
  // Someone else paid the user: "ravi paid me 500", "client paid us 50000", "ravi transferred 500 to me".
  // "us" before another word is the country: "paid US visa fee 16000", "moved 2000 to US stocks".
  static final _toMe = RegExp(
      r'\b(?:paid|pay|gave|sent|send|transferred|transfer|to)\s+(me|us(?!\s+(?!(?:in|into|for|on|via|by|from|rs|inr)\b)[a-z]))\b');
  static final _gotPaid = RegExp(r'\b(?:got|get)\s+paid\b');
  // A card's bill right after its name ("sbi card bill", "sbi cc dues"), or a card bill unnamed. A bare
  // "card payment" is how a purchase was paid ("lunch 500 by card payment"), not a bill.
  static final _billAfter = RegExp(r'^\s+(?:credit\s+)?(?:card\s+|cc\s+)?(?:bill|due|dues|payment)\b');
  static final _cardBill = RegExp(r'\b(?:card|cc)\s+(?:bill|due|dues)\b|\b(?:credit\s+card|cc)\s+payment\b');
  static const _toWords = {'to', 'into', 'towards'};

  /// The titles a record gets when its text names nothing but the money ("got paid 50000"): they say
  /// nothing about its category.
  static const fallbackTitles = {'Income', 'Expense', 'Transfer'};

  /// Whether [text] pays a card bill ("paid 12000 credit card bill"), whether or not it names the card.
  static bool isCardBill(String text) => _cardBill.hasMatch(text.toLowerCase());
  static const _questionStarts = {
    'how', 'what', 'why', 'when', 'where', 'which', 'who', 'show', 'list', 'compare', 'did', 'do',
    'does', 'can', 'could', 'should', 'is', 'are', 'am', 'will', 'tell', 'give', 'find', 'total',
  };
  static const _fillers = {
    'on', 'for', 'at', 'to', 'from', 'in', 'into', 'towards', 'via', 'using', 'by', 'with', 'of', 'the',
    'a', 'an', 'rs', 'inr', 'rupees', 'today', 'yesterday', 'my', 'and', 'i', 'just', 'ko', 'ka', 'ke',
  };

  static DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

  /// Whether [text] reads like a question rather than a record.
  static bool looksLikeQuestion(String text) {
    final clean = text.trim().toLowerCase();
    if (clean.contains('?')) return true;
    final first = RegExp(r'[a-z]+').firstMatch(clean)?.group(0);
    return first != null && _questionStarts.contains(first);
  }

  static final _asks = RegExp(
      r'\b(?:how\s+(?:much|many|long)|why|when\s+will|where\s+should|should\s+i|can\s+i|could\s+i|am\s+i|'
      r'is\s+(?:it|that|this)\s+(?:too|enough|ok|okay|good|bad|fine|normal|high)|'
      r'kitn[aei]|kahan|kab|kyun|kya|kis|kaun|dikhao|batao)\b', // and Hindi: "500 se zyada kharcha kahan hua"
      caseSensitive: false);

  /// Whether [text] asks something, also when a figure comes first ("my salary is 50000 how much can
  /// i save"). The assistant chat answers these rather than sending them to Quick add.
  static bool asksSomething(String text) => looksLikeQuestion(text) || _asks.hasMatch(text);

  /// Whether [text] reads like a record (a money verb and an amount), even if
  /// [parse] could not read every part of it.
  static bool looksLikeEntry(String text) {
    if (looksLikeQuestion(text) || AssistantAmounts.all(text).isEmpty) return false;
    final verbs = {..._expenseVerbs, ..._incomeVerbs, ..._transferVerbs};
    return RegExp(r'[a-z]+').allMatches(text.toLowerCase()).any((m) => verbs.contains(m.group(0)));
  }

  // shortcut: the shared amount reader (planner.dart) does not know these words yet; once it reads
  // them, nothing follows its matches here and this can go.
  static final _numberWord = RegExp(r'^\s*(thousands?|hazaa?r|crores?)\b', caseSensitive: false);
  // After an amount, "Cr" is a bank's credit mark and "L" is lakh or litres: not clear enough to save.
  static final _unclearUnit = RegExp(r'(?<![\d.,])\d[\d,]*(?:\.\d{1,2})?\s*(?:cr|l)\b', caseSensitive: false);
  static final _unclearAfter = RegExp(r'^\s*(?:cr|l)\b', caseSensitive: false);

  /// The amounts in [text] with where they were found, as [AssistantAmounts.all] reads them, and also
  /// "5 thousand", "2 hazar", "1 crore" and "Rs. 500/-". Null when an amount is not clear ("1.2 cr",
  /// "2.5L") or has more than the 12 whole digits a form accepts. With [dropUnclear] an unclear amount
  /// is only left out, so "petrol 5 l 500" still holds the 500 the AI's amount is checked against.
  static List<({double value, int start, int end})>? amounts(String text, {bool dropUnclear = false}) {
    if (!dropUnclear && _unclearUnit.hasMatch(text)) return null;
    final found = <({double value, int start, int end})>[];
    for (final a in AssistantAmounts.all(text)) {
      if (dropUnclear && _unclearAfter.hasMatch(text.substring(a.end))) continue;
      var minor = (a.value * 100).round();
      var end = a.end;
      final word = _numberWord.firstMatch(text.substring(end));
      if (word != null) {
        minor *= word[1]!.toLowerCase().startsWith('crore') ? 10000000 : 1000;
        end += word.end;
      }
      if (text.startsWith('/-', end)) end += 2;
      if (minor >= 1e14) return null;
      found.add((value: minor / 100, start: a.start, end: end));
    }
    return found;
  }

  static const _monthNames =
      r'jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|june?|july?|aug(?:ust)?|sep(?:t(?:ember)?)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?';
  static const _dayNumber = r'0?[1-9]|[12]\d|3[01]'; // a number that can be a day of the month
  static const _weekdays = ['monday', 'tuesday', 'wednesday', 'thursday', 'friday', 'saturday', 'sunday'];
  static final _datePatterns = [
    RegExp(r'\bday before yesterday\b|\byesterday\b|\btoday\b|\blast\s+night\b', caseSensitive: false),
    RegExp(r'\b(\d{1,3})\s+days?\s+(?:ago|back)\b', caseSensitive: false),
    // "5 nov", "5th of November 2025"
    RegExp('(?<![\\d.,/])($_dayNumber)(?:st|nd|rd|th)?\\s*(?:of\\s+)?($_monthNames)\\b\\.?(?:,?\\s*(\\d{4})\\b)?',
        caseSensitive: false),
    // "nov 5", "November 5th, 2025"
    RegExp('\\b($_monthNames)\\.?\\s+($_dayNumber)(?:st|nd|rd|th)?(?![\\d.,/])(?:,?\\s*(\\d{4})\\b)?',
        caseSensitive: false),
    // Day first, as written in India: "5/11", "05-11-2025". Without a year it must follow "on",
    // and never before a unit ("1/2 kg").
    RegExp(r'(?<![\d.,/])(\d{1,2})[/-](\d{1,2})[/-](\d{4}|\d{2})(?![\d/])', caseSensitive: false),
    RegExp(r'(?<=\bon\s)(\d{1,2})[/-](\d{1,2})(?![\d/.,])(?!\s*(?:kg|g|gm|l|ml|ltr|litres?|dozen|plates?|packets?|pieces?|pcs|cups?|bottles?)\b)',
        caseSensitive: false),
    RegExp(r'\b(last\s+)?(monday|tuesday|wednesday|thursday|friday|saturday|sunday)\b', caseSensitive: false),
    // "on 5th", "on the 21st from HDFC": the latest such day up to today. It must end the phrase, so
    // "on 2nd plate" stays a number.
    RegExp('\\bon\\s+(?:the\\s+)?($_dayNumber)(?:st|nd|rd|th)\\b(?=\\s*(?:\$|[.,!;]|(?:from|in|via|using|by|with)\\b))',
        caseSensitive: false),
  ];

  // A time but no day: "paid 5000 rent last month". "for last month" and "last month's rent" are paid
  // now, so today is right for them.
  static final _vaguePeriod =
      RegExp(r"(?<!\bfor\s+)\b(?:last|next)\s+(?:week|month|year)\b(?!['’]s)", caseSensitive: false);

  /// Whether [text] names a time but no day ("paid 5000 rent last month"), so the day must be asked.
  static bool needsDay(String text) => readDate(text)?.date == null && _vaguePeriod.hasMatch(text);

  /// The day [text] names, and [text] with that date blanked to spaces (same
  /// length, so positions in it still match). date is null when no date is
  /// written. Returns null when a date is written but is not a real day, or
  /// when two dates are written.
  static ({DateTime? date, String rest})? readDate(String text, {DateTime? today}) {
    final now = _day(today ?? DateTime.now());
    for (var i = 0; i < _datePatterns.length; i++) {
      // A weekday or "on 5th" next to "last month" may be in either month, so that day is not known.
      if (i >= 6 && _vaguePeriod.hasMatch(text)) continue;
      final m = _datePatterns[i].firstMatch(text);
      if (m == null) continue;
      final rest = text.replaceRange(m.start, m.end, ' ' * (m.end - m.start));
      if (_datePatterns.any((p) => p.hasMatch(rest))) return null;
      final date = _dateOf(i, m, now);
      if (date == null) return null;
      final limits = InputRules.dateLimits(null, today: now);
      if (date.isBefore(limits.first) || date.isAfter(limits.last)) return null;
      return (date: date, rest: rest);
    }
    return (date: null, rest: text);
  }

  static DateTime? _dateOf(int pattern, RegExpMatch m, DateTime now) {
    // A day with no year that would be in the future is last year's ("30 dec" typed on 2 Jan).
    DateTime? build(int day, int month, String? year) {
      var y = year == null ? now.year : int.parse(year);
      if (year != null && year.length == 2) y += 2000;
      var d = DateTime(y, month, day);
      if (d.month != month || d.day != day) return null; // 31 nov, 29 feb in a normal year
      if (year == null && d.isAfter(now)) {
        d = DateTime(y - 1, month, day);
        if (d.month != month) return null;
      }
      return d;
    }

    int monthOf(String name) {
      final key = name.toLowerCase().substring(0, 3);
      return const ['jan', 'feb', 'mar', 'apr', 'may', 'jun', 'jul', 'aug', 'sep', 'oct', 'nov', 'dec']
              .indexOf(key) +
          1;
    }

    switch (pattern) {
      case 0: // yesterday and last night are 1 day back
        final w = m.group(0)!.toLowerCase();
        return now.subtract(Duration(days: w == 'today' ? 0 : w.startsWith('day') ? 2 : 1));
      case 1:
        return now.subtract(Duration(days: int.parse(m.group(1)!)));
      case 2:
        return build(int.parse(m.group(1)!), monthOf(m.group(2)!), m.group(3));
      case 3:
        return build(int.parse(m.group(2)!), monthOf(m.group(1)!), m.group(3));
      case 4:
      case 5:
        final month = int.parse(m.group(2)!);
        if (month < 1 || month > 12) return null;
        return build(int.parse(m.group(1)!), month, pattern == 4 ? m.group(3) : null);
      case 7:
        // This month's, else last month's; a day that month lacks (31 in November) is refused.
        final day = int.parse(m.group(1)!);
        var d = DateTime(now.year, now.month, day);
        if (d.isAfter(now)) d = DateTime(now.year, now.month - 1, day);
        return d.day == day ? d : null;
      default:
        // "monday" is the latest Monday up to today; "last monday" is before today.
        final back = (now.weekday - (_weekdays.indexOf(m.group(2)!.toLowerCase()) + 1)) % 7;
        return now.subtract(Duration(days: back == 0 && m.group(1) != null ? 7 : back));
    }
  }

  static ParsedEntry? parse(String text, List<Account> accounts, {DateTime? today}) {
    if (text.trim().isEmpty || looksLikeQuestion(text)) return null;
    final dated = readDate(text, today: today);
    if (dated == null) return null; // a date that is not a real day: save nothing
    if (dated.date == null && _vaguePeriod.hasMatch(text)) return null; // which day is not known
    text = dated.rest;
    final lower = text.toLowerCase();
    final named = _namedAccounts(lower, accounts);

    final found = amounts(withoutAccountNames(text, accounts));
    if (found == null || found.length != 1) return null; // none, unclear, or more than one: not sure which
    final amount = found.single;
    if (amount.value <= 0) return null;

    final tokens = RegExp(r"[a-z]+").allMatches(lower).map((m) => m.group(0)!).toList();
    final words = tokens.toSet();

    String? type;
    final toMe = _toMe.firstMatch(lower)?[1]; // "me" or "us"
    final gotPaid = _gotPaid.hasMatch(lower);
    if (toMe != null || gotPaid) {
      // "ravi paid me 500", "got paid 50000": money that came in. A second paying verb ("spent 800 on cab,
      // office will pay me back") means the user paid as well: not sure which way it went.
      if (tokens.where(_payingVerbs.contains).length > 1) return null;
      type = 'income';
    } else if (words.any(_transferVerbs.contains)) {
      // "sent 500 to Ravi" is spending unless it names one of the user's accounts as the target.
      final target = _after(lower, _toWords, named);
      type = (words.contains('sent') && !words.any({'transferred', 'transfer', 'moved', 'move'}.contains))
          ? (target != null ? 'transfer' : 'expense')
          : 'transfer';
    } else {
      final spent = words.any(_expenseVerbs.contains);
      final got = words.any(_incomeVerbs.contains);
      // Both ways at once, or "got shoes for 2000", which is a purchase: not sure which way it went.
      if (spent && got) return null;
      if (words.contains('got') && RegExp(r'\bfor\s*$').hasMatch(lower.substring(0, amount.start))) return null;
      type = spent ? 'expense' : (got || words.contains('salary') ? 'income' : null);
    }
    if (type == null) return null;

    int? accountId;
    int? toAccountId;
    if (type == 'expense') {
      // A card bill paid ("paid 12000 to SBI Card", "paid sbi card bill") moves money into the card: it is
      // not spending. "paid 1500 electricity bill on sbi card" stays a purchase on the card.
      final cards = {for (final a in accounts) if (a.type == 'Credit Card') a.id};
      toAccountId = named
          .where((a) => cards.contains(a.id) &&
              (_after(lower, _toWords, [a]) != null || _billAfter.hasMatch(lower.substring(a.at + a.name.length))))
          .firstOrNull
          ?.id;
      if (toAccountId != null) {
        type = 'transfer';
      } else if (_cardBill.hasMatch(lower) && !named.any((a) => cards.contains(a.id))) {
        return null; // "paid 12000 credit card bill": a card bill, but not which card
      }
    }
    if (type == 'transfer') {
      toAccountId ??= _after(lower, _toWords, named) ?? (named.length >= 2 ? named[1].id : null);
      accountId = _after(lower, const {'from'}, named) ??
          named.map<int?>((a) => a.id).firstWhere((id) => id != toAccountId, orElse: () => null);
      if (toAccountId != null && toAccountId == accountId) return null;
      // No target named: the quick-add box asks which account it went to.
    } else if (named.length == 1) {
      accountId = named.single.id;
    } else if (named.length > 1) {
      return null; // two accounts named for one payment: ask through the form instead
    }

    final date = dated.date ?? _day(today ?? DateTime.now());
    final title = _title(text, amount.start, amount.end, named, skip: {if (toMe != null) toMe, if (gotPaid) 'get'});
    return ParsedEntry(
      type: type,
      amount: amount.value,
      title: title.isNotEmpty ? title : (type == 'income' ? 'Income' : type == 'transfer' ? 'Transfer' : 'Expense'),
      date: date,
      accountId: accountId,
      toAccountId: toAccountId,
    );
  }

  /// [text] with the names of the active [accounts] it names blanked to spaces (same length, so positions
  /// in it still match), so the digits in "HDFC 1234" are not read as an amount.
  static String withoutAccountNames(String text, List<Account> accounts) {
    var scan = text;
    for (final a in _namedAccounts(text.toLowerCase(), accounts)) {
      scan = scan.replaceAllMapped(RegExp('(?<![a-z0-9])${RegExp.escape(a.name)}(?![a-z0-9])', caseSensitive: false),
          (m) => ' ' * m[0]!.length);
    }
    return scan;
  }

  /// Active accounts whose name appears in [lower] as whole words, in the order they appear.
  static List<({int id, int at, String name})> _namedAccounts(String lower, List<Account> accounts) {
    final found = <({int id, int at, String name})>[];
    for (final a in accounts) {
      if (a.id == null || a.isArchived) continue;
      final name = a.name.toLowerCase().trim();
      if (name.isEmpty) continue;
      final m = RegExp('(?<![a-z0-9])${RegExp.escape(name)}(?![a-z0-9])').firstMatch(lower);
      if (m != null) found.add((id: a.id!, at: m.start, name: name));
    }
    // "HDFC Savings" also contains "HDFC": keep only the longer name there.
    found.removeWhere((a) => found.any((b) =>
        b.name.length > a.name.length && b.at <= a.at && a.at + a.name.length <= b.at + b.name.length));
    found.sort((x, y) => x.at.compareTo(y.at));
    return found;
  }

  /// The account named right after one of [words] ("from HDFC", "to Cash", "into SBI Card").
  static int? _after(String lower, Set<String> words, List<({int id, int at, String name})> named) {
    for (final a in named) {
      final before = lower.substring(0, a.at).trimRight();
      if (words.any((w) => before.endsWith(' $w') || before == w)) return a.id;
    }
    return null;
  }

  /// What the money was for: the text without the amount, the verb, account
  /// names, date words and the small words around them.
  static String _title(String text, int amountStart, int amountEnd,
      List<({int id, int at, String name})> named, {Set<String> skip = const {}}) {
    var rest = '${text.substring(0, amountStart)} ${text.substring(amountEnd)}';
    for (final a in named) {
      rest = rest.replaceAll(RegExp('(?<![a-z0-9])${RegExp.escape(a.name)}(?![a-z0-9])', caseSensitive: false), ' ');
    }
    final verbs = {..._expenseVerbs, ..._incomeVerbs, ..._transferVerbs};
    final tokens = rest
        .replaceAll(RegExp(r'(?:₹|[,.!])'), ' ')
        .split(RegExp(r'\s+'))
        .where((t) => t.isNotEmpty && !verbs.contains(t.toLowerCase()) && !skip.contains(t.toLowerCase()))
        .toList();
    while (tokens.isNotEmpty && _fillers.contains(tokens.first.toLowerCase())) {
      tokens.removeAt(0);
    }
    while (tokens.isNotEmpty && _fillers.contains(tokens.last.toLowerCase())) {
      tokens.removeLast();
    }
    if (tokens.isEmpty) return '';
    final joined = tokens.join(' ');
    return joined.length > 60 ? joined.substring(0, 60).trim() : '${joined[0].toUpperCase()}${joined.substring(1)}';
  }

  /// The id of the account [words] names, for account words the AI picked out.
  static int? matchAccount(String? words, List<Account> accounts) {
    if (words == null || words.trim().isEmpty) return null;
    final lower = words.toLowerCase();
    final named = _namedAccounts(lower, accounts);
    if (named.length == 1) return named.single.id;
    // "hdfc" for an account called "HDFC Savings".
    final partial = [
      for (final a in accounts)
        if (a.id != null && !a.isArchived && a.name.toLowerCase().contains(lower.trim())) a.id!
    ];
    return partial.length == 1 ? partial.single : null;
  }
}
