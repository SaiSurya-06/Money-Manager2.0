import '../capability.dart';
import '../../finance/ledger_rules.dart';
import '../../../models/transaction.dart';
import '../../../models/category.dart';

class ExpenseAnalysis {
  final double totalExpense;
  final List<Transaction> expenseTransactions;
  final Map<String, double> spendByFlowGroup; // Flow Group -> sum
  final Map<String, double> spendByCategory;  // Category Name -> sum

  const ExpenseAnalysis({
    required this.totalExpense,
    required this.expenseTransactions,
    required this.spendByFlowGroup,
    required this.spendByCategory,
  });
}

class ExpenseAnalyzer implements Capability<ExpenseAnalysis> {
  @override
  String get id => 'expense_analyzer';
  @override
  String get version => '1.0.0';
  @override
  String get name => 'Expense Analyzer';
  @override
  List<Type> get dependencies => [];
  @override
  bool get isEnabled => true;

  @override
  Future<void> initialize() async {}

  @override
  bool supports(Intent intent) => false;

  String classifyCategoryToFlowGroup(String categoryName, String txType) {
    if (txType == 'transfer') {
      return 'Transfers';
    }

    final name = categoryName.toLowerCase();
    
    // 1. Debt
    if (name.contains('loan') || name.contains('debt') || name.contains('emi') || name.contains('credit card payment') || name.contains('card payment')) {
      return 'Debt';
    }
    
    // 2. Taxes
    if (name.contains('tax') || name.contains('taxes') || name.contains('gst') || name.contains('income tax')) {
      return 'Taxes';
    }

    // 3. Savings
    if (name.contains('savings') || name.contains('saving') || name.contains('goal') || name.contains('emergency')) {
      return 'Savings';
    }

    // 4. Investments
    if (name.contains('investment') || name.contains('investments') || name.contains('invest') || name.contains('stock') || name.contains('mutual') || name.contains('retirement') || name.contains('equity') || name.contains('crypto')) {
      return 'Investments';
    }

    // 5. Essentials (Needs)
    if (name.contains('rent') || name.contains('mortgage') || name.contains('bill') || name.contains('utility') || name.contains('utilities') || 
        name.contains('electricity') || name.contains('internet') || name.contains('water') || name.contains('insurance') || name.contains('medicine') || 
        name.contains('health') || name.contains('hospital') || name.contains('medicine') || name.contains('school') || name.contains('tuition') || name.contains('telecom')) {
      return 'Essentials';
    }

    // 6. Lifestyle (Wants)
    if (name.contains('food') || name.contains('groceries') || name.contains('transport') || name.contains('entertainment') || name.contains('shopping') || 
        name.contains('fuel') || name.contains('dining') || name.contains('movie') || name.contains('travel') || name.contains('hobbies') || 
        name.contains('clothing') || name.contains('gift') || name.contains('personal') || name.contains('cafe') || name.contains('restaurant')) {
      return 'Lifestyle';
    }

    // Default
    return 'Others';
  }

  @override
  Future<ExpenseAnalysis> execute(OrchestratorContext context) async {
    final snapshot = context.snapshot;
    final currentMonth = snapshot.selectedMonth;

    bool inMonth(Transaction tx) => tx.date.toIso8601String().substring(0, 7) == currentMonth;
    // Shared ledger rules (Audit v2 #54): the total counts each entry once and leaves out
    // transfers and card payments; flow groups and categories use split parts, not the parent.
    final expenseTx = LedgerRules.totalTransactions(snapshot.transactions)
        .where((tx) => tx.type == 'expense' && inMonth(tx))
        .toList();
    final categoryTx = LedgerRules.categoryTransactions(snapshot.transactions)
        .where((tx) => tx.type == 'expense' && inMonth(tx));

    final Map<String, int> flowMinor = {
      'Essentials': 0,
      'Lifestyle': 0,
      'Savings': 0,
      'Investments': 0,
      'Debt': 0,
      'Taxes': 0,
      'Transfers': 0,
      'Others': 0,
    };
    final Map<String, int> categoryMinor = {};
    final totalMinor = expenseTx.fold<int>(0, (sum, tx) => sum + tx.amountMinorUnits);

    for (var tx in categoryTx) {
      final cat = snapshot.categories.firstWhere(
        (c) => c.id == tx.categoryId,
        orElse: () => Category(
          id: tx.categoryId,
          name: 'Other Outflow',
          icon: 'payments',
          color: 'E53935',
          isDefault: true,
          type: 'expense',
        ),
      );

      final flowGroup = classifyCategoryToFlowGroup(cat.name, tx.type);
      flowMinor[flowGroup] = (flowMinor[flowGroup] ?? 0) + tx.amountMinorUnits;
      categoryMinor[cat.name] = (categoryMinor[cat.name] ?? 0) + tx.amountMinorUnits;
    }

    return ExpenseAnalysis(
      totalExpense: totalMinor / 100,
      expenseTransactions: expenseTx,
      spendByFlowGroup: {for (final e in flowMinor.entries) e.key: e.value / 100},
      spendByCategory: {for (final e in categoryMinor.entries) e.key: e.value / 100},
    );
  }
}
