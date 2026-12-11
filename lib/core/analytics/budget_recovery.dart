import 'daily_budget_calculator.dart';

/// Projection of when a negative Money Map balance becomes spendable again.
///
/// It reuses the existing [DailySpendingCalculator] output, so recovery always
/// agrees with the allocation and rollover engine (including the paise
/// remainder spread across the first days of the month). It never writes
/// anything and assumes no additional spending.
class BudgetRecoveryProjection {
  /// Amount currently overspent (positive), in minor units.
  final int overspentMinor;

  /// Days from today until the balance is first strictly positive, or null if
  /// that cannot happen within the current month.
  final int? daysToRecover;

  /// The calendar date of that first positive balance.
  final DateTime? recoveryDate;

  /// Spendable balance on [recoveryDate], in minor units.
  final int? balanceOnRecoveryMinor;

  const BudgetRecoveryProjection({
    required this.overspentMinor,
    this.daysToRecover,
    this.recoveryDate,
    this.balanceOnRecoveryMinor,
  });

  bool get recoversThisMonth => daysToRecover != null;

  /// Returns null unless the current month's spendable balance is negative.
  ///
  /// A balance of exactly zero is not spendable funds, so recovery is the
  /// first day the balance is greater than zero. Deficits are never carried
  /// into the next month.
  static BudgetRecoveryProjection? project(DailyBudgetMonthSummary summary) {
    final today = summary.currentDay;
    if (summary.totalBudgetMinor <= 0 || today < 1 || today > summary.days.length) {
      return null;
    }
    final balance = summary.days[today - 1].remainingMinor;
    if (balance >= 0) return null;

    var projected = balance;
    for (var day = today + 1; day <= summary.totalDays; day++) {
      final allowance = summary.days[day - 1].baseAllowanceMinor;
      if (allowance <= 0) continue; // nothing is added on this day
      projected += allowance;
      if (projected > 0) {
        return BudgetRecoveryProjection(
          overspentMinor: -balance,
          daysToRecover: day - today,
          recoveryDate: summary.days[day - 1].date,
          balanceOnRecoveryMinor: projected,
        );
      }
    }
    return BudgetRecoveryProjection(overspentMinor: -balance);
  }
}
