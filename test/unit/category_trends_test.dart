import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/providers/analytics_provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'real_ledger_support.dart';

/// Advanced Analytics > Trends on the shipped ledger: each category's monthly average covers
/// every finished month (AN-11), entries dated after today are not history (MISS-2), and the
/// month-end projection follows when the finished months spent (AN-06).
/// Disposable INR data; amounts in paise.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late RealLedger ledger;
  late Database db;
  late ProviderContainer container;
  late int bank, rent, travel, gifts;
  final now = DateTime.now();

  String day(int monthsBack, int d) =>
      DateTime(now.year, now.month - monthsBack, d).toIso8601String().substring(0, 10);

  Future<int> category(String name) => db.insert('category', {
        'name': name, 'icon': 'x', 'color': '000000', 'type': 'expense', 'is_default': 0,
      });

  setUp(() async {
    ledger = await RealLedger.open();
    db = ledger.db;
    bank = await ledger.account('UAT_Bank');
    rent = await category('UAT_Rent');
    travel = await category('UAT_Travel');
    gifts = await category('UAT_Gifts');
    container = ProviderContainer();
  });

  tearDown(() async {
    container.dispose();
    // Let notifier loads that are still in flight finish before the db closes.
    await Future<void>.delayed(const Duration(milliseconds: 100));
    await ledger.dispose();
  });

  /// Rows are written first, so every completed refresh reads the same ledger.
  Future<CategoryTrend Function(String)> trends() async {
    container.read(analyticsProvider.notifier).refreshAnalytics();
    for (var i = 0; i < 100 && !container.read(analyticsProvider).hasData; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 30));
    }
    final state = container.read(analyticsProvider);
    expect(state.hasData, isTrue, reason: 'analytics loaded');
    expect(state.errorMessage, isNull);
    return (String name) => state.categoryTrends.singleWhere((t) => t.categoryName == name);
  }

  test('AN-11 the monthly average counts every finished month, one without spending as zero', () async {
    await ledger.entry(bank, rent, 'expense', 2500000, date: day(3, 5)); // records start 3 months back
    await ledger.entry(bank, travel, 'expense', 600000, date: day(2, 5)); // 6,000 in one month only
    await ledger.entry(bank, rent, 'expense', 2500000, date: day(1, 5));
    await ledger.entry(bank, travel, 'expense', 100000, date: day(0, 1)); // 1,000 so far
    await ledger.entry(bank, gifts, 'expense', 200000, date: day(0, 1)); // a new category

    final trend = await trends();
    expect(trend('UAT_Travel').monthlyAverage, closeTo(2000, 1e-9), reason: '6,000 over three finished months');
    expect(trend('UAT_Travel').currentMonthSpend, closeTo(1000, 1e-9));
    expect(trend('UAT_Rent').monthlyAverage, closeTo(50000 / 3, 1e-9));
    expect(trend('UAT_Gifts').monthlyAverage, 0, reason: 'no history: shown as New, not +0.0%');
  });

  test('MISS-2 entries dated after today are not history; one dated today with a time still counts', () async {
    final tenDaysAgo = DateTime(now.year, now.month, now.day - 10).toIso8601String().substring(0, 10);
    await ledger.entry(bank, rent, 'expense', 2500000, date: tenDaysAgo); // 25,000
    await ledger.entry(bank, rent, 'expense', 2500000, date: day(-1, 1)); // next month's rent, logged early
    await ledger.entry(bank, travel, 'expense', 90000, date: now.toIso8601String()); // 900 today, with a time

    final trend = await trends();
    expect(trend('UAT_Rent').threeMonthRollingAverage, closeTo(25000 / 3, 1e-9));
    expect(trend('UAT_Travel').threeMonthRollingAverage, closeTo(900 / 3, 1e-9));
  });

  test('AN-06 rent paid on the 1st projects one rent for the month, not one a day', () async {
    for (var back = 0; back <= 3; back++) {
      await ledger.entry(bank, rent, 'expense', 2500000, date: day(back, 1));
    }
    final trend = await trends();
    expect(trend('UAT_Rent').monthlyAverage, closeTo(25000, 1e-9));
    expect(trend('UAT_Rent').projectedMonthEnd, closeTo(25000, 1e-9),
        reason: 'the finished months spent nothing more on rent after the 1st');
  });

  test('AN-06 without a finished month the projection is this month\'s pace', () async {
    await ledger.entry(bank, travel, 'expense', 300000, date: day(0, 1));
    final trend = await trends();
    final daysInMonth = DateTime(now.year, now.month + 1, 0).day;
    expect(trend('UAT_Travel').projectedMonthEnd, closeTo(3000 / now.day * daysInMonth, 1e-6));
  });

  test('FR-1 a bill already entered for later this month is projected once, not on top of the usual rest', () async {
    // Needs a later day this month that the finished months also have.
    if (now.day >= 28) return;
    await ledger.entry(bank, travel, 'expense', 500000, date: day(2, 28)); // 5,000 on the 28th
    await ledger.entry(bank, travel, 'expense', 500000, date: day(1, 28));
    await ledger.entry(bank, travel, 'expense', 500000, date: day(0, 28)); // this month's, entered ahead
    final trend = await trends();
    expect(trend('UAT_Travel').projectedMonthEnd, closeTo(5000, 1e-9));
  });
}
