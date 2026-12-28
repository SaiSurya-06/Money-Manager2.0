import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/utils/app_logger.dart';
import '../core/utils/date_helpers.dart';
import '../core/analytics/financial_snapshot_builder.dart';
import '../core/analytics/money_intelligence_engine.dart';
import '../core/analytics/models/money_intelligence_report.dart';
import 'transactions_provider.dart';
import 'budgets_provider.dart';
import 'savings_goals_provider.dart';
import 'debts_provider.dart';
import 'accounts_provider.dart';
import 'categories_provider.dart';

class MoneyIntelligenceState {
  final MoneyIntelligenceReport? report;
  /// Month [report] was built for. It differs from [selectedMonth] while a new month loads.
  final String? reportMonth;
  final String selectedMonth; // e.g. '2026-07'
  final double simulatedPurchaseAmount;
  final bool isLoading;
  final String? errorMessage;

  MoneyIntelligenceState({
    this.report,
    this.reportMonth,
    required this.selectedMonth,
    this.simulatedPurchaseAmount = 0.0,
    this.isLoading = false,
    this.errorMessage,
  });

  /// The report for [selectedMonth], or null while only another month's report is held.
  /// Screens read this, so a failed or slow recalculation never shows last month's figures under this month.
  MoneyIntelligenceReport? get currentReport => reportMonth == selectedMonth ? report : null;

  MoneyIntelligenceState copyWith({
    MoneyIntelligenceReport? report,
    String? reportMonth,
    String? selectedMonth,
    double? simulatedPurchaseAmount,
    bool? isLoading,
    String? errorMessage,
  }) {
    return MoneyIntelligenceState(
      report: report ?? this.report,
      reportMonth: reportMonth ?? this.reportMonth,
      selectedMonth: selectedMonth ?? this.selectedMonth,
      simulatedPurchaseAmount: simulatedPurchaseAmount ?? this.simulatedPurchaseAmount,
      isLoading: isLoading ?? this.isLoading,
      errorMessage: errorMessage,
    );
  }
}

class MoneyIntelligenceNotifier extends StateNotifier<MoneyIntelligenceState> {
  final Ref _ref;
  late final FinancialSnapshotBuilder _builder =
      FinancialSnapshotBuilder(clock: _ref.read(budgetsClockProvider));
  Future<void>? _recalculation;
  int _revision = 0;

  /// [calculateOnStart] false lets a test hold the state without a database.
  MoneyIntelligenceNotifier(this._ref, {bool calculateOnStart = true})
      : super(MoneyIntelligenceState(
          selectedMonth: DateHelpers.toMonthString(_ref.read(budgetsClockProvider)()),
        )) {
    _ref.listen(transactionsProvider.select((state) => state.transactions),
        (_, __) => _recalculate());
    _ref.listen(budgetsProvider.select((state) => state.budgets),
        (_, __) => _recalculate());
    _ref.listen(savingsGoalsProvider.select((state) => state.goals),
        (_, __) => _recalculate());
    _ref.listen(debtsProvider.select((state) => state.debts),
        (_, __) => _recalculate());
    _ref.listen(accountsProvider.select((state) => state.accounts),
        (_, __) => _recalculate());
    // A renamed category changes the names in the insights (A8).
    _ref.listen(categoriesProvider.select((state) => state.categories),
        (_, __) => _recalculate());
    if (calculateOnStart) _recalculate();
  }

  Future<void> _recalculate() {
    _revision++;
    return _recalculation ??= Future<void>.microtask(_drainRecalculations);
  }

  Future<void> _drainRecalculations() async {
    try {
      if (!mounted) return;
      state = state.copyWith(isLoading: true);
      var completed = 0;
      while (mounted && completed != _revision) {
        completed = _revision;
        final month = state.selectedMonth;
        final amount = state.simulatedPurchaseAmount;
        try {
          final snapshot = await _builder.build(month);
          if (!mounted || completed != _revision) continue;
          final report = await MoneyIntelligenceOrchestrator.instance.orchestrate(
            snapshot,
            simulatedPurchaseAmount: amount,
          );
          if (!mounted || completed != _revision) continue;
          state = state.copyWith(report: report, reportMonth: month, isLoading: false);
        } catch (e, stackTrace) {
          if (!mounted || completed != _revision) continue;
          AppLogger.e('Money Map calculation failed', error: e, stackTrace: stackTrace, tag: 'MoneyIntelligence');
          state = state.copyWith(
            isLoading: false,
            errorMessage: 'The Money Map could not be calculated. Pull to refresh to try again.',
          );
        }
      }
    } finally {
      _recalculation = null;
    }
  }

  Future<void> selectMonth(String month) async {
    if (state.selectedMonth == month) return;
    state = state.copyWith(selectedMonth: month, simulatedPurchaseAmount: 0.0);
    await _recalculate();
  }

  Future<void> runSimulatedPurchase(double amount) async {
    state = state.copyWith(simulatedPurchaseAmount: amount);
    await _recalculate();
  }
}

final moneyIntelligenceProvider = StateNotifierProvider<MoneyIntelligenceNotifier, MoneyIntelligenceState>((ref) {
  return MoneyIntelligenceNotifier(ref);
});
