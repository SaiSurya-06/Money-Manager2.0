import '../../utils/currency_formatter.dart';
import '../capability.dart';
import '../../finance/ledger_rules.dart';

class SubscriptionItem {
  final String title;
  final double amount;
  final DateTime lastBillingDate;
  final String frequency; // monthly, yearly
  final bool isUnused;

  const SubscriptionItem({
    required this.title,
    required this.amount,
    required this.lastBillingDate,
    required this.frequency,
    required this.isUnused,
  });

  Map<String, dynamic> toJson() => {
        'title': title,
        'amount': amount,
        'lastBillingDate': lastBillingDate.toIso8601String(),
        'frequency': frequency,
        'isUnused': isUnused,
      };
}

class SubscriptionAnalysis {
  final double totalSubscriptionSpend;
  final List<SubscriptionItem> activeSubscriptions;
  final List<String> detectedLeaks;
  final String algorithmVersion;

  const SubscriptionAnalysis({
    required this.totalSubscriptionSpend,
    required this.activeSubscriptions,
    required this.detectedLeaks,
    this.algorithmVersion = '1.0.0',
  });

  Map<String, dynamic> toJson() => {
        'totalSubscriptionSpend': totalSubscriptionSpend,
        'activeSubscriptions': activeSubscriptions.map((e) => e.toJson()).toList(),
        'detectedLeaks': detectedLeaks,
        'algorithmVersion': algorithmVersion,
      };
}

class SubscriptionAnalyzer implements Capability<SubscriptionAnalysis> {
  @override
  String get id => 'subscription_analyzer';
  @override
  String get version => '1.0.0';
  @override
  String get name => 'Subscription Analyzer';
  @override
  List<Type> get dependencies => [];
  @override
  bool get isEnabled => true;

  @override
  Future<void> initialize() async {}

  @override
  bool supports(Intent intent) => false;

  final List<String> _subscriptionKeywords = [
    'netflix', 'spotify', 'prime', 'amazon prime', 'gym', 'fitness', 'youtube premium',
    'google one', 'icloud', 'disney', 'hbo', 'adobe', 'microsoft 365', 'apple music',
    'patreon', 'github copilot', 'chatgpt', 'openai'
  ];

  @override
  Future<SubscriptionAnalysis> execute(OrchestratorContext context) async {
    final snapshot = context.snapshot;
    final currentMonth = snapshot.selectedMonth;
    final List<SubscriptionItem> activeSubs = [];
    final List<String> leaks = [];
    double totalSpend = 0.0;

    // Filter transactions for this month
    final thisMonthTxs = LedgerRules.totalTransactions(snapshot.transactions).where((tx) {
      final txMonth = tx.date.toIso8601String().substring(0, 7);
      return txMonth == currentMonth;
    }).toList();

    // Scan for subscription keywords or recurrence configurations
    for (var tx in thisMonthTxs) {
      final titleLower = tx.title.toLowerCase();
      final isKeywordMatch = _subscriptionKeywords.any((keyword) => titleLower.contains(keyword));
      final isTagMatch = tx.tags.toLowerCase().contains('subscription');

      // A repeating entry is not a subscription by itself: rent and loan payments repeat too (Audit v2 #53).
      if ((isKeywordMatch || isTagMatch) && tx.type == 'expense') {
        // Unused only when the user says so; the app has no usage data to tell otherwise.
        final isUnused = tx.tags.toLowerCase().contains('unused') || tx.note?.toLowerCase().contains('unused') == true;
        
        activeSubs.add(SubscriptionItem(
          title: tx.title,
          amount: tx.amount,
          lastBillingDate: tx.date,
          frequency: tx.recurrence != 'none' ? tx.recurrence : 'monthly',
          isUnused: isUnused,
        ));
        
        totalSpend += tx.amount;

        if (isUnused) {
          leaks.add('Potential leak: Unused subscription "${tx.title}" of ${CurrencyFormatter.symbol}${tx.amount.toStringAsFixed(0)} detected.');
        }
      }
    }

    // Warn when subscriptions take over 10% of the month's income (the usual one before payday, V1).
    // With no income recorded there is nothing to compare against, and no fixed amount fits every currency.
    final income = context.ratedIncome;
    if (income > 0 && totalSpend > income * 0.10) {
      leaks.add('Subscription overhead is ${CurrencyFormatter.symbol}${totalSpend.toStringAsFixed(0)}/month. Consider auditing active memberships.');
    }

    return SubscriptionAnalysis(
      totalSubscriptionSpend: totalSpend,
      activeSubscriptions: activeSubs,
      detectedLeaks: leaks,
    );
  }
}
