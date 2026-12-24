import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/core/services/blueprint_pdf_service.dart';
import 'package:money_manager/pages/more/budget_blueprint_page.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Budgeting Blueprint checks on invented INR figures (major units).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  String money(double v) => 'Rs ${v.toStringAsFixed(0)}';

  BlueprintFigures figures({required double fixed, required double goal}) => BlueprintFigures(
        strategy: 'UAT_50/30/20 Rule', income: 50000, fixedExpenses: fixed, savingsGoal: goal,
        targetNeeds: 25000, targetWants: 15000, targetSavings: 10000,
        actualNeedsAvg: 0, actualWantsAvg: 0,
      );

  group('BP-3 fixed costs and savings goal against the plan shares', () {
    test('fixed costs above the Needs share and a goal above the Savings share are both named', () {
      final warnings = figures(fixed: 40000, goal: 15000).shareWarnings(money);
      expect(warnings, hasLength(2));
      expect(warnings[0], contains("Your fixed costs (Rs 40000) are above this plan's Needs share (Rs 25000)"));
      expect(warnings[1], "Your savings goal (Rs 15000) is above this plan's Savings share (Rs 10000).");
    });

    test('figures within the shares give no warning', () {
      expect(figures(fixed: 25000, goal: 10000).shareWarnings(money), isEmpty);
    });
  });

  test('BP-4 the PDF can format amounts in the app currency style', () async {
    final bytes = await BlueprintPdfService.build(figures(fixed: 40000, goal: 15000), 'Rs', currencyCode: 'INR');
    expect(latin1.decode(bytes.sublist(0, 5)), '%PDF-');
  });

  test('VER-3 spending in Uncategorized and archived categories still counts', () {
    const rent = 1, food = 2, uncategorized = 3, archivedSwiggy = 4;
    final averages = {rent: 20000.0, food: 6000.0, uncategorized: 5000.0, archivedSwiggy: 3000.0};
    expect(blueprintUnlistedAverage(averages, [rent, food]), 8000.0);
    expect(blueprintUnlistedAverage(averages, averages.keys), 0.0);
  });

  test('BP-2 a category moved to Savings is found with its limit for this month only', () async {
    sqfliteFfiInit();
    final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    addTearDown(db.close);
    await db.execute('''CREATE TABLE budget (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        category_id INTEGER NOT NULL,
        month TEXT NOT NULL,
        limit_amount REAL NOT NULL,
        limit_amount_minor INTEGER NOT NULL DEFAULT 0,
        recurrence TEXT NOT NULL DEFAULT 'monthly',
        group_name TEXT)''');
    Future<void> budget(int category, String month, int minor, [String? group = 'Wants']) =>
        db.insert('budget', {
          'category_id': category, 'month': month, 'limit_amount': minor / 100,
          'limit_amount_minor': minor, 'group_name': group,
        });
    const sip = 1, food = 2, gold = 3, mutualFund = 4, ppf = 5;
    await budget(sip, '2026-11', 500000);
    await budget(food, '2026-11', 800000);
    await budget(sip, '2026-10', 400000);
    await budget(mutualFund, '2026-11', 300000, 'Investments');
    await budget(ppf, '2026-11', 200000, null);
    expect(await blueprintStoredLimits(db, '2026-11', [sip, gold, mutualFund, ppf]),
        {sip: 500000, ppf: 200000},
        reason: 'an Investments budget keeps its own group');
    expect(await blueprintStoredLimits(db, '2026-11', const []), isEmpty);
  });
}
