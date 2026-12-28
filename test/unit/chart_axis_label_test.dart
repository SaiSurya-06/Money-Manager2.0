import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/pages/dashboard/widgets/chart_section.dart';

/// AN-14: y-axis labels in the user's currency never repeat along one axis. fl_chart 0.68 labels
/// the axis min, every multiple of the interval in between, and the max. Disposable figures.
void main() {
  /// The labels of the net worth axis for a line from [minY] to [maxY], in the order drawn.
  List<String> axis(double minY, double maxY, [String currency = 'INR']) {
    final bounds = netWorthChartBounds(minY, maxY);
    final interval = netWorthChartInterval(bounds);
    final ticks = {
      bounds.min,
      for (var k = (bounds.min / interval).ceil(); k * interval <= bounds.max; k++) k * interval,
      bounds.max,
    };
    return [for (final t in ticks) chartAxisLabel(t, bounds, interval, currency)];
  }

  test('a narrow negative net worth reads in a finer unit, every label different', () {
    expect(axis(-510000, -490000), ['-₹512K', '-₹510K', '-₹504K', '-₹498K', '-₹492K', '-₹488K']);
    expect(axis(-12100000, -11900000), ['-₹121.2L', '-₹120.6L', '-₹120.0L', '-₹119.4L', '-₹118.8L']);
    expect(axis(-5100, -4900), ['-₹5120', '-₹5100', '-₹5040', '-₹4980', '-₹4920', '-₹4880']);
    expect(axis(-5100000, -4900000, 'USD'),
        ['-\$5120K', '-\$5100K', '-\$5040K', '-\$4980K', '-\$4920K', '-\$4880K']);
  });

  test('an end of the axis is left out when it would print over the label of a gridline', () {
    const bars = (min: 0.0, max: 115.0); // gridlines at 0, 25, 50, 75, 100
    expect([0.0, 100.0, 115.0].map((v) => axisEndIsCrowded(v, bars, 25)), [false, false, true]);
    const dips = (min: -5.0, max: 100.0);
    expect([-5.0, 0.0, 100.0].map((v) => axisEndIsCrowded(v, dips, 25)), [true, false, false]);
  });

  test('labels that already differ keep the compact form', () {
    expect(axis(490000, 510000), ['₹0', '₹1.3L', '₹2.6L', '₹3.8L', '₹5.1L']);
    expect(axis(-9000, -3000), ['-₹9.6K', '-₹9K', '-₹7.2K', '-₹5.4K', '-₹3.6K', '-₹2.4K']);
  });
}
