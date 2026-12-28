import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/pages/analytics/analytics_advanced_page.dart';

/// MISS-5: Advanced Analytics Compare adds up categories that share a name (an archived 'Food'
/// and a new one) instead of keeping only one. Disposable INR data in paise.
void main() {
  test('an archived Food and a new Food show Rs 5,500 together', () {
    final merged = mergeCompareRows(
      [
        {'name': 'UAT_Food', 'color': '000000', 'total_minor': 400000},
        {'name': 'UAT_Rent', 'color': '000000', 'total_minor': 2500000},
        {'name': 'UAT_Food', 'color': '000000', 'total_minor': 150000},
      ],
      [
        {'name': 'UAT_Food', 'color': '000000', 'total_minor': 300000},
        {'name': 'UAT_Food', 'color': '000000', 'total_minor': 100000},
        {'name': 'UAT_Travel', 'color': '000000', 'total_minor': 600000},
      ],
    );
    expect(merged['UAT_Food'], {'current': 5500.0, 'previous': 4000.0});
    expect(merged['UAT_Rent'], {'current': 25000.0, 'previous': 0.0});
    expect(merged['UAT_Travel'], {'current': 0.0, 'previous': 6000.0});
  });

  test('a year on year card names the days it counts while the month is running', () {
    final now = DateTime(2026, 12, 25);
    expect(yoyCardTitle(12, '2025', now), '1-25 Dec 2025');
    expect(yoyCardTitle(11, '2025', now), 'Nov 2025');
  });
}
