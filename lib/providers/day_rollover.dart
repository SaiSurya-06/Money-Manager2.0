import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'analytics_provider.dart';
import 'budgets_provider.dart';
import 'money_intelligence_provider.dart';
import 'planning_state_provider.dart';
import 'transactions_provider.dart';

/// Reloads the date-based figures when the app returns on a new calendar day (#93):
/// due recurring entries are posted, analytics and the current budget month move on.
class DayRollover {
  DayRollover(this._ref, {DateTime Function()? clock}) : _clock = clock ?? DateTime.now {
    _lastDay = _day(_clock());
  }

  final Ref _ref;
  final DateTime Function() _clock;
  late DateTime _lastDay;

  static DateTime _day(DateTime t) => DateTime(t.year, t.month, t.day);

  /// Returns true when the day had changed and the figures were reloaded.
  Future<bool> onResumed() async {
    final today = _day(_clock());
    if (today == _lastDay) return false;
    _lastDay = today;
    await _ref.read(transactionsProvider.notifier).loadTransactions(postDue: true);
    _ref.read(budgetsProvider.notifier).followToday(today);
    // The plan and the Money Map follow the budgets, so a plan saved now goes to the month on screen (#12).
    final month = _ref.read(budgetsProvider).selectedMonth;
    _ref.read(planningStateProvider.notifier).changeMonth(month);
    _ref.read(moneyIntelligenceProvider.notifier).selectMonth(month);
    _ref.read(analyticsProvider.notifier).refreshAnalytics();
    return true;
  }
}

final dayRolloverProvider = Provider<DayRollover>((ref) => DayRollover(ref));
