import '../../utils/currency_formatter.dart';
import '../capability.dart';
import '../../finance/ledger_rules.dart';
import '../models/money_story.dart';

class StoryGenerator implements Capability<MoneyStory> {
  @override
  String get id => 'story_generator';
  @override
  String get version => '1.0.0';
  @override
  String get name => 'Story Generator';
  @override
  List<Type> get dependencies => [];
  @override
  bool get isEnabled => true;

  @override
  Future<void> initialize() async {}

  @override
  bool supports(Intent intent) => false;

  @override
  Future<MoneyStory> execute(OrchestratorContext context) async {
    final double income = context.incomeAnalysis?.totalIncome ?? 0.0;
    final double expense = context.expenseAnalysis?.totalExpense ?? 0.0;
    final String rating = context.health?.rating ?? 'Good';

    final double essentials = context.expenseAnalysis?.spendByFlowGroup['Essentials'] ?? 0.0;
    final double lifestyle = context.expenseAnalysis?.spendByFlowGroup['Lifestyle'] ?? 0.0;
    final double savings = context.expenseAnalysis?.spendByFlowGroup['Savings'] ?? 0.0;
    final double investments = context.expenseAnalysis?.spendByFlowGroup['Investments'] ?? 0.0;

    final double remaining = income - expense;
    final double moneyLeft = remaining > 0 ? remaining : 0.0;

    // Monthly Story
    final String monthlyStory = 'Your month began with an inflow of ${CurrencyFormatter.symbol}${income.toStringAsFixed(0)}. '
        'So far, you spent ${CurrencyFormatter.symbol}${essentials.toStringAsFixed(0)} on Essential Bills and '
        '${CurrencyFormatter.symbol}${lifestyle.toStringAsFixed(0)} on Daily Living. '
        'You successfully allocated ${CurrencyFormatter.symbol}${savings.toStringAsFixed(0)} to Savings and ${CurrencyFormatter.symbol}${investments.toStringAsFixed(0)} to Investments, '
        'leaving you with ${CurrencyFormatter.symbol}${moneyLeft.toStringAsFixed(0)} safe to spend today. '
        'Your overall budget health is evaluated as $rating.';

    // Daily Story
    final now = context.snapshot.selectedDate;
    // Get today's transactions
    final todayStr = now.toIso8601String().substring(0, 10);
    final todayTxs = context.snapshot.transactions.where((tx) =>
        tx.date.toIso8601String().substring(0, 10) == todayStr && tx.parentId == null).toList();
    final double todaySpend = todayTxs.where((tx) => tx.type == 'expense').fold(0.0, (sum, tx) => sum + tx.amount);

    final String dailyStory = todaySpend > 0
        ? 'Today you spent ${CurrencyFormatter.symbol}${todaySpend.toStringAsFixed(0)} across ${todayTxs.length} transaction logs.'
        : 'Nice work! You logged zero expenses today, keeping your spending velocity intact.';

    // Weekly and yearly stories state recorded totals only (Audit v2 #94).
    final ledger = LedgerRules.totalTransactions(context.snapshot.transactions);
    final today = DateTime(now.year, now.month, now.day);
    final weekStart = today.subtract(const Duration(days: 6));
    final weekSpend = ledger
        .where((tx) => tx.type == 'expense' && !tx.date.isBefore(weekStart) && !tx.date.isAfter(today))
        .fold(0, (sum, tx) => sum + tx.amountMinorUnits) / 100;
    final String weeklyStory =
        'In the last 7 days you recorded ${CurrencyFormatter.symbol}${weekSpend.toStringAsFixed(0)} of spending.';

    final yearIncome = ledger
        .where((tx) => tx.type == 'income' && tx.date.year == now.year)
        .fold(0, (sum, tx) => sum + tx.amountMinorUnits) / 100;
    final yearExpense = ledger
        .where((tx) => tx.type == 'expense' && tx.date.year == now.year)
        .fold(0, (sum, tx) => sum + tx.amountMinorUnits) / 100;
    final String yearlyStory = 'So far in ${now.year} you recorded ${CurrencyFormatter.symbol}${yearIncome.toStringAsFixed(0)} of income '
        'and ${CurrencyFormatter.symbol}${yearExpense.toStringAsFixed(0)} of spending.';

    final storyObj = MoneyStory(
      dailyStory: dailyStory,
      weeklyStory: weeklyStory,
      monthlyStory: monthlyStory,
      yearlyStory: yearlyStory,
    );

    context.story = storyObj; // Cache in context
    return storyObj;
  }
}
