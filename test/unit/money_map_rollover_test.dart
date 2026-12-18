import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/core/database/database.dart';
import 'package:money_manager/providers/budgets_provider.dart';
import 'package:money_manager/providers/day_rollover.dart';
import 'package:money_manager/providers/money_intelligence_provider.dart';
import 'package:money_manager/providers/monthly_budget_summary_provider.dart';
import 'package:money_manager/providers/planning_state_provider.dart';
import 'package:money_manager/providers/transactions_provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Audit v2 No. 12: the day rolling over into a new month moves the plan, the
/// Money Map and the budgets together. Real providers on a real database file,
/// with the clock held by the test.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late int food;
  var clock = DateTime(2026, 3, 31, 21);

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    clock = DateTime(2026, 3, 31, 21);
    dir = await Directory.systemTemp.createTemp('rollover_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => dir.path,
    );
    final db = await AppDatabase.instance.database;
    food = await db.insert('category',
        {'name': 'UAT_Food', 'icon': 'x', 'color': '000000', 'type': 'expense'});
  });

  tearDown(() async {
    await Future<void>.delayed(const Duration(milliseconds: 150));
    await AppDatabase.instance.close();
    await dir.delete(recursive: true);
  });

  Future<void> eventually(bool Function() check, String what) async {
    for (var i = 0; i < 150 && !check(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 30));
    }
    expect(check(), isTrue, reason: what);
  }

  late ProviderContainer container;
  late DayRollover rollover;

  Future<void> open() async {
    container = ProviderContainer(
        overrides: [budgetsClockProvider.overrideWithValue(() => clock)]);
    addTearDown(container.dispose);
    final provider = Provider<DayRollover>((ref) => DayRollover(ref, clock: () => clock));
    rollover = container.read(provider);
    container.read(transactionsProvider);
    container.read(moneyIntelligenceProvider);
    await eventually(() => !container.read(transactionsProvider).isLoading, 'ledger loaded');
    await eventually(() {
      final budgets = container.read(budgetsProvider);
      final plan = container.read(planningStateProvider);
      return budgets.hasData && !budgets.isLoading && !plan.isLoading;
    }, 'Money Map loaded');
  }

  String budgetMonth() => container.read(budgetsProvider).selectedMonth;
  String planMonth() => container.read(planningStateProvider).selectedMonth;
  String mapMonth() => container.read(moneyIntelligenceProvider).selectedMonth;

  test('opening the app in a new month moves plan, Money Map and budgets together', () async {
    await open();
    expect([budgetMonth(), planMonth(), mapMonth()], ['2026-03', '2026-03', '2026-03']);

    clock = DateTime(2026, 4, 1, 8);
    expect(await rollover.onResumed(), isTrue);
    await eventually(
        () => budgetMonth() == '2026-04' && planMonth() == '2026-04' && mapMonth() == '2026-04',
        'all three months move on');
    // The dashboard spins while the months differ; they no longer do.
    await eventually(() => !container.read(planningStateProvider).isLoading, 'plan loaded');
    expect(container.read(planningStateProvider).selectedMonth,
        container.read(budgetsProvider).selectedMonth);
  });

  test('a plan saved after the rollover belongs to the new month', () async {
    await open();
    clock = DateTime(2026, 4, 1, 8);
    await rollover.onResumed();
    await eventually(() => planMonth() == '2026-04' && !container.read(planningStateProvider).isLoading,
        'plan on April');

    final plan = container.read(planningStateProvider.notifier);
    plan.updateSalary(60000);
    plan.updateCategoryBudget('UAT_Food', 4500);
    expect(await plan.commitPlanToDatabase(), isTrue);

    final db = await AppDatabase.instance.database;
    expect((await db.query('planning_meta')).map((r) => r['month']), ['2026-04']);
    final budgets = await db.query('budget', where: 'category_id = ?', whereArgs: [food]);
    expect(budgets.map((r) => r['month']), ['2026-04']);
    expect(budgets.single['limit_amount_minor'], 450000);
  });

  test('a month the user chose on purpose stays for the plan and the Money Map too', () async {
    await open();
    container.read(selectMoneyMapMonthProvider)('2026-01');
    await eventually(
        () => budgetMonth() == '2026-01' && planMonth() == '2026-01' && mapMonth() == '2026-01',
        'January chosen');

    clock = DateTime(2026, 4, 2, 8);
    // Every move happens inside onResumed, so nothing is left to wait for.
    expect(await rollover.onResumed(), isTrue);
    expect([budgetMonth(), planMonth(), mapMonth()], ['2026-01', '2026-01', '2026-01']);
  });
}
