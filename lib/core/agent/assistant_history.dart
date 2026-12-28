import 'coaching_engine.dart';
import 'ui_adapter.dart';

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

/// A card is saved by name, so adding or reordering card types cannot change
/// what a saved answer shows.
Map<String, dynamic> savedComponent(UiComponent component) =>
    {'type': component.type.name, 'data': component.data};

/// Reads a saved card. Answers saved before cards had names refer to them by
/// position, which is still read (those positions never change). A card of an
/// unknown type or without data is skipped (null) rather than breaking the answer.
UiComponent? componentFromSaved(Object? saved) {
  if (saved is! Map) return null;
  final type = saved['type'];
  final UiComponentType? known = type is int
      ? (type >= 0 && type < UiComponentType.values.length ? UiComponentType.values[type] : null)
      : type is String
          ? UiComponentType.values.asNameMap()[type]
          : null;
  final data = saved['data'];
  if (known == null || data is! Map) return null;
  return UiComponent(type: known, data: Map<String, dynamic>.from(data));
}

String savedLine(Map<String, dynamic> metrics) {
  final income = (metrics['totalIncome'] as num? ?? 0).toDouble();
  if (income <= 0) return '- **Saved this month**: no income recorded yet';
  final rate = (metrics['savingsRate'] as num? ?? 0).toDouble();
  return '- **Saved this month**: ${rate.toStringAsFixed(1)}% of income';
}

/// Net worth and cash flow lines of the welcome message, with digit grouping
/// and to the paise like every other figure the Assistant gives.
String welcomeFigures(double netWorth, Map<String, dynamic> metrics) {
  final income = (metrics['totalIncome'] as num? ?? 0).toDouble();
  final expense = (metrics['totalExpense'] as num? ?? 0).toDouble();
  return '- **Net Worth**: **${CoachingEngine.money(netWorth)}**\n'
      '${savedLine(metrics)}\n'
      '- **Cash Flow**: Income ${CoachingEngine.money(income)} / Expenses ${CoachingEngine.money(expense)}';
}

/// Category and largest-expense lines of the welcome message. Food is reported
/// as the Food category; records do not say whether it was delivered.
String welcomeHighlights(Map<String, dynamic> metrics) {
  String money(num v) => CoachingEngine.money(v);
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
