import '../finance/ledger_rules.dart';
import 'financial_brain.dart';

class MetricsEngine implements FinancialEngine {
  static String _getBaseMerchant(String title) {
    for (final name in const ['Swiggy', 'Zomato', 'Amazon', 'Netflix', 'Uber', 'Ola', 'Flipkart', 'Starbucks']) {
      if (RegExp('\\b$name\\b', caseSensitive: false).hasMatch(title)) return name;
    }
    return title;
  }

  @override
  Future<FinancialContext> execute(FinancialContext context) async {
    final rows = context.rawData.transactions;

    // Shared ledger rules: totals use top-level, non-internal rows; category
    // shares use split parts instead of a parent that has parts. Transfers stay
    // in rawData for listing and search.
    final splitParents = LedgerRules.splitParentIds(rows.map((r) => r['parent_id'] as int?));
    // A split part is judged by its split, as LedgerRules.categoryRows does: the parts of a card bill
    // are a card bill too.
    Object? bySplit(Map<String, dynamic> r, String key) => r['parent_$key'] ?? r[key];
    bool internal(Map<String, dynamic> r) => LedgerRules.isInternal(
        bySplit(r, 'type') as String, bySplit(r, 'transfer_to_account_id') as int?, bySplit(r, 'note') as String?,
        bySplit(r, 'entry_kind') as String?);
    final totalRows = [
      for (final r in rows)
        if (r['parent_id'] == null && !internal(r) && (r['type'] == 'income' || r['type'] == 'expense')) r
    ];
    final categoryRows = [
      for (final r in rows)
        if (!splitParents.contains(r['id']) && r['has_parts'] != 1 && !internal(r) && bySplit(r, 'type') == 'expense') r
    ];

    int minorOf(Map<String, dynamic> r) =>
        (r['amount_minor'] as int?) ?? ((r['amount'] as num) * 100).round();
    int sumMinor(Iterable<Map<String, dynamic>> list) =>
        list.fold(0, (sum, r) => sum + minorOf(r));

    final incomeMinor = sumMinor(totalRows.where((r) => r['type'] == 'income'));
    // A category or merchant question is answered from split parts, like category shares, so a
    // part found by its own note counts and a split found by its title counts once.
    final byParts = context.plan.category != null || context.plan.merchant != null;
    final expenseMinor = sumMinor(byParts
        ? categoryRows
        : totalRows.where((r) => r['type'] == 'expense'));
    final totalIncome = incomeMinor / 100;
    final totalExpense = expenseMinor / 100;
    final totalAmount = (incomeMinor + expenseMinor) / 100;

    final averageAmount = totalRows.isNotEmpty ? totalAmount / totalRows.length : 0.0;

    Map<String, dynamic>? largestTransaction;
    final expenseRows = totalRows.where((r) => r['type'] == 'expense').toList();
    if (expenseRows.isNotEmpty) {
      largestTransaction = expenseRows.reduce((a, b) =>
          (a['amount'] as num).toDouble() > (b['amount'] as num).toDouble() ? a : b);
    }

    final categoryMinor = <String, int>{};
    for (var r in categoryRows) {
      final cat = r['category']?.toString() ?? 'Other';
      categoryMinor[cat] = (categoryMinor[cat] ?? 0) + minorOf(r);
    }
    final categoryShares = categoryMinor.map((k, v) => MapEntry(k, v / 100));
    final topCategory = categoryShares.entries.isNotEmpty
        ? categoryShares.entries.reduce((a, b) => a.value > b.value ? a : b).key
        : "N/A";

    final merchantMinor = <String, int>{};
    for (var r in totalRows.where((r) => r['type'] == 'expense')) {
      final merch = _getBaseMerchant(r['title']?.toString() ?? 'Other');
      merchantMinor[merch] = (merchantMinor[merch] ?? 0) + minorOf(r);
    }
    final merchantShares = merchantMinor.map((k, v) => MapEntry(k, v / 100));
    final topMerchant = merchantShares.entries.isNotEmpty
        ? merchantShares.entries.reduce((a, b) => a.value > b.value ? a : b).key
        : "N/A";

    final metrics = {
      'totalAmount': totalAmount,
      'totalIncome': totalIncome,
      'totalExpense': totalExpense,
      'averageAmount': averageAmount,
      'transactionCount': totalRows.length,
      // Spending entries only: "N transactions at a merchant" must not count income. A split is one.
      'expenseCount': byParts
          ? {for (final r in categoryRows) r['parent_id'] ?? r['id']}.length
          : totalRows.where((r) => r['type'] == 'expense').length,
      'largestTransaction': largestTransaction,
      'categoryShares': categoryShares,
      'merchantShares': merchantShares,
      'topCategory': topCategory,
      'topMerchant': topMerchant,
    };

    return context.copyWith(metrics: metrics);
  }
}
