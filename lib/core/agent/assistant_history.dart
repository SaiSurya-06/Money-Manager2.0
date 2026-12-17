/// Saved with every structured answer. Answers from before this marker could
/// contain example bills, subscriptions and balances, so they are not shown.
const assistantAnswerVersion = 2;

const outdatedAnswerNote =
    'This answer was saved by an older version of the app and may contain figures that are not yours, so it is hidden. Ask again for current figures.';

bool isOutdatedAssistantAnswer(String saved) {
  if (saved.startsWith('{') && saved.contains('"isStructured":true')) {
    return !saved.contains('"answerVersion":$assistantAnswerVersion');
  }
  return saved.contains('**Food Delivery**') && saved.contains('Proactive Insights Dashboard');
}

String savedLine(Map<String, dynamic> metrics) {
  final income = (metrics['totalIncome'] as num? ?? 0).toDouble();
  if (income <= 0) return '- **Saved this month**: no income recorded yet';
  final rate = (metrics['savingsRate'] as num? ?? 0).toDouble();
  return '- **Saved this month**: ${rate.toStringAsFixed(1)}% of income';
}

/// Category and largest-expense lines of the welcome message. Food is reported
/// as the Food category; records do not say whether it was delivered.
String welcomeHighlights(Map<String, dynamic> metrics, String symbol) {
  String money(num v) => '$symbol${v.toStringAsFixed(2)}';
  final out = StringBuffer();
  final food = (metrics['categoryShares'] as Map?)?['Food'] as num? ?? 0;
  final largest = metrics['largestTransaction'] as Map<String, dynamic>?;
  if (food > 0 || largest != null) out.writeln('\n💡 **Highlights**:');
  if (food > 0) out.writeln('- **Food**: ${money(food)} spent in this category.');
  if (largest != null) {
    out.writeln("- **Largest expense**: '${largest['title']}' (${money(largest['amount'] as num)}).");
  }
  return out.toString();
}
