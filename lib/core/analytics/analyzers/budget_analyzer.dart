import '../../finance/ledger_rules.dart';
import '../../../models/transaction.dart';
import '../../../models/category.dart';
import '../capability.dart';

class BudgetCategoryStatus {
  final int categoryId;
  final String categoryName;
  final double spent;
  final double limit;
  final double remaining;
  final double compliancePercentage; // 0.0 to 100.0
  final bool isOverspent;

  const BudgetCategoryStatus({
    required this.categoryId,
    required this.categoryName,
    required this.spent,
    required this.limit,
    required this.remaining,
    required this.compliancePercentage,
    required this.isOverspent,
  });

  Map<String, dynamic> toJson() => {
        'categoryId': categoryId,
        'categoryName': categoryName,
        'spent': spent,
        'limit': limit,
        'remaining': remaining,
        'compliancePercentage': compliancePercentage,
        'isOverspent': isOverspent,
      };
}

class BudgetAnalysis {
  final double totalBudgetLimits;
  final double totalSpent;
  final double overallCompliance; // 0.0 to 100.0
  final List<BudgetCategoryStatus> categoryStatuses;

  const BudgetAnalysis({
    required this.totalBudgetLimits,
    required this.totalSpent,
    required this.overallCompliance,
    required this.categoryStatuses,
  });

  Map<String, dynamic> toJson() => {
        'totalBudgetLimits': totalBudgetLimits,
        'totalSpent': totalSpent,
        'overallCompliance': overallCompliance,
        'categoryStatuses': categoryStatuses.map((e) => e.toJson()).toList(),
      };
}

class BudgetAnalyzer implements Capability<BudgetAnalysis> {
  @override
  String get id => 'budget_analyzer';
  @override
  String get version => '1.0.0';
  @override
  String get name => 'Budget Analyzer';
  @override
  List<Type> get dependencies => [];
  @override
  bool get isEnabled => true;

  @override
  Future<void> initialize() async {}

  @override
  bool supports(Intent intent) => false;

  @override
  Future<BudgetAnalysis> execute(OrchestratorContext context) async {
    final snapshot = context.snapshot;
    final expenseAnalysis = context.expenseAnalysis;

    if (expenseAnalysis == null) {
      return const BudgetAnalysis(
        totalBudgetLimits: 0.0,
        totalSpent: 0.0,
        overallCompliance: 100.0,
        categoryStatuses: [],
      );
    }

    double totalBudgetLimits = 0.0;
    double exceededAmount = 0.0;
    final List<BudgetCategoryStatus> statuses = [];
    final overallId = overallBudgetCategoryId(snapshot.categories);

    for (var b in snapshot.budgets) {
      final catId = b.categoryId;
      final limit = b.limitAmount;
      totalBudgetLimits += limit;

      // Find category name
      final cat = snapshot.categories.firstWhere(
        (c) => c.id == catId,
        orElse: () => Category(id: catId, name: 'Other', icon: 'payments', color: 'E53935', isDefault: true),
      );

      // The overall cap is set against all budget-eligible spending, as on the Budgets page.
      final spent = (catId == overallId
              ? budgetSpends(snapshot.transactions, const {}, allExcept: catId)
                  .where((s) => s.date.toIso8601String().startsWith(snapshot.selectedMonth))
                  .fold<int>(0, (sum, s) => sum + s.minor)
              : budgetSpentMinor(snapshot.transactions, catId, snapshot.selectedMonth)) /
          100;
      final remaining = limit - spent;
      final isOverspent = spent > limit;
      
      if (isOverspent && catId != overallId) {
        exceededAmount += (spent - limit);
      }

      final compliance = limit > 0 
          ? ((limit - (isOverspent ? spent - limit : 0.0)) / limit * 100.0).clamp(0.0, 100.0)
          : 100.0;

      statuses.add(BudgetCategoryStatus(
        categoryId: catId,
        categoryName: cat.name,
        spent: spent,
        limit: limit,
        remaining: remaining,
        compliancePercentage: compliance,
        isOverspent: isOverspent,
      ));
    }

    // The overall cap already holds the category budgets' spending, so when it is set the month
    // is measured on it alone, and an overspend inside it is counted once (R1).
    double budgetedSpent = statuses.where((s) => s.categoryId != overallId).fold(0.0, (sum, s) => sum + s.spent);
    final overall = statuses.where((s) => s.categoryId == overallId && s.limit > 0).firstOrNull;
    if (overall != null) {
      totalBudgetLimits = overall.limit;
      budgetedSpent = overall.spent;
      if (overall.spent - overall.limit > exceededAmount) exceededAmount = overall.spent - overall.limit;
    }

    final double overallCompliance = totalBudgetLimits > 0
        ? ((totalBudgetLimits - exceededAmount) / totalBudgetLimits * 100.0).clamp(0.0, 100.0)
        : 100.0;

    final budgetAnalysis = BudgetAnalysis(
      totalBudgetLimits: totalBudgetLimits,
      totalSpent: expenseAnalysis.totalExpense,
      overallCompliance: overallCompliance,
      categoryStatuses: statuses,
    );

    // Cache overall totals in context for downstream calculators to read easily
    context.budgetCompliance = overallCompliance;
    context.totalBudgetLimits = totalBudgetLimits;
    context.budgetedSpent = budgetedSpent;
    context.budget = budgetAnalysis;

    return budgetAnalysis;
  }
}

/// Id of the system 'Total Budget' category, whose budget is the Budgets page's overall cap.
int? overallBudgetCategoryId(List<Category> categories) => categories
    .where((c) => (c.isSystem || c.isDefault) && c.name == 'Total Budget')
    .map((c) => c.id)
    .firstOrNull;

/// Budget-eligible spending of one category in one 'YYYY-MM' month, in paise.
/// Split parts count instead of their parent, under the parent's date and flag.
int budgetSpentMinor(List<Transaction> transactions, int categoryId, String month) =>
    budgetSpentByDay(transactions, categoryId, month).values.fold(0, (a, b) => a + b);

/// The same figure by day of the month (day number -> paise), for the burn-down chart.
Map<int, int> budgetSpentByDay(List<Transaction> transactions, int categoryId, String month) {
  final days = <int, int>{};
  for (final s in budgetSpends(transactions, {categoryId})) {
    if (!s.date.toIso8601String().startsWith(month)) continue;
    days[s.date.day] = (days[s.date.day] ?? 0) + s.minor;
  }
  return days;
}

/// Budget-eligible spending of [categoryIds] in every month: the date and paise of each row.
/// Split parts count instead of their parent, under the parent's date and flag. With
/// [allExcept], every category but that one counts (the overall cap's spending).
List<({DateTime date, int minor})> budgetSpends(List<Transaction> transactions, Set<int> categoryIds,
    {int? allExcept}) {
  final byId = {for (final tx in transactions) if (tx.id != null) tx.id!: tx};
  final splitParents = LedgerRules.splitParentIds(transactions.map((t) => t.parentId));
  final spends = <({DateTime date, int minor})>[];
  for (final tx in transactions) {
    final counted = allExcept != null ? tx.categoryId != allExcept : categoryIds.contains(tx.categoryId);
    if (splitParents.contains(tx.id) || !counted) continue;
    final owner = byId[tx.parentId] ?? tx;
    if (owner.type != 'expense' || !owner.isBudgetIncluded || owner.isInternal) continue;
    spends.add((date: owner.date, minor: tx.amountMinorUnits));
  }
  return spends;
}
