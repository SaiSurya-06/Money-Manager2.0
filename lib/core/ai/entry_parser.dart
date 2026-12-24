import '../../models/account.dart';
import '../agent/planner.dart';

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

  static const _expenseVerbs = {'spent', 'spend', 'paid', 'pay', 'bought', 'purchased', 'gave'};
  static const _incomeVerbs = {'received', 'got', 'earned', 'credited'};
  static const _transferVerbs = {'transferred', 'transfer', 'moved', 'move', 'sent'};
  static const _questionStarts = {
    'how', 'what', 'why', 'when', 'where', 'which', 'who', 'show', 'list', 'compare', 'did', 'do',
    'does', 'can', 'could', 'should', 'is', 'are', 'am', 'will', 'tell', 'give', 'find', 'total',
  };
  static const _fillers = {
    'on', 'for', 'at', 'to', 'from', 'in', 'into', 'via', 'using', 'by', 'with', 'of', 'the', 'a',
    'an', 'rs', 'inr', 'rupees', 'today', 'yesterday', 'my', 'and', 'i', 'just',
  };

  static DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

  /// Whether [text] reads like a question rather than a record.
  static bool looksLikeQuestion(String text) {
    final clean = text.trim().toLowerCase();
    if (clean.contains('?')) return true;
    final first = RegExp(r'[a-z]+').firstMatch(clean)?.group(0);
    return first != null && _questionStarts.contains(first);
  }

  /// Whether [text] reads like a record (a money verb and an amount), even if
  /// [parse] could not read every part of it.
  static bool looksLikeEntry(String text) {
    if (looksLikeQuestion(text) || AssistantAmounts.all(text).isEmpty) return false;
    final verbs = {..._expenseVerbs, ..._incomeVerbs, ..._transferVerbs};
    return RegExp(r'[a-z]+').allMatches(text.toLowerCase()).any((m) => verbs.contains(m.group(0)));
  }

  static ParsedEntry? parse(String text, List<Account> accounts, {DateTime? today}) {
    final now = _day(today ?? DateTime.now());
    if (text.trim().isEmpty || looksLikeQuestion(text)) return null;
    final lower = text.toLowerCase();

    final amounts = AssistantAmounts.all(text);
    if (amounts.length != 1) return null; // none, or more than one: not sure which is the amount
    final amount = amounts.single;
    if (amount.value <= 0) return null;

    final words = RegExp(r"[a-z]+").allMatches(lower).map((m) => m.group(0)!).toSet();
    final named = _namedAccounts(lower, accounts);

    String? type;
    if (words.any(_transferVerbs.contains)) {
      // "sent 500 to Ravi" is spending unless it names one of the user's accounts as the target.
      final target = _after(lower, 'to', named);
      type = (words.contains('sent') && !words.any({'transferred', 'transfer', 'moved', 'move'}.contains))
          ? (target != null ? 'transfer' : 'expense')
          : 'transfer';
    } else if (words.any(_expenseVerbs.contains)) {
      type = 'expense';
    } else if (words.any(_incomeVerbs.contains) || words.contains('salary')) {
      type = 'income';
    }
    if (type == null) return null;

    int? accountId;
    int? toAccountId;
    if (type == 'transfer') {
      toAccountId = _after(lower, 'to', named) ?? (named.length >= 2 ? named[1].id : null);
      accountId = _after(lower, 'from', named) ??
          named.map<int?>((a) => a.id).firstWhere((id) => id != toAccountId, orElse: () => null);
      if (toAccountId == null || toAccountId == accountId) return null;
    } else if (named.length == 1) {
      accountId = named.single.id;
    } else if (named.length > 1) {
      return null; // two accounts named for one payment: ask through the form instead
    }

    var date = now;
    if (lower.contains('day before yesterday')) {
      date = now.subtract(const Duration(days: 2));
    } else if (words.contains('yesterday')) {
      date = now.subtract(const Duration(days: 1));
    }

    final title = _title(text, amount.start, amount.end, named);
    return ParsedEntry(
      type: type,
      amount: amount.value,
      title: title.isNotEmpty ? title : (type == 'income' ? 'Income' : type == 'transfer' ? 'Transfer' : 'Expense'),
      date: date,
      accountId: accountId,
      toAccountId: toAccountId,
    );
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

  /// The account named right after [word] ("from HDFC", "to Cash").
  static int? _after(String lower, String word, List<({int id, int at, String name})> named) {
    for (final a in named) {
      final before = lower.substring(0, a.at).trimRight();
      if (before.endsWith(' $word') || before == word) return a.id;
    }
    return null;
  }

  /// What the money was for: the text without the amount, the verb, account
  /// names, date words and the small words around them.
  static String _title(String text, int amountStart, int amountEnd,
      List<({int id, int at, String name})> named) {
    var rest = '${text.substring(0, amountStart)} ${text.substring(amountEnd)}';
    for (final a in named) {
      rest = rest.replaceAll(RegExp('(?<![a-z0-9])${RegExp.escape(a.name)}(?![a-z0-9])', caseSensitive: false), ' ');
    }
    rest = rest.replaceAll(RegExp(r'day before yesterday', caseSensitive: false), ' ');
    final verbs = {..._expenseVerbs, ..._incomeVerbs, ..._transferVerbs};
    final tokens = rest
        .replaceAll(RegExp(r'[₹,.!]'), ' ')
        .split(RegExp(r'\s+'))
        .where((t) => t.isNotEmpty && !verbs.contains(t.toLowerCase()))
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
