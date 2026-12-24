import '../../utils/currency_formatter.dart';
import '../capability.dart';
import '../explainable_value.dart';
import '../models/monthly_forecast.dart';
import '../month_end_projection.dart';
import 'income_predictor.dart';
import 'cash_flow_predictor.dart';
import 'goal_predictor.dart';

class ForecastService implements Capability<MonthlyForecast> {
  @override
  String get id => 'forecast_service';
  @override
  String get version => '1.0.0';
  @override
  String get name => 'Forecast Service';
  @override
  List<Type> get dependencies => [];
  @override
  bool get isEnabled => true;

  final IncomePredictor _incomePredictor = IncomePredictor();
  final CashFlowPredictor _cashFlowPredictor = CashFlowPredictor();
  final GoalPredictor _goalPredictor = GoalPredictor();

  @override
  Future<void> initialize() async {}

  @override
  bool supports(Intent intent) => false;

  @override
  Future<MonthlyForecast> execute(OrchestratorContext context) async {
    final now = context.snapshot.selectedDate;
    final double spentSoFar = context.expenseAnalysis?.totalExpense ?? 0.0;
    final int totalDays = DateTime(now.year, now.month + 1, 0).day;
    final int elapsedDays = now.day > 0 ? now.day : 1;

    // 1. Spending Forecast: what earlier months spent on the days still to come, or the pace so
    // far when there is no earlier month (A1).
    final int? usualMinor = monthEndSpendMinor(spendingRows(context.snapshot.transactions), now);
    final double projectedSpend = usualMinor != null ? usualMinor / 100 : (spentSoFar / elapsedDays) * totalDays;
    final double spendConfidence = elapsedDays >= 20 ? 0.95 : (elapsedDays >= 10 ? 0.80 : 0.60);

    final predictedMonthEndSpend = ExplainableValue<double>(
      value: projectedSpend,
      reason: usualMinor != null
          ? 'Spent so far plus what up to three earlier months spent on the days still to come.'
          : 'Extrapolated from spending burn rate of ${CurrencyFormatter.symbol}${(spentSoFar / elapsedDays).toStringAsFixed(0)}/day over $elapsedDays days.',
      confidence: spendConfidence,
      dataUsed: 'Spent: ${CurrencyFormatter.symbol}${spentSoFar.toStringAsFixed(0)}, Month Days: $totalDays',
    );

    // 2. Income Forecast
    final predictedIncome = await _incomePredictor.execute(context);

    // 3. Month End Balance Forecast
    final double balance = context.snapshot.accounts
        .where((acc) => acc.type != 'Credit Card')
        .fold(0.0, (sum, acc) => sum + acc.balance);
    
    // The balance already holds what came in and went out so far this month, so only the
    // rest of the month is added (Audit v2 #93).
    final double incomeSoFar = context.incomeAnalysis?.totalIncome ?? 0.0;
    final double incomeToCome = (predictedIncome.value - incomeSoFar).clamp(0.0, double.infinity);
    final double spendToCome = (projectedSpend - spentSoFar).clamp(0.0, double.infinity);
    final double projectedEndBalance = balance + (incomeToCome - spendToCome);
    final predictedMonthEndBalance = ExplainableValue<double>(
      value: projectedEndBalance,
      reason: 'Calculated as today\'s cash balance plus income still expected this month minus spending still expected (net ${CurrencyFormatter.symbol}${(incomeToCome - spendToCome).toStringAsFixed(0)}).',
      confidence: predictedIncome.confidence * spendConfidence,
      dataUsed: 'Cash: ${CurrencyFormatter.symbol}${balance.toStringAsFixed(0)}, Still to come: ${CurrencyFormatter.symbol}${(incomeToCome - spendToCome).toStringAsFixed(0)}',
    );

    // 4. Cash Flow Daily coordinates
    final cashFlowTrend = await _cashFlowPredictor.execute(context);

    // 5. Goal Forecast dates
    final goalForecasts = await _goalPredictor.execute(context);

    final forecast = MonthlyForecast(
      predictedMonthEndSpend: predictedMonthEndSpend,
      predictedMonthEndBalance: predictedMonthEndBalance,
      predictedIncomeTotal: predictedIncome,
      cashFlowTrend: cashFlowTrend,
      goalForecasts: goalForecasts,
    );

    context.forecast = forecast; // Cache in context
    return forecast;
  }
}
