import '../finance/ledger_rules.dart';
import 'financial_brain.dart';

class MetricsEngine implements FinancialEngine {
  static String _getBaseMerchant(String title) {
    final lower = title.toLowerCase();
    if (lower.contains('swiggy')) return 'Swiggy';
    if (lower.contains('zomato')) return 'Zomato';
    if (lower.contains('amazon')) return 'Amazon';
    if (lower.contains('netflix')) return 'Netflix';
    if (lower.contains('uber')) return 'Uber';
    if (lower.contains('ola')) return 'Ola';
    if (lower.contains('flipkart')) return 'Flipkart';
    if (lower.contains('starbucks')) return 'Starbucks';
    return title;
  }

  @override
  Future<FinancialContext> execute(FinancialContext context) async {
    final rows = context.rawData.transactions;

    // Shared ledger rules: totals use top-level, non-internal rows; category
    // shares use split parts instead of a parent that has parts. Transfers stay
    // in rawData for listing and search.
    final splitParents = LedgerRules.splitParentIds(rows.map((r) => r['parent_id'] as int?));
    bool internal(Map<String, dynamic> r) => LedgerRules.isInternal(
        r['type'] as String, r['transfer_to_account_id'] as int?, r['note'] as String?);
    final totalRows = [
      for (final r in rows)
        if (r['parent_id'] == null && !internal(r) && (r['type'] == 'income' || r['type'] == 'expense')) r
    ];
    final categoryRows = [
      for (final r in rows)
        if (!splitParents.contains(r['id']) && !internal(r) && r['type'] == 'expense') r
    ];

    double totalAmount = 0.0;
    double totalIncome = 0.0;
    double totalExpense = 0.0;

    for (var r in totalRows) {
      final amt = (r['amount'] as num).toDouble();
      totalAmount += amt;
      if (r['type'] == 'income') {
        totalIncome += amt;
      } else {
        totalExpense += amt;
      }
    }

    final averageAmount = totalRows.isNotEmpty ? totalAmount / totalRows.length : 0.0;

    Map<String, dynamic>? largestTransaction;
    final expenseRows = totalRows.where((r) => r['type'] == 'expense').toList();
    if (expenseRows.isNotEmpty) {
      largestTransaction = expenseRows.reduce((a, b) =>
          (a['amount'] as num).toDouble() > (b['amount'] as num).toDouble() ? a : b);
    }

    final categoryShares = <String, double>{};
    for (var r in categoryRows) {
      final cat = r['category']?.toString() ?? 'Other';
      categoryShares[cat] = (categoryShares[cat] ?? 0.0) + (r['amount'] as num).toDouble();
    }
    final topCategory = categoryShares.entries.isNotEmpty
        ? categoryShares.entries.reduce((a, b) => a.value > b.value ? a : b).key
        : "N/A";

    final merchantShares = <String, double>{};
    for (var r in totalRows.where((r) => r['type'] == 'expense')) {
      final title = r['title']?.toString() ?? 'Other';
      final merch = _getBaseMerchant(title);
      merchantShares[merch] = (merchantShares[merch] ?? 0.0) + (r['amount'] as num).toDouble();
    }
    final topMerchant = merchantShares.entries.isNotEmpty
        ? merchantShares.entries.reduce((a, b) => a.value > b.value ? a : b).key
        : "N/A";

    final metrics = {
      'totalAmount': totalAmount,
      'totalIncome': totalIncome,
      'totalExpense': totalExpense,
      'averageAmount': averageAmount,
      'transactionCount': totalRows.length,
      'largestTransaction': largestTransaction,
      'categoryShares': categoryShares,
      'merchantShares': merchantShares,
      'topCategory': topCategory,
      'topMerchant': topMerchant,
    };

    return context.copyWith(metrics: metrics);
  }
}
