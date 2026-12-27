import 'planner.dart';

class ExecutionPlan {
  final String intent; // 'search', 'compare', 'balance', 'budget', 'advice', 'forecast'
  final String responseType; // 'largest_transaction', 'comparison', 'budget_status', 'goal_progress', 'affordability', 'financial_review'
  final String? merchant;
  final String? category;
  final double? minAmount;
  final double? maxAmount;
  final int? targetMonth;
  final int? targetYear;
  final int? comparisonMonth;
  final int? comparisonYear;
  final String? paymentMethod;
  final String? timeFilter;
  final String? targetType;

  // OS Capability registry requests
  final List<String> requiredTools; // 'transaction', 'budget', 'goal', 'account', 'subscription'
  final List<String> requiredStrategies; // 'comparison', 'anomaly', 'trend', 'root_cause'
  final bool needsForecast;
  final bool needsDecision;
  final bool needsCoaching;
  final double confidence;

  ExecutionPlan({
    required this.intent,
    required this.responseType,
    this.merchant,
    this.category,
    this.minAmount,
    this.maxAmount,
    this.targetMonth,
    this.targetYear,
    this.comparisonMonth,
    this.comparisonYear,
    this.paymentMethod,
    this.timeFilter,
    this.targetType,
    required this.requiredTools,
    required this.requiredStrategies,
    required this.needsForecast,
    required this.needsDecision,
    required this.needsCoaching,
    required this.confidence,
  });

  factory ExecutionPlan.fromJson(Map<String, dynamic> json) {
    String rt = json['responseType']?.toString() ?? 'financial_review';
    String it = json['intent']?.toString() ?? 'search';
    
    // Auto-map intent to responseType if not present in JSON
    if (json['responseType'] == null) {
      if (it == 'compare') rt = 'comparison';
      if (it == 'budget') rt = 'budget_status';
      if (it == 'decision') rt = 'affordability';
    }

    return ExecutionPlan(
      intent: it,
      responseType: rt,
      merchant: json['merchant']?.toString(),
      category: json['category']?.toString(),
      minAmount: json['minAmount'] != null ? double.tryParse(json['minAmount'].toString()) : null,
      maxAmount: json['maxAmount'] != null ? double.tryParse(json['maxAmount'].toString()) : null,
      targetMonth: json['targetMonth'] != null ? int.tryParse(json['targetMonth'].toString()) : null,
      targetYear: json['targetYear'] != null ? int.tryParse(json['targetYear'].toString()) : null,
      comparisonMonth: json['comparisonMonth'] != null ? int.tryParse(json['comparisonMonth'].toString()) : null,
      comparisonYear: json['comparisonYear'] != null ? int.tryParse(json['comparisonYear'].toString()) : null,
      paymentMethod: json['paymentMethod']?.toString(),
      timeFilter: json['timeFilter']?.toString(),
      targetType: json['targetType']?.toString(),
      requiredTools: (json['requiredTools'] as List?)?.map((e) => e.toString()).toList() ?? [],
      requiredStrategies: (json['requiredStrategies'] as List?)?.map((e) => e.toString()).toList() ?? [],
      needsForecast: json['needsForecast'] == true,
      needsDecision: json['needsDecision'] == true,
      needsCoaching: json['needsCoaching'] == true,
      confidence: json['confidence'] != null ? double.tryParse(json['confidence'].toString()) ?? 1.0 : 1.0,
    );
  }

  factory ExecutionPlan.empty() {
    return ExecutionPlan(
      intent: 'search',
      responseType: 'financial_review',
      requiredTools: ['transaction'],
      requiredStrategies: [],
      needsForecast: false,
      needsDecision: false,
      needsCoaching: false,
      confidence: 1.0,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'intent': intent,
      'responseType': responseType,
      'merchant': merchant,
      'category': category,
      'minAmount': minAmount,
      'maxAmount': maxAmount,
      'targetMonth': targetMonth,
      'targetYear': targetYear,
      'comparisonMonth': comparisonMonth,
      'comparisonYear': comparisonYear,
      'paymentMethod': paymentMethod,
      'timeFilter': timeFilter,
      'targetType': targetType,
      'requiredTools': requiredTools,
      'requiredStrategies': requiredStrategies,
      'needsForecast': needsForecast,
      'needsDecision': needsDecision,
      'needsCoaching': needsCoaching,
      'confidence': confidence,
    };
  }
}

class ShortMemory {
  ExecutionPlan? lastPlan;
  void clear() => lastPlan = null;
}

class FinancialProfile {
  int salaryDay = 5;
  int rentDay = 10;
  double savingsTargetPercentage = 20.0;
}

class BehaviorProfile {
  Map<String, String> observedHabits = {};
}

class Preferences {
  bool prefersCharts = true;
  bool isDarkMode = true;
}

class ConversationMemory {
  final ShortMemory shortMemory = ShortMemory();
  final FinancialProfile financialProfile = FinancialProfile();
  final BehaviorProfile behaviorProfile = BehaviorProfile();
  final Preferences preferences = Preferences();

  ExecutionPlan? get lastPlan => shortMemory.lastPlan;

  void clear() {
    shortMemory.clear();
  }

  static final _followUpCue = RegExp(
      r'^\s*(and|also|what about|how about|only|just|same|compare\s+(?:it\s+|this\s+|that\s+)?(?:with|to|against))\b|\b(of those|of them)\b');

  static final _comparesWithMonth = RegExp(
      '^\\s*(?:and\\s+)?compared?\\s+(?:it\\s+|this\\s+|that\\s+)?(?:with|to|against)\\s+(?:${RulePlanner.monthNames})\\b',
      caseSensitive: false);

  /// Earlier filters apply only when [query] is worded as a follow-up.
  ExecutionPlan mergeNewPlan(ExecutionPlan newPlan, {required String query}) {
    final last = shortMemory.lastPlan;
    final isFollowUp = last != null &&
        newPlan.intent != 'decision' &&
        _followUpCue.hasMatch(query.toLowerCase());

    if (!isFollowUp) {
      shortMemory.lastPlan = newPlan;
      return newPlan;
    }

    final newEntity = newPlan.merchant != null || newPlan.category != null;
    // "Compare it with October" sets the month just answered against October, not this month.
    final against = _comparesWithMonth.hasMatch(query) && last.targetMonth != null && last.targetYear != null
        ? RulePlanner.monthTyped(query) == newPlan.targetMonth
            ? DateTime(newPlan.targetYear!, newPlan.targetMonth!)
            : newPlan.comparisonMonth == null || newPlan.comparisonYear == null
                ? null
                : DateTime(newPlan.comparisonYear!, newPlan.comparisonMonth!)
        : null;
    // "Compare with last month" asks about the month just answered, against the one before it.
    final comparesLast = newPlan.intent == 'compare' &&
        (against != null || !RulePlanner.namesMonth(query)) &&
        last.targetMonth != null &&
        last.targetYear != null;
    final responseType = newPlan.responseType != 'financial_review' ? newPlan.responseType : last.responseType;
    // After the latest entries of all dates, a follow-up of another kind ("and food?") takes its own month.
    final leavesLatest = last.responseType == 'recent_transactions' &&
        last.targetYear == null &&
        !RulePlanner.readsDays(last.timeFilter) &&
        responseType != 'recent_transactions';
    // A follow-up year ("and in 2025?") does not replace the month of an answer about one month,
    // and such an answer after a year answer ("and budget status?") takes its own month.
    final keepPeriod = !leavesLatest &&
        !(last.targetMonth == null && RulePlanner.monthAnswers.contains(responseType)) &&
        (comparesLast ||
            !RulePlanner.namesPeriod(query) ||
            (newPlan.targetMonth == null && RulePlanner.monthAnswers.contains(responseType)));
    final targetMonth = keepPeriod ? last.targetMonth : newPlan.targetMonth;
    final targetYear = keepPeriod ? last.targetYear : newPlan.targetYear;
    // A comparison follow-up with no second month ("and last month?") keeps the same pair when
    // the period is kept, and otherwise compares its month with the one before.
    final before = comparesLast && against != null && against != DateTime(last.targetYear!, last.targetMonth!)
        ? against
        : comparesLast
        // "Compare with this month" sets the month just answered against this one.
        ? RulePlanner.plain(query).contains('this month') &&
                newPlan.targetMonth != null && newPlan.targetYear != null &&
                (newPlan.targetMonth, newPlan.targetYear) != (last.targetMonth, last.targetYear)
            ? DateTime(newPlan.targetYear!, newPlan.targetMonth!)
            : DateTime(last.targetYear!, last.targetMonth! - 1)
        : responseType == 'comparison' && newPlan.comparisonMonth == null && targetMonth != null && targetYear != null
            ? (keepPeriod && last.comparisonMonth != null && last.comparisonYear != null
                ? DateTime(last.comparisonYear!, last.comparisonMonth!)
                : DateTime(targetYear, targetMonth - 1))
            : null;
    // An answer about all of the user's money ("and my income?") takes no earlier filter, only the
    // period: the planner clears the filters for it, and a cleared filter is not one left unsaid.
    final whole = const {'income_summary', 'savings_rate', 'bills_due', 'subscription_summary'}
        .contains(newPlan.responseType);
    final merged = ExecutionPlan(
      intent: newPlan.intent != 'search' ? newPlan.intent : last.intent,
      responseType: responseType,
      merchant: whole || newEntity ? newPlan.merchant : last.merchant,
      category: whole || newEntity ? newPlan.category : last.category,
      minAmount: whole ? newPlan.minAmount : newPlan.minAmount ?? last.minAmount,
      maxAmount: whole ? newPlan.maxAmount : newPlan.maxAmount ?? last.maxAmount,
      targetMonth: targetMonth,
      targetYear: targetYear,
      comparisonMonth: before?.month ?? newPlan.comparisonMonth,
      comparisonYear: before?.year ?? newPlan.comparisonYear,
      paymentMethod: whole ? newPlan.paymentMethod : newPlan.paymentMethod ?? last.paymentMethod,
      // A day or week is the period itself, so it goes when the follow-up takes another period. Any
      // other time filter ("weekend") is a filter, which an answer about all money does not take.
      timeFilter: newPlan.timeFilter ??
          ((keepPeriod && RulePlanner.readsDays(last.timeFilter)) || (!whole && !RulePlanner.readsDays(last.timeFilter))
              ? last.timeFilter
              : null),
      targetType: whole ? newPlan.targetType : newPlan.targetType ?? last.targetType,
      requiredTools: newPlan.requiredTools.isNotEmpty ? newPlan.requiredTools : last.requiredTools,
      requiredStrategies: newPlan.requiredStrategies.isNotEmpty ? newPlan.requiredStrategies : last.requiredStrategies,
      needsForecast: newPlan.needsForecast || last.needsForecast,
      needsDecision: newPlan.needsDecision,
      needsCoaching: newPlan.needsCoaching || last.needsCoaching,
      confidence: newPlan.confidence,
    );

    shortMemory.lastPlan = merged;
    return merged;
  }
}
