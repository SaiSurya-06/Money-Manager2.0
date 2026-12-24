import '../ai/finance_facts.dart';
import '../utils/currency_formatter.dart';
import '../utils/date_helpers.dart';
import 'financial_brain.dart';
import 'retriever.dart';

class CoachingResult {
  final String summary;
  final List<String> insights;
  final List<String> warnings;
  final List<String> recommendations;
  final List<String> nextActions;
  final String motivationalMessage;
  final String chartType;

  // Reasoning trace & Follow-ups
  final List<String> evidenceChecklist;
  final Map<String, dynamic> scopeDetails;
  final List<String> followUps;

  CoachingResult({
    required this.summary,
    this.insights = const [],
    this.warnings = const [],
    this.recommendations = const [],
    this.nextActions = const [],
    this.motivationalMessage = '',
    this.chartType = 'NONE',
    this.evidenceChecklist = const [],
    this.scopeDetails = const {},
    this.followUps = const [],
  });

  factory CoachingResult.empty() {
    return CoachingResult(
      summary: 'I could not retrieve enough data to answer. Please check your accounts or add transactions.',
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'summary': summary,
      'insights': insights,
      'warnings': warnings,
      'recommendations': recommendations,
      'nextActions': nextActions,
      'motivationalMessage': motivationalMessage,
      'chartType': chartType,
      'evidenceChecklist': evidenceChecklist,
      'scopeDetails': scopeDetails,
      'followUps': followUps,
    };
  }
}

/// Words the answer. Every figure comes from the retrieved records or from a
/// calculation on them, and every period comes from the retrieved period.
class CoachingEngine implements FinancialEngine {
  /// An amount with digit grouping, in the style the budget screens use: lakh
  /// and crore grouping for rupees, thousands grouping for other currencies.
  static String money(num value) {
    final code = CurrencyFormatter.displayCurrency;
    final text = CurrencyFormatter.format(value.abs().toDouble(), code,
        locale: code.toUpperCase() == 'INR' ? 'en_IN' : null);
    // No minus sign on an amount that shows as zero.
    return value < 0 && text.contains(RegExp(r'[1-9]')) ? '-$text' : text;
  }

  @override
  Future<FinancialContext> execute(FinancialContext context) async =>
      context.copyWith(coaching: _answer(context));

  /// The income that covers average spending, with the sum shown, from the
  /// FinanceFacts.summary figures in [facts]. Goal saving is added when [query] names goals.
  static String _incomeNeeded(Map<String, Object?> facts, String query) {
    final s = facts['summary'] as Map<String, Object?>? ?? const {};
    final month = s['this_month'] as Map<String, Object?>? ?? const {};
    // In paise, so every sum shown adds up exactly.
    int p(Map<String, Object?> m, String key) => (((m[key] as num?) ?? 0) * 100).round();
    String rs(int minor) => money(minor / 100);
    final months = s['months_averaged'] as int? ?? 0;
    final averaged = s['average_monthly_spending'] != null;
    final base = averaged ? p(s, 'average_monthly_spending') : p(month, 'spending_projected_for_month');
    final loans = p(s, 'debt_payments_not_in_spending_per_month');
    final need = p(s, 'income_needed_to_cover_spending');
    if (!averaged && p(month, 'spending_so_far') <= 0 && loans <= 0) {
      return 'No spending is recorded yet, so I cannot work out the income you need.';
    }
    if (!averaged && s['income_needed_to_cover_spending'] == null) {
      return 'It is too early in the month to estimate the income you need: '
          '${rs(p(month, 'spending_so_far'))} spent in ${month['days_passed']} of ${month['days_in_month']} days so far.';
    }
    final lines = [
      averaged
          ? 'Your average spending over $months full ${months == 1 ? 'month' : 'months'} is **${rs(base)}** a month.'
          : 'There is no full month of records to average yet, so this is based on this month so far: '
              '${rs(p(month, 'spending_so_far'))} spent in ${month['days_passed']} of ${month['days_in_month']} days, '
              'on pace for **${rs(base)}**.',
      loans > 0
          ? 'To meet your expenses you need about **${rs(need)}** a month: '
              '${rs(base)} spending + ${rs(loans)} loan payments to linked loan accounts = ${rs(need)}.'
          : 'So to meet your expenses you need about **${rs(need)}** a month.',
    ];
    var total = need;
    if (RegExp(r'\bgoals?\b').hasMatch(query.toLowerCase())) {
      final goals = p(s, 'goal_saving_needed_per_month');
      if (goals > 0) {
        total = p(s, 'income_needed_to_cover_spending_and_goals');
        lines.add('To also save what your goals need by their dates: '
            '${rs(need)} + ${rs(goals)} for goals = **${rs(total)}** a month.');
      } else {
        lines.add('None of your goals needs a monthly amount by a target date, so nothing is added for them.');
      }
    }
    final income = p(s, 'average_monthly_income');
    if (s['average_monthly_income'] != null && income > 0) {
      lines.add(income >= total
          ? 'Your average income is ${rs(income)} a month, so ${rs(income - total)} is left after that.'
          : 'Your average income is ${rs(income)} a month, so you are short by ${rs(total - income)} a month.');
    }
    return lines.join('\n\n');
  }

  static CoachingResult _answer(FinancialContext context) {
    final plan = context.plan;
    final data = context.rawData;
    final metrics = context.metrics;
    final period = data.period;
    final inPeriod = data.inPeriod;
    final income = (metrics['totalIncome'] as num? ?? 0).toDouble();
    final expense = (metrics['totalExpense'] as num? ?? 0).toDouble();
    final count = metrics['expenseCount'] as int? ?? 0;
    final scope = <String, dynamic>{
      'transactionsScanned': data.transactions.length,
      'accountsChecked': data.balances.length,
      'dateRange': period,
    };

    CoachingResult say(
      String summary, {
      List<String> insights = const [],
      List<String> warnings = const [],
      List<String> followUps = const [],
      String chart = 'NONE',
    }) =>
        CoachingResult(
          summary: summary,
          insights: insights,
          warnings: warnings,
          chartType: chart,
          scopeDetails: scope,
          followUps: followUps,
        );

    if (context.evaluation.needsClarification) {
      return say(context.evaluation.clarificationPrompt);
    }

    String recurringList() => data.recurring.map((r) {
          final next = r['next_due'] as DateTime?;
          return '• ${r['title']}: ${money(r['amount'] as num)} (${r['recurrence']})'
              '${next == null ? '' : ', next on ${DateHelpers.formatDate(next)}'}';
        }).join('\n');

    switch (plan.responseType) {
      case 'account_balance':
        if (data.balances.isEmpty) {
          return say('You have no accounts recorded yet, so there is no balance to show.');
        }
        final lines = data.balances
            .map((b) => '• ${b['name'] ?? 'Account'}: ${money(b['balance'] as num? ?? 0)}')
            .join('\n');
        final worth =
            'Your net worth is **${money(data.netWorth)}**. It counts your account balances and the money saved in your goals, less any loans not linked to an account.\n\nYour recorded account balances:\n$lines';
        // A question about loans is answered with them first; a balance question is unchanged.
        final loans = !RegExp(r'\b(owe|loans?|debts?|emis?)\b').hasMatch(context.query.toLowerCase())
            ? null
            : data.debts.isEmpty
                ? 'No open debt or loan is recorded in the Debt Tracker.'
                : 'Your open debts and loans:\n${data.debts.map((d) => '• ${d['name']}: ${money(d['balance'] as num)} owed'
                    '${(d['monthly_payment'] as num) > 0 ? ', paying ${money(d['monthly_payment'] as num)} a month' : ''}').join('\n')}';
        return say(
          loans == null ? worth : '$loans\n\n$worth',
          followUps: ['Show bills due', 'Recent transactions'],
        );

      case 'bills_due':
        // Every listed rule is on an active account, so the app records it on its day.
        final monthly = data.recurring.fold<int>(
            0,
            (s, r) => s + FinanceFacts.monthlyMinor(
                (r['amount_minor'] as int?) ?? ((r['amount'] as num) * 100).round(), r['recurrence'] as String));
        return say(data.recurring.isEmpty
            ? 'You have no recurring payments recorded, so I have no bills to list. Add a repeating transaction to track one.'
            : 'These are the recurring payments you have recorded, **${money(monthly / 100)}** a month in all. '
                'Each is added to your records automatically on its day.\n\n${recurringList()}');

      case 'subscription_summary':
        return say(data.recurring.isEmpty
            ? 'You have no recurring payments recorded, so I cannot list any subscriptions.'
            : 'These are the recurring payments you have recorded. Some may be bills rather than subscriptions.\n\n${recurringList()}');

      case 'goal_progress':
        if (data.goals.isEmpty) {
          return say('You have no savings goals recorded yet.');
        }
        final lines = data.goals
            .map((g) => '• ${g['name']}: ${money(g['current_amount'] as num? ?? 0)} of ${money(g['target_amount'] as num? ?? 0)}')
            .join('\n');
        final tips = context.forecast.goalAccelerationTips;
        return say('Your recorded savings goals:\n$lines${tips.isEmpty ? '' : '\n\n${tips.join('\n')}'}');

      case 'budget_status':
        if (data.budgets.isEmpty) {
          return say('You have no category budgets set for $period.');
        }
        final lines = data.budgets
            .map((b) => '• ${b['name']}: ${money(b['spent'] as num? ?? 0)} of ${money(b['limit_amount'] as num)}')
            .join('\n');
        return say('Your budgets for $period:\n$lines', warnings: context.forecast.burnRateAlerts);

      case 'affordability':
        return say(context.decision.decisionText,
            insights: [context.decision.recommendationText]);

      case 'income_needed':
        return say(_incomeNeeded(data.facts, context.query));

      case 'comparison':
        final investigation = context.investigation;
        // A running month is compared over the same days of each month, and both spans are named.
        final span = investigation.period ?? period;
        final other = investigation.comparisonPeriod ?? RetrievedData.periodName(plan.comparisonMonth, plan.comparisonYear);
        final change = investigation.absoluteIncrease;
        final verdict = change == 0
            ? 'Spending was the same in both${investigation.period == null ? ' months' : ''}.'
            : 'Spending was ${change > 0 ? 'up' : 'down'} by **${money(change.abs())}**.';
        return say(
          'You spent **${money(expense)}** in $span and **${money(expense - change)}** in $other. $verdict',
          warnings: investigation.anomalies,
          chart: 'BAR',
        );
    }

    if (context.scenario.isScenarioQuery) return say(context.scenario.scenarioSummary);

    // The latest entries of all dates name no period.
    final allDates = data.activeMonth == null && data.activeYear == null && data.span == null;
    if (data.transactions.isEmpty) {
      final what = plan.merchant ?? plan.category;
      final when = allDates ? 'yet' : 'for $period';
      return say(
        what == null
            ? 'No transactions are recorded $when.'
            : 'No transactions matching **$what** are recorded $when.',
        followUps: ['What about last month?', 'Recent transactions'],
      );
    }

    switch (plan.responseType) {
      case 'recent_transactions':
        final lines = data.transactions
            .where((t) => t['parent_id'] == null) // split parts are already in their parent
            .take(5)
            .map((t) => '• ${money(t['amount'] as num? ?? 0)} on ${t['category'] ?? 'Other'} (${t['title'] ?? 'Purchase'}) - ${t['date']}')
            .join('\n');
        return say('Your latest transactions${allDates ? '' : ' $inPeriod'}:\n\n$lines');

      case 'merchant_search':
        // Money that only came in from the name ("received from Rahul") is not spending there.
        if (expense == 0 && income > 0) {
          final received = (metrics['transactionCount'] as int? ?? 0) - count;
          return say('You received **${money(income)}** from **${plan.merchant}** $inPeriod, '
              'across **$received** ${received == 1 ? 'transaction' : 'transactions'}.');
        }
        return say(
          'You spent **${money(expense)}** at **${plan.merchant}** $inPeriod, across **$count** ${count == 1 ? 'transaction' : 'transactions'}.',
        );

      case 'category_spending':
        return say('You spent **${money(expense)}** on **${plan.category}** $inPeriod.');

      case 'income_summary':
        return say(
          'You recorded **${money(income)}** of income $inPeriod. Spending $inPeriod was **${money(expense)}**, so income minus spending is **${money(income - expense)}**.',
          warnings: income < expense ? ['Spending was higher than income $inPeriod.'] : const [],
        );

      case 'savings_rate':
        final rate = (metrics['savingsRate'] as num? ?? 0).toDouble();
        if (income <= 0) {
          return say('No income is recorded for $period, so there is no savings rate to work out.');
        }
        return say(
          income < expense
              ? 'You spent more than you earned $inPeriod, so nothing was saved: **${money(income)}** came in and **${money(expense)}** went out.'
              : 'You saved **${rate.toStringAsFixed(1)}%** of your income $inPeriod: **${money(income)}** came in, **${money(expense)}** was spent, and **${money(income - expense)}** was left.',
          followUps: ['How are my savings goals?', 'Compare with last month'],
        );

      case 'largest_transaction':
        final largest = metrics['largestTransaction'] as Map<String, dynamic>?;
        return say(largest == null
            ? 'No spending is recorded for $period.'
            : 'Your largest expense $inPeriod was **${largest['title']}** at **${money(largest['amount'] as num)}**.');
    }

    // Financial review, and any question with filters but no special answer.
    final filtered = plan.merchant != null ||
        plan.category != null ||
        plan.minAmount != null ||
        plan.maxAmount != null ||
        plan.paymentMethod != null ||
        plan.timeFilter != null ||
        plan.targetType != null;
    final overall = context.scores.overallScore;
    final savingsRate = (metrics['savingsRate'] as num? ?? 0).toDouble();
    final topCategory = metrics['topCategory']?.toString() ?? 'N/A';

    final summary = filtered
        ? 'For $period, the matching transactions add up to **${money(expense)}** spent'
            '${income > 0 ? ' and **${money(income)}** received' : ''}.'
        : 'Here is $period: **${money(income)}** income and **${money(expense)}** spending.'
            '${overall == null ? ' The health score is unavailable right now.' : ' Your overall Health Score is **${overall.toStringAsFixed(0)}/100**.'}';

    final q = context.query.toLowerCase();
    // Asking how to save shows where the money goes.
    final pie = RegExp(r'\b(category|breakdown|most|where did|save more|save money|spend less|cut (?:back|down))\b').hasMatch(q);
    return say(
      summary,
      chart: pie ? 'PIE' : 'NONE',
      insights: [
        if (!filtered && income > 0) 'You saved ${savingsRate.toStringAsFixed(1)}% of your income.',
        if (topCategory != 'N/A') 'Top spending category: **$topCategory**',
      ],
      warnings: [...context.investigation.anomalies, ...context.forecast.burnRateAlerts],
      followUps: ['Compare with last month', 'Recent transactions'],
    );
  }
}
