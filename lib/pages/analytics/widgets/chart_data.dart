import '../../../models/transaction.dart';

/// One cell of the spending heatmap: a real date of the month, or a blank
/// before the first and after the last day.
class HeatmapDay {
  final int? day;
  final double amount;
  const HeatmapDay(this.day, this.amount);
}

/// Weeks (Monday first) of [month] with each day's expense total, so a cell's
/// number and weekday match the underlying transactions (#65).
List<List<HeatmapDay>> heatmapWeeks(Iterable<Transaction> transactions, DateTime month) {
  final days = DateTime(month.year, month.month + 1, 0).day;
  final offset = DateTime(month.year, month.month, 1).weekday - 1;
  final totals = List<double>.filled(days + 1, 0);
  for (final tx in transactions) {
    if (tx.type == 'expense' && tx.date.year == month.year && tx.date.month == month.month) {
      totals[tx.date.day] += tx.amount;
    }
  }
  final weeks = (offset + days + 6) ~/ 7;
  return [
    for (var w = 0; w < weeks; w++)
      [
        for (var d = 0; d < 7; d++)
          () {
            final day = w * 7 + d - offset + 1;
            return day < 1 || day > days ? const HeatmapDay(null, 0) : HeatmapDay(day, totals[day]);
          }(),
      ],
  ];
}

/// The largest [top] categories, then everything else as one "Other categories" step.
List<MapEntry<String, double>> topWithOther(List<MapEntry<String, double>> sortedDescending, {int top = 4}) {
  if (sortedDescending.length <= top) return sortedDescending;
  final rest = sortedDescending.skip(top).fold<double>(0, (sum, e) => sum + e.value);
  return [...sortedDescending.take(top), MapEntry('Other categories', rest)];
}

/// Bar width as a share of the largest value, never below a visible sliver.
double barFraction(double value, double largest) =>
    largest <= 0 ? 0 : (value / largest).clamp(0.05, 1.0);
