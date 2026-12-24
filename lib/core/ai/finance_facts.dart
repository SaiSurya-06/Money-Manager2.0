/// Income and spending of one calendar month, in paise, counted with the
/// shared ledger rules (transfers, card payments and goal moves left out,
/// split parts counted once).
class MonthTotals {
  final String month; // yyyy-MM
  final int incomeMinor;
  final int spentMinor;
  const MonthTotals(this.month, this.incomeMinor, this.spentMinor);
}

/// The figures worked out on the phone for the user's own AI, so the AI
/// reasons over checked totals instead of adding up rows itself.
class FinanceFacts {
  FinanceFacts._();

  static double rupees(int minor) => minor / 100;

  /// Monthly cost of a recurring rule of [amountMinor] that repeats [recurrence].
  static int monthlyMinor(int amountMinor, String recurrence) => switch (recurrence) {
        'daily' => amountMinor * 365 ~/ 12,
        'weekly' => amountMinor * 52 ~/ 12,
        'yearly' => amountMinor ~/ 12,
        _ => amountMinor,
      };

  static String monthKey(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}';

  /// Whole calendar months of records before [today]'s month. The month the
  /// records start in counts only when it starts on the 1st.
  static int fullMonths(DateTime? firstRecord, DateTime today) {
    if (firstRecord == null) return 0;
    final firstFull = firstRecord.day == 1
        ? DateTime(firstRecord.year, firstRecord.month)
        : DateTime(firstRecord.year, firstRecord.month + 1);
    final current = DateTime(today.year, today.month);
    final n = (current.year - firstFull.year) * 12 + current.month - firstFull.month;
    return n < 0 ? 0 : n;
  }

  /// The headline figures: averages over the full months in [months], this
  /// month so far, and what income would cover spending (and goals).
  static Map<String, Object?> summary({
    required DateTime today,
    required DateTime? firstRecord,
    required List<MonthTotals> months,
    required int billsPerMonthMinor,
    required int goalsPerMonthMinor,
    required int debtPaymentsPerMonthMinor,
    int debtPaymentsOutsideSpendingMinor = 0,
  }) {
    final current = monthKey(today);
    final full = fullMonths(firstRecord, today);
    final firstFullKey = firstRecord == null
        ? current
        : monthKey(firstRecord.day == 1
            ? DateTime(firstRecord.year, firstRecord.month)
            : DateTime(firstRecord.year, firstRecord.month + 1));
    final past = [
      for (final m in months)
        if (m.month.compareTo(current) < 0 && m.month.compareTo(firstFullKey) >= 0) m
    ];
    final now = months.where((m) => m.month == current).firstOrNull ?? MonthTotals(current, 0, 0);
    final daysInMonth = DateTime(today.year, today.month + 1, 0).day;
    final projected = now.spentMinor * daysInMonth ~/ today.day;

    int? average(int Function(MonthTotals) f) =>
        past.isEmpty ? null : past.fold<int>(0, (s, m) => s + f(m)) ~/ past.length;
    final avgIncome = average((m) => m.incomeMinor);
    final avgSpent = average((m) => m.spentMinor);
    final spendBase = avgSpent ?? projected;

    return {
      'full_months_of_records': full,
      'months_averaged': past.length,
      'average_monthly_income': avgIncome == null ? null : rupees(avgIncome),
      'average_monthly_spending': avgSpent == null ? null : rupees(avgSpent),
      'average_monthly_surplus': avgIncome == null || avgSpent == null ? null : rupees(avgIncome - avgSpent),
      'this_month': {
        'month': current,
        'income_so_far': rupees(now.incomeMinor),
        'spending_so_far': rupees(now.spentMinor),
        'days_passed': today.day,
        'days_in_month': daysInMonth,
        'spending_projected_for_month': rupees(projected),
      },
      'recurring_bills_per_month': rupees(billsPerMonthMinor),
      'goal_saving_needed_per_month': rupees(goalsPerMonthMinor),
      'debt_payments_per_month': rupees(debtPaymentsPerMonthMinor),
      // Loan payments made as transfers to a linked account are not spending, but still need income.
      'debt_payments_not_in_spending_per_month': rupees(debtPaymentsOutsideSpendingMinor),
      'income_needed_to_cover_spending': rupees(spendBase + debtPaymentsOutsideSpendingMinor),
      'income_needed_to_cover_spending_and_goals':
          rupees(spendBase + debtPaymentsOutsideSpendingMinor + goalsPerMonthMinor),
    };
  }
}

/// How far an answer can be trusted, worked out on the phone: never only the
/// AI's own word.
class AnswerConfidence {
  final int percent;
  final String reason;
  const AnswerConfidence(this.percent, this.reason);

  String get label => percent >= 80 ? 'High' : percent >= 55 ? 'Medium' : 'Low';

  /// The line shown under an answer.
  String get line => 'Confidence: $label ($percent%) · $reason';

  static final _rupeeFigure = RegExp(r'(?:₹|\brs\.?|\binr)\s*([\d,]+(?:\.\d+)?)', caseSensitive: false);

  /// From the months of records behind the answer, the share of its rupee
  /// figures found in [facts] (or as a sum or difference of two of them), and
  /// the AI's own rating when it gave one.
  static AnswerConfidence rate({
    required int fullMonths,
    String? answer,
    Object? facts,
    int? aiRating,
    bool unmatchedQuestion = false,
  }) {
    var percent = fullMonths >= 6
        ? 92
        : fullMonths >= 3
            ? 85
            : fullMonths >= 1
                ? 72
                : 55;
    final reasons = <String>[
      fullMonths == 0
          ? 'less than one full month of records'
          : 'based on $fullMonths full month${fullMonths == 1 ? '' : 's'} of records',
    ];
    if (unmatchedQuestion) {
      percent = percent < 40 ? percent : 40;
      reasons.insert(0, 'I could not match this question exactly, so this is your month overview');
    }
    if (answer != null && facts != null) {
      final unchecked = _uncheckedFigures(answer, facts);
      if (unchecked > 0) {
        // A figure not in the records is never rated High.
        percent = (percent - 12 * unchecked).clamp(0, 79);
        reasons.add('$unchecked figure${unchecked == 1 ? ' is' : 's are'} the AI\'s own estimate');
      }
    }
    if (aiRating != null && aiRating >= 0 && aiRating < percent) percent = aiRating;
    return AnswerConfidence(percent.clamp(15, 95), reasons.join('; '));
  }

  static int _uncheckedFigures(String answer, Object facts) {
    final known = <double>[];
    void walk(Object? v) {
      if (v is num) {
        known.add(v.toDouble());
      } else if (v is Map) {
        v.values.forEach(walk);
      } else if (v is List) {
        v.forEach(walk);
      }
    }

    walk(facts);
    // shortcut: pairs only from the first 300 figures, so a long history stays fast; raise if answers
    // that quote sums of older months are marked as estimates.
    final pool = known.take(300).toList();
    bool close(double a, double b) => (a - b).abs() <= (b.abs() * 0.01 < 1 ? 1 : b.abs() * 0.01);
    bool found(double x) {
      if (pool.any((k) => close(x, k))) return true;
      for (var i = 0; i < pool.length; i++) {
        for (var j = i + 1; j < pool.length; j++) {
          if (close(x, pool[i] + pool[j]) || close(x, (pool[i] - pool[j]).abs())) return true;
        }
      }
      return false;
    }

    var unchecked = 0;
    for (final m in _rupeeFigure.allMatches(answer)) {
      final x = double.tryParse(m.group(1)!.replaceAll(',', ''));
      if (x != null && x > 0 && !found(x)) unchecked++;
    }
    return unchecked;
  }
}
