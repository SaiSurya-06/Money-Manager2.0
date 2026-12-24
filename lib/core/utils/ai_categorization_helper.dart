import 'dart:math' as math;
import '../../models/transaction.dart';
import '../../models/category.dart';
import '../finance/ledger_rules.dart';

class AiCategorizationHelper {
  /// The category for a typed record, learned from the user's own entries of
  /// the same [type]. It is sure only when the history clearly points to one
  /// category; otherwise [CategoryGuess.categoryId] is null and the user picks
  /// from [CategoryGuess.candidates] (most likely first).
  static CategoryGuess guess(String title, String type, List<Transaction> history, List<Category> categories) {
    final eligible = [for (final c in categories) if (c.id != null) c];
    if (eligible.isEmpty) return const CategoryGuess(null, []);
    final ids = {for (final c in eligible) c.id!};
    // A record filed under a subcategory teaches that subcategory, when it is offered.
    int categoryOf(Transaction t) => ids.contains(t.subcategoryId) ? t.subcategoryId! : t.categoryId;
    // Category rows only: split parts stand in for their parent, transfers and goal moves are left out.
    final rows = LedgerRules.categoryTransactions(history)
        .where((t) => t.type == type && ids.contains(categoryOf(t)))
        .toList();
    final clean = title.trim().toLowerCase();

    // Naive Bayes over title words, as probabilities per category.
    final counts = <int, int>{};
    final words = <int, Map<String, int>>{};
    final totals = <int, int>{};
    final vocabulary = <String>{};
    for (final t in rows) {
      final id = categoryOf(t);
      counts[id] = (counts[id] ?? 0) + 1;
      for (final token in _tokenize(t.title)) {
        (words[id] ??= {})[token] = (words[id]![token] ?? 0) + 1;
        totals[id] = (totals[id] ?? 0) + 1;
        vocabulary.add(token);
      }
    }
    final tokens = _tokenize(clean);
    final known = tokens.where(vocabulary.contains).toList();
    final logs = <int, double>{};
    for (final id in ids) {
      var log = math.log(((counts[id] ?? 0) + 1) / (rows.length + ids.length));
      for (final token in known) {
        log += math.log(((words[id]?[token] ?? 0) + 1) / ((totals[id] ?? 0) + vocabulary.length + 1));
      }
      logs[id] = log;
    }
    final top = logs.values.reduce(math.max);
    final weights = logs.map((id, l) => MapEntry(id, math.exp(l - top)));
    final sum = weights.values.fold(0.0, (a, b) => a + b);
    final ranked = ids.toList()..sort((a, b) => weights[b]!.compareTo(weights[a]!));
    List<int> candidatesWith(int? first) =>
        [if (first != null) first, ...ranked.where((id) => id != first)].take(4).toList();

    // 1. The same title was filed before: sure when the newest three agree, so a change of category
    // is followed; otherwise asked, the newest one first.
    final same = rows.where((t) => t.title.trim().toLowerCase() == clean).toList()
      ..sort((a, b) => (b.id ?? 0).compareTo(a.id ?? 0));
    if (same.isNotEmpty) {
      final newest = same.take(3).map(categoryOf).toSet();
      if (newest.length == 1) return CategoryGuess(newest.single, candidatesWith(newest.single));
      return CategoryGuess(null, candidatesWith(categoryOf(same.first)));
    }
    // 2. The title names a category ("Rent", "Food court").
    for (final c in eligible) {
      final name = c.name.toLowerCase();
      if (name.length >= 3 && name != 'other' && RegExp('(?<![a-z])${RegExp.escape(name)}(?![a-z])').hasMatch(clean)) {
        return CategoryGuess(c.id, candidatesWith(c.id));
      }
    }
    final keyword = _keywordCategory(clean, eligible);
    // 3. Title words the user has used before point clearly to one category. A merchant word for
    // another category ("Movie with office friends") makes it a question, that category first, unless
    // the user files that word under the winner more often ("Blinkit" in their own Groceries).
    if (known.isNotEmpty && weights[ranked.first]! / sum >= 0.6) {
      if (keyword != null &&
          keyword.id != ranked.first &&
          (words[ranked.first]?[keyword.word] ?? 0) <= (words[keyword.id]?[keyword.word] ?? 0)) {
        return CategoryGuess(null, candidatesWith(keyword.id));
      }
      return CategoryGuess(ranked.first, candidatesWith(ranked.first));
    }
    // 4. A well-known merchant word, when the user has that category.
    if (keyword != null) return CategoryGuess(keyword.id, candidatesWith(keyword.id));
    return CategoryGuess(null, candidatesWith(null));
  }

  /// The category of the first well-known merchant word in [lowerTitle], and that word as written.
  static ({int id, String word})? _keywordCategory(String lowerTitle, List<Category> categories) {
    for (final entry in _fallbackKeywords.entries) {
      // Whole words, plural allowed: "cab" is not in "cabbage", nor "rent" in "parent".
      final m = RegExp('(?<![a-z])${RegExp.escape(entry.key)}(?:s|es)?(?![a-z])').firstMatch(lowerTitle);
      if (m == null) continue;
      for (final c in categories) {
        if (c.name.toLowerCase().contains(entry.value.toLowerCase())) return (id: c.id!, word: m[0]!);
      }
    }
    return null;
  }

  // Small words say nothing about a category: the "at" of "Lunch at office" must not file "Movie at PVR".
  static const _smallWords = {'on', 'for', 'at', 'to', 'from', 'in', 'into', 'via', 'by', 'with', 'of', 'the', 'an', 'and', 'my'};

  static List<String> _tokenize(String text) {
    return text
        .toLowerCase()
        .replaceAll(RegExp(r'[^\w\s]'), '')
        .split(RegExp(r'\s+'))
        .where((t) => t.length >= 2 && !_smallWords.contains(t))
        .toList();
  }

  static const _fallbackKeywords = {
    'uber': 'Transport',
    'lyft': 'Transport',
    'cab': 'Transport',
    'taxi': 'Transport',
    'bus': 'Transport',
    'metro': 'Transport',
    'train': 'Transport',
    'ola': 'Transport',
    'rapido': 'Transport',
    'irctc': 'Transport',
    'petrol': 'Transport',
    'diesel': 'Transport',
    'fastag': 'Transport',

    'starbucks': 'Food',
    'mcdonald': 'Food',
    'burger': 'Food',
    'pizza': 'Food',
    'cafe': 'Food',
    'coffee': 'Food',
    'dine': 'Food',
    'restaurant': 'Food',
    'grocery': 'Food',
    'supermarket': 'Food',
    'swiggy': 'Food',
    'zomato': 'Food',
    'blinkit': 'Food',
    'zepto': 'Food',
    'bigbasket': 'Food',
    'dmart': 'Food',

    'netflix': 'Entertainment',
    'spotify': 'Entertainment',
    'steam': 'Entertainment',
    'hulu': 'Entertainment',
    'cinema': 'Entertainment',
    'movie': 'Entertainment',
    'pvr': 'Entertainment',
    'inox': 'Entertainment',
    'hotstar': 'Entertainment',
    'bookmyshow': 'Entertainment',

    'salary': 'Salary',
    'payroll': 'Salary',
    'bonus': 'Salary',
    
    'rent': 'Rent',
    'landlord': 'Rent',
    
    'electricity': 'Utilities',
    'electric': 'Utilities',
    'power': 'Utilities',
    'water': 'Utilities',
    'gas': 'Utilities',
    'telecom': 'Utilities',
    'internet': 'Utilities',
    'jio': 'Utilities',
    'airtel': 'Utilities',
    'recharge': 'Utilities',
    'broadband': 'Utilities',

    'hospital': 'Health',
    'doctor': 'Health',
    'clinic': 'Health',
    'pharmacy': 'Health',
    'dentist': 'Health',
    'pharmeasy': 'Health',
    'medplus': 'Health',
    '1mg': 'Health',
  };
}

/// [categoryId] is set only when the history is clear; [candidates] lists the
/// likeliest categories first, for the user to choose from.
class CategoryGuess {
  final int? categoryId;
  final List<int> candidates;
  const CategoryGuess(this.categoryId, this.candidates);
  bool get isSure => categoryId != null;
}
