import 'dart:math' as math;
import '../../models/transaction.dart';
import '../../models/category.dart';
import '../finance/ledger_rules.dart';

class AiCategorizationHelper {
  /// Local Naive Bayes dynamic machine learning classifier to auto-assign a category to a transaction
  static int? classify(String title, double amount, List<Transaction> history, List<Category> categories) {
    final cleanTitle = title.trim().toLowerCase();
    if (cleanTitle.isEmpty) return null;

    // Direct Category Name Match first
    for (var cat in categories) {
      final catName = cat.name.toLowerCase();
      if (cleanTitle == catName || cleanTitle.contains(catName)) {
        return cat.id;
      }
    }

    final tokens = _tokenize(cleanTitle);
    if (tokens.isEmpty) return null;

    // Fallback if history is insufficient
    if (history.length < 5) {
      return _keywordMatch(cleanTitle, categories);
    }

    // Train Naive Bayes model on-the-fly
    final categoryCounts = <int, int>{};
    final wordCountsPerCategory = <int, Map<String, int>>{};
    final totalWordsPerCategory = <int, int>{};
    final vocabulary = <String>{};

    int totalTransactions = 0;

    for (var tx in history) {
      final txCatId = tx.categoryId;
      categoryCounts[txCatId] = (categoryCounts[txCatId] ?? 0) + 1;
      totalTransactions++;

      final txTokens = _tokenize(tx.title);
      wordCountsPerCategory.putIfAbsent(txCatId, () => {});
      final wordMap = wordCountsPerCategory[txCatId]!;

      for (var token in txTokens) {
        wordMap[token] = (wordMap[token] ?? 0) + 1;
        totalWordsPerCategory[txCatId] = (totalWordsPerCategory[txCatId] ?? 0) + 1;
        vocabulary.add(token);
      }
    }

    final vocabSize = vocabulary.length;
    int? bestCategoryId;
    double maxLogProb = -double.infinity;

    for (var cat in categories) {
      if (cat.id == null) continue;
      final catId = cat.id!;

      // Prior probability with Laplace smoothing
      final catCount = categoryCounts[catId] ?? 0;
      final prior = (catCount + 1) / (totalTransactions + categories.length);
      double logProb = math.log(prior);

      // Word likelihoods
      final wordMap = wordCountsPerCategory[catId] ?? {};
      final totalWords = totalWordsPerCategory[catId] ?? 0;

      for (var token in tokens) {
        final count = wordMap[token] ?? 0;
        final likelihood = (count + 1) / (totalWords + vocabSize + 1);
        logProb += math.log(likelihood);
      }

      if (logProb > maxLogProb) {
        maxLogProb = logProb;
        bestCategoryId = catId;
      }
    }

    // Return prediction if found
    if (bestCategoryId != null) {
      return bestCategoryId;
    }

    return _keywordMatch(cleanTitle, categories);
  }

  /// The category for a typed record, learned from the user's own entries of
  /// the same [type]. It is sure only when the history clearly points to one
  /// category; otherwise [CategoryGuess.categoryId] is null and the user picks
  /// from [CategoryGuess.candidates] (most likely first).
  static CategoryGuess guess(String title, String type, List<Transaction> history, List<Category> categories) {
    final eligible = [for (final c in categories) if (c.id != null) c];
    if (eligible.isEmpty) return const CategoryGuess(null, []);
    final ids = {for (final c in eligible) c.id!};
    // Category rows only: split parts stand in for their parent, transfers and goal moves are left out.
    final rows = LedgerRules.categoryTransactions(history)
        .where((t) => t.type == type && ids.contains(t.categoryId))
        .toList();
    final clean = title.trim().toLowerCase();

    // Naive Bayes over title words, as probabilities per category.
    final counts = <int, int>{};
    final words = <int, Map<String, int>>{};
    final totals = <int, int>{};
    final vocabulary = <String>{};
    for (final t in rows) {
      counts[t.categoryId] = (counts[t.categoryId] ?? 0) + 1;
      for (final token in _tokenize(t.title)) {
        (words[t.categoryId] ??= {})[token] = (words[t.categoryId]![token] ?? 0) + 1;
        totals[t.categoryId] = (totals[t.categoryId] ?? 0) + 1;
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

    // 1. The same title was filed before, nearly always under one category.
    final same = rows.where((t) => t.title.trim().toLowerCase() == clean).toList();
    if (same.isNotEmpty) {
      final byCat = <int, int>{};
      for (final t in same) {
        byCat[t.categoryId] = (byCat[t.categoryId] ?? 0) + 1;
      }
      final best = byCat.entries.reduce((a, b) => a.value >= b.value ? a : b);
      if (best.value / same.length >= 0.8) return CategoryGuess(best.key, candidatesWith(best.key));
    }
    // 2. The title names a category ("Rent", "Food court").
    for (final c in eligible) {
      final name = c.name.toLowerCase();
      if (name.length >= 3 && name != 'other' && RegExp('(?<![a-z])${RegExp.escape(name)}(?![a-z])').hasMatch(clean)) {
        return CategoryGuess(c.id, candidatesWith(c.id));
      }
    }
    // 3. Title words the user has used before point clearly to one category.
    if (known.isNotEmpty && weights[ranked.first]! / sum >= 0.6) {
      return CategoryGuess(ranked.first, candidatesWith(ranked.first));
    }
    // 4. A well-known merchant word, when the user has that category.
    final keyword = _keywordCategory(clean, eligible);
    if (keyword != null) return CategoryGuess(keyword, candidatesWith(keyword));
    return CategoryGuess(null, candidatesWith(null));
  }

  static int? _keywordCategory(String lowerTitle, List<Category> categories) {
    for (final entry in _fallbackKeywords.entries) {
      if (!lowerTitle.contains(entry.key)) continue;
      for (final c in categories) {
        if (c.name.toLowerCase().contains(entry.value.toLowerCase())) return c.id;
      }
    }
    return null;
  }

  static List<String> _tokenize(String text) {
    return text
        .toLowerCase()
        .replaceAll(RegExp(r'[^\w\s]'), '')
        .split(RegExp(r'\s+'))
        .where((t) => t.length >= 2)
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
    
    'starbucks': 'Food',
    'mcdonald': 'Food',
    'burger': 'Food',
    'pizza': 'Food',
    'cafe': 'Food',
    'coffee': 'Food',
    'dine': 'Food',
    'restaur': 'Food',
    'grocery': 'Food',
    'supermarket': 'Food',
    
    'netflix': 'Entertainment',
    'spotify': 'Entertainment',
    'steam': 'Entertainment',
    'hulu': 'Entertainment',
    'cinema': 'Entertainment',
    'movie': 'Entertainment',
    
    'salary': 'Salary',
    'payroll': 'Salary',
    'bonus': 'Salary',
    
    'rent': 'Rent',
    'landlord': 'Rent',
    
    'electric': 'Utilities',
    'power': 'Utilities',
    'water': 'Utilities',
    'gas': 'Utilities',
    'telecom': 'Utilities',
    'internet': 'Utilities',
    
    'hospital': 'Health',
    'doctor': 'Health',
    'clinic': 'Health',
    'pharmacy': 'Health',
    'dentist': 'Health',
  };

  static int? _keywordMatch(String lowerTitle, List<Category> categories) {
    for (var entry in _fallbackKeywords.entries) {
      if (lowerTitle.contains(entry.key)) {
        final matchedCat = categories.firstWhere(
          (c) => c.name.toLowerCase().contains(entry.value.toLowerCase()),
          orElse: () => categories.firstWhere((c) => c.name.toLowerCase() == 'other', orElse: () => categories.first),
        );
        return matchedCat.id;
      }
    }
    return null;
  }
}

/// [categoryId] is set only when the history is clear; [candidates] lists the
/// likeliest categories first, for the user to choose from.
class CategoryGuess {
  final int? categoryId;
  final List<int> candidates;
  const CategoryGuess(this.categoryId, this.candidates);
  bool get isSure => categoryId != null;
}
