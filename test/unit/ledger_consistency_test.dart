import 'package:csv/csv.dart';
import 'package:excel/excel.dart' show CellValue, DoubleCellValue, TextCellValue;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' hide Transaction;
import 'package:money_manager/core/agent/execution_plan.dart';
import 'package:money_manager/core/agent/financial_brain.dart';
import 'package:money_manager/core/agent/metrics_engine.dart';
import 'package:money_manager/core/agent/retriever.dart';
import 'package:money_manager/core/analytics/advanced_analytics_queries.dart';
import 'package:money_manager/core/analytics/ai_analyst.dart';
import 'package:money_manager/core/analytics/analyzers/budget_analyzer.dart';
import 'package:money_manager/core/analytics/analyzers/expense_analyzer.dart';
import 'package:money_manager/core/analytics/analyzers/income_analyzer.dart';
import 'package:money_manager/core/analytics/capability.dart';
import 'package:money_manager/core/analytics/financial_snapshot.dart';
import 'package:money_manager/core/analytics/monthly_report_generator.dart';
import 'package:money_manager/core/database/daos/budget_dao.dart';
import 'package:money_manager/core/database/daos/transaction_dao.dart';
import 'package:money_manager/core/finance/ledger_csv.dart';
import 'package:money_manager/core/finance/period_totals.dart';
import 'package:money_manager/core/utils/excel_export_helper.dart';
import 'package:money_manager/core/utils/pdf_report_helper.dart';
import 'package:money_manager/models/transaction.dart';
import 'package:money_manager/pages/analytics/trend_analytics_page.dart';
import 'package:money_manager/providers/accounts_provider.dart';
import 'package:money_manager/providers/analytics_provider.dart';
import 'package:money_manager/providers/budgets_provider.dart';
import 'package:money_manager/providers/categories_provider.dart';
import 'package:money_manager/providers/debts_provider.dart';
import 'package:money_manager/providers/savings_goals_provider.dart';
import 'package:money_manager/providers/transactions_provider.dart';

import 'real_ledger_support.dart';

/// Audit v2 No. 6, 7, 8, 36, 54, 58, 60: one fixture, every screen, export and
/// report must show the same period totals to the paise. Disposable INR data.
///
/// Current month (paise), worked out by hand from the rows in [seedCurrentMonth]:
///   income    salary                                                     = 10,000,000
///   spending  123,456 + split parent 90,000 + card purchase 250,050
///             + older goal row with no entry kind 12,000 + recurring 59,900
///             + 3,333 + person 25,000 + excluded from budget 40,000     =    603,739
///   Left out: the card payment and the transfer (internal), the goal contribution
///   (1,500.00) and goal withdrawal (500.00) tagged with an entry kind,
///   the split parts (the parent carries the total), and rows dated outside the month.
///   The CSV is a balance ledger, so it still lists the two tagged goal moves.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Database db;
  late ProviderContainer container;
  late int food, shopping, other, salary, entertainment, cardPay, person;
  late int bank, card, savings;
  final now = DateTime.now();
  final dao = TransactionDao();

  late RealLedger ledger;

  // The categories every install starts with (onCreate seeds them; ids differ between installs).
  Future<int> seeded(String name) async => (await db.query('category',
          where: 'name = ?', whereArgs: [name], orderBy: 'is_system DESC, id', limit: 1))
      .first['id']! as int;

  Future<int> category(String name, String type) => db.insert('category', {
        'name': name, 'icon': 'x', 'color': '000000', 'type': type, 'is_default': 0,
      });

  Future<int> account(String name, String type, int minor) => db.insert('account', {
        'name': name, 'type': type, 'balance': minor / 100, 'balance_minor': minor,
        'initial_balance': minor / 100, 'initial_balance_minor': minor,
        'icon': 'x', 'color': '000000', 'created_at': now.toIso8601String(),
      });

  // The shipped schema, constraints, seeded categories and start-up repairs (audit v2 No. 76).
  setUp(() async {
    ledger = await RealLedger.open();
    db = ledger.db;
    food = await seeded('Food');
    shopping = await category('Shopping', 'expense');
    other = await seeded('Other');
    salary = await seeded('Salary');
    entertainment = await seeded('Entertainment');
    cardPay = await seeded('Credit Card Payment'); // protected (is_system) on every install
    person = await category('Asha', 'person');
    bank = await account('UAT Bank', 'Bank', 100000000); // 10,00,000.00
    card = await account('UAT Card', 'Credit Card', 0);
    savings = await account('UAT Savings', 'Savings', 0);
    container = ProviderContainer();
  });

  tearDown(() async {
    container.dispose();
    await Future<void>.delayed(const Duration(milliseconds: 400));
    await ledger.dispose();
  });

  Transaction tx(double amount, DateTime date,
          {int? cat,
          String type = 'expense',
          int? account,
          int? to,
          String? note,
          String? kind,
          bool budget = true,
          String recurrence = 'none'}) =>
      Transaction(
        accountId: account ?? bank, categoryId: cat ?? food, title: 'UAT row', amount: amount,
        type: type, date: date, note: note, transferToAccountId: to, isBudgetIncluded: budget,
        entryKind: kind, recurrence: recurrence, isPrivate: false, createdAt: now,
      );

  Future<void> seedCurrentMonth() async {
    DateTime d(int day) => DateTime(now.year, now.month, day);
    final last = DateTime(now.year, now.month + 1, 0);
    await dao.insertTransaction(tx(100000, d(1), cat: salary, type: 'income'));
    await dao.insertTransaction(tx(1234.56, last)); // last day of the month
    await dao.insertTransaction(tx(900, d(2), cat: shopping), splits: [
      {'categoryId': food, 'amount': 400.0},
      {'categoryId': other, 'amount': 500.0},
    ]);
    await dao.insertTransaction(tx(2500.50, d(3), account: card)); // card purchase
    await dao.insertTransaction(tx(2500.50, d(3), cat: cardPay, to: card)); // card payment
    await dao.insertTransaction(tx(3000, d(3), cat: other, type: 'transfer', to: savings));
    // Goal moves are internal only when tagged with an entry kind (as the app saves them now).
    await dao.insertTransaction(tx(1500, d(4), cat: other, kind: 'goal_contribution',
        note: 'Contribution to savings goal "Trip".'));
    await dao.insertTransaction(tx(500, d(4), cat: other, type: 'income', kind: 'goal_withdrawal',
        note: 'Withdrawal from savings goal "Trip".'));
    // An older goal row with only the note and no entry kind stays counted as spending.
    await dao.insertTransaction(
        tx(120, d(4), cat: other, note: 'Contribution to savings goal "Old".'));
    await dao.insertTransaction(tx(599, d(4), cat: entertainment, recurrence: 'monthly'));
    await dao.insertTransaction(tx(33.33, d(1))); // first day of the month
    await dao.insertTransaction(tx(250, d(5), cat: person));
    await dao.insertTransaction(tx(400, d(5), budget: false)); // excluded from budgets only
    // Outside the month: the day before, the first day of the next month, and a future row.
    await dao.insertTransaction(tx(11.11, DateTime(now.year, now.month, 0)));
    await dao.insertTransaction(tx(22.22, DateTime(now.year, now.month + 1, 1)));
    await dao.insertTransaction(tx(77.77, DateTime(now.year, now.month + 1, 15)));
  }

  Future<List<Transaction>> allRows() async =>
      [for (final m in await db.query('transaction_log')) Transaction.fromMap(m)];

  int paise(Object? text) => (double.parse(text.toString()) * 100).round();

  /// The surfaces that read the database or a list of rows directly. Every one
  /// must give the same income and spending for the month [first]..[last].
  Future<void> reconcile(DateTime first, DateTime last,
      {required int income,
      required int expense,
      required int personMinor,
      int goalIn = 0,
      int goalOut = 0}) async {
    final all = await allRows();
    final ym = '${first.year}-${first.month.toString().padLeft(2, '0')}';
    final inMonth = [
      for (final t in all)
        if (!t.date.isBefore(first) && !t.date.isAfter(last)) t
    ];
    final categories = {for (final c in await db.query('category')) c['id'] as int: c['name'] as String};
    final accounts = {for (final a in await db.query('account')) a['id'] as int: a['name'] as String};

    // Account Comparison, calendar, card usage: shared period totals.
    final period = PeriodTotals.of(all, from: first, to: last);
    expect(period.incomeMinor, income, reason: 'PeriodTotals income');
    expect(period.expenseMinor, expense, reason: 'PeriodTotals spending');

    // Advanced Analytics (More): year on year, category spending and timeline.
    // The whole month, as the other surfaces count it: "today" is the day after it.
    final yoy = await AdvancedAnalyticsQueries.yearOnYear(db, first.year, first.month,
        today: last.add(const Duration(days: 1)));
    expect(yoy.last['income_minor'], income, reason: 'year on year income');
    expect(yoy.last['expense_minor'], expense, reason: 'year on year spending');
    final byCategory = await AdvancedAnalyticsQueries.categorySpending(db, ym);
    expect(byCategory.fold<int>(0, (s, r) => s + (r['total_minor'] as num).toInt()),
        expense - personMinor, reason: 'category spending (people are not categories)');
    final timeline = await AdvancedAnalyticsQueries.categoryTimeline(db, last);
    expect(
        timeline
            .where((r) => r['month'] == ym)
            .fold<int>(0, (s, r) => s + (r['total_minor'] as num).toInt()),
        expense - personMinor, reason: 'category timeline');

    // Assistant: retriever plus metrics engine.
    final plan = ExecutionPlan(
      intent: 'search', responseType: 'financial_review', requiredTools: const ['transaction'],
      requiredStrategies: const [], needsForecast: false, needsDecision: false,
      needsCoaching: false, confidence: 1, targetMonth: first.month, targetYear: first.year,
    );
    final answer = await AgentOrchestrator(engines: [MetricsEngine()])
        .orchestrate(FinancialContext.initial('UAT', plan, await DatabaseRetriever.retrieve(plan)));
    expect(((answer.metrics['totalIncome'] as num) * 100).round(), income, reason: 'assistant income');
    expect(((answer.metrics['totalExpense'] as num) * 100).round(), expense, reason: 'assistant spending');

    // Monthly report.
    final report = await MonthlyReportGenerator.generateReportForMonth(ym, all, 'INR');
    expect((report.totalIncome * 100).round(), income, reason: 'report income');
    expect((report.totalExpense * 100).round(), expense, reason: 'report spending');

    // PDF summary inputs.
    final summary = PdfReportHelper.summarize(inMonth, categories);
    expect(summary.incomeMinor, income, reason: 'PDF income');
    expect(summary.expenseMinor, expense, reason: 'PDF spending');
    expect(summary.categoryMinor.values.fold<int>(0, (a, b) => a + b), expense,
        reason: 'PDF categories add up to spending');

    // Excel: the rows marked as income or spending add up to the same totals; parts are not rows.
    final sheet = ExcelExportHelper.transactionRows(inMonth, categories, accounts);
    String text(CellValue c) => (c as TextCellValue).value.text ?? '';
    var excelIncome = 0, excelExpense = 0;
    for (final row in sheet) {
      if (text(row.last) != 'Yes') continue;
      final minor = ((row[2] as DoubleCellValue).value * 100).round();
      if (text(row[3]) == 'income') excelIncome += minor;
      if (text(row[3]) == 'expense') excelExpense += minor;
    }
    expect(excelIncome, income, reason: 'Excel income');
    expect(excelExpense, expense, reason: 'Excel spending');
    expect(sheet.length, inMonth.where((t) => t.parentId == null).length, reason: 'Excel has no split parts');

    // CSV: income rows, and expense rows that have no destination account.
    final rows = const CsvToListConverter(shouldParseNumbers: false)
        .convert(await LedgerCsv.build(db, from: first, to: last));
    final head = rows.indexWhere((r) => r.isNotEmpty && r.first == 'Date');
    var csvIncome = 0, csvExpense = 0;
    for (final r in rows.sublist(head + 1)) {
      if (r[3] == 'income') csvIncome += paise(r[2]);
      if (r[3] == 'expense' && r[10].toString().isEmpty) csvExpense += paise(r[2]).abs();
    }
    expect(csvIncome, income + goalIn, reason: 'CSV income (lists goal withdrawals)');
    expect(csvExpense, expense + goalOut, reason: 'CSV spending (lists goal contributions)');
    expect(rows.length - head - 1, sheet.length, reason: 'CSV and Excel list the same entries');
  }

  Future<void> loadAll() async {
    await container.read(accountsProvider.notifier).loadAccounts();
    await container.read(categoriesProvider.notifier).loadCategories();
    await container.read(transactionsProvider.notifier).loadTransactions();
    await container.read(debtsProvider.notifier).loadDebts();
    await container.read(savingsGoalsProvider.notifier).loadGoals();
  }

  Future<void> eventually(bool Function() check, String what) async {
    for (var i = 0; i < 100 && !check(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 30));
    }
    expect(check(), isTrue, reason: what);
  }

  group('this month', () {
    final first = DateTime(now.year, now.month, 1);
    final last = DateTime(now.year, now.month + 1, 0);
    final ym = '${now.year}-${now.month.toString().padLeft(2, '0')}';
    const income = 10000000, expense = 603739;

    test('database and export surfaces agree on income and spending', () async {
      await seedCurrentMonth();
      await reconcile(first, last,
          income: income, expense: expense, personMinor: 25000, goalIn: 50000, goalOut: 150000);
    });

    test('dashboard, trend analytics, Account Comparison, Money Map and budgets agree', () async {
      await seedCurrentMonth();
      await loadAll();

      // Dashboard summary.
      await container.read(analyticsProvider.notifier).loadHealthScore();
      final dashboard = container.read(analyticsProvider);
      expect((dashboard.monthlyIncome * 100).round(), income, reason: 'dashboard income');
      expect((dashboard.monthlyExpenses * 100).round(), expense, reason: 'dashboard spending');

      // Trend analytics.
      container.listen(derivedAnalyticsProvider, (_, __) {});
      final trend = container.read(derivedAnalyticsProvider);
      expect((trend.monthlyIncome * 100).round(), income, reason: 'trend income');
      expect((trend.monthlyExpense * 100).round(), expense, reason: 'trend spending');
      final byCategory = {
        for (final e in trend.currentCategorySpends.entries) e.key: (e.value * 100).round()
      };
      expect(byCategory[food], 456839);
      expect(byCategory[other], 62000, reason: 'split part 50,000 + the untagged older goal row');
      expect(byCategory[entertainment], 59900);
      expect(byCategory.containsKey(person), isFalse);
      expect(byCategory.values.fold<int>(0, (a, b) => a + b), expense - 25000);

      // Account Comparison: per account, and the accounts add up to the dashboard.
      final rows = container.read(transactionsProvider).transactions;
      PeriodTotals forAccount(int id) => PeriodTotals.ofMonth(rows, now, accountIds: {id});
      expect(forAccount(bank).expenseMinor, 353689);
      expect(forAccount(card).expenseMinor, 250050);
      expect(forAccount(savings).expenseMinor, 0);
      expect(forAccount(bank).incomeMinor, income);
      expect(forAccount(bank).expenseMinor + forAccount(card).expenseMinor + forAccount(savings).expenseMinor, expense);

      // Money Map.
      final context = OrchestratorContext(FinancialSnapshot(
        transactions: await allRows(),
        categories: container.read(categoriesProvider).categories,
        budgets: const [], goals: const [], debts: const [], accounts: const [],
        selectedMonth: ym, selectedDate: now,
      ));
      final spend = await ExpenseAnalyzer().execute(context);
      final earned = await IncomeAnalyzer().execute(context);
      expect((spend.totalExpense * 100).round(), expense, reason: 'Money Map spending');
      expect((earned.totalIncome * 100).round(), income, reason: 'Money Map income');
      expect(spend.spendByFlowGroup.values.fold<int>(0, (a, b) => a + (b * 100).round()), expense);
      expect(spend.spendByCategory.values.fold<int>(0, (a, b) => a + (b * 100).round()), expense);
      expect(spend.spendByFlowGroup['Debt'], 0, reason: 'a card payment is not debt spending');
      expect(spend.spendByFlowGroup['Transfers'], 0);

      // Budgets: the entry marked "do not count" and the card payment stay out.
      await BudgetDao.upsert(db, categoryId: food, month: ym, limitMinor: 500000, groupName: null);
      await container.read(budgetsProvider.notifier).loadBudgetsForCurrentMonth();
      await eventually(() => !container.read(budgetsProvider).isLoading, 'budgets loaded');
      expect((container.read(budgetsProvider).categorySpendings[food]! * 100).round(), 416839);
      expect(budgetSpentMinor(await allRows(), food, ym), 416839);

      // Assistant budget answer.
      final plan = ExecutionPlan(
        intent: 'budget', responseType: 'budget_status', requiredTools: const ['budget'],
        requiredStrategies: const [], needsForecast: false, needsDecision: false,
        needsCoaching: false, confidence: 1, targetMonth: now.month, targetYear: now.year,
      );
      final data = await DatabaseRetriever.retrieve(plan);
      final foodBudget = data.budgets.firstWhere((b) => b['name'] == 'Food');
      expect(((foodBudget['spent'] as num) * 100).round(), 416839, reason: 'assistant budget');
    });

    test('C7 the parts of an older split card bill stay out of the dashboard pie', () async {
      // Saved before the form refused to split a card payment: 6,000.00 to the card, in two parts.
      final day = DateTime(now.year, now.month, 1).toIso8601String();
      Future<int> row(int minor, int cat, {int? parent, int? to}) => db.insert('transaction_log', {
            'account_id': bank, 'category_id': cat, 'title': 'UAT_Card bill', 'amount': minor / 100,
            'amount_minor': minor, 'type': 'expense', 'date': day, 'parent_id': parent,
            'transfer_to_account_id': to, 'recurrence': 'none', 'is_private': 0, 'created_at': day,
          });
      final bill = await row(600000, other, to: card);
      await row(200000, food, parent: bill);
      await row(400000, other, parent: bill);
      await row(100000, food);
      await loadAll();
      await container.read(analyticsProvider.notifier).loadHealthScore();
      final pie = container.read(analyticsProvider).categoryData;
      expect({for (final c in pie) c.categoryName: c.amount}, {'Food': 1000.0});
    });

    test('AN-07 Trend Analytics is given the budget compliance the health score used', () async {
      final ym = '${now.year}-${now.month.toString().padLeft(2, '0')}';
      final rent = await category('UAT_Rent', 'expense');
      final day = DateTime(now.year, now.month, 1).toIso8601String();
      Future<void> spend(int minor, int cat) => db.insert('transaction_log', {
            'account_id': bank, 'category_id': cat, 'title': 'UAT_Spend', 'amount': minor / 100,
            'amount_minor': minor, 'type': 'expense', 'date': day, 'recurrence': 'none', 'is_private': 0,
            'created_at': day,
          });
      // Food 11,000 of 10,000 and rent 30,000 of 30,000: 1,000 over 40,000 is 97.5%, not one budget in two.
      await BudgetDao.upsert(db, categoryId: food, month: ym, limitMinor: 1000000, groupName: null);
      await BudgetDao.upsert(db, categoryId: rent, month: ym, limitMinor: 3000000, groupName: null);
      await spend(1100000, food);
      await spend(3000000, rent);
      await loadAll();
      await container.read(analyticsProvider.notifier).loadHealthScore();
      expect(container.read(analyticsProvider).budgetCompliance, closeTo(97.5, 1e-9));
    });

    test('the previous and next month rows are not in this month', () async {
      await seedCurrentMonth();
      final all = await allRows();
      final before = DateTime(now.year, now.month, 0);
      final after = DateTime(now.year, now.month + 1, 1);
      expect(PeriodTotals.of(all, from: before, to: before).expenseMinor, 1111);
      expect(PeriodTotals.of(all, from: after, to: after).expenseMinor, 2222);
      final previous = '${before.year}-${before.month.toString().padLeft(2, '0')}';
      final names = await AdvancedAnalyticsQueries.categorySpending(db, previous);
      expect(names.single['total_minor'], 1111);
    });
  });

  group('2027 month boundaries (31-day January, 28-day February)', () {
    final jan31 = DateTime(2027, 1, 31), feb1 = DateTime(2027, 2, 1), feb28 = DateTime(2027, 2, 28);

    Future<void> seed2027() async {
      await dao.insertTransaction(tx(100, jan31));
      await dao.insertTransaction(tx(200, feb1));
      await dao.insertTransaction(tx(300, feb28));
      await dao.insertTransaction(tx(1000, feb28, cat: salary, type: 'income'));
      await dao.insertTransaction(tx(600, feb28, cat: shopping), splits: [
        {'categoryId': food, 'amount': 250.0},
        {'categoryId': other, 'amount': 350.0},
      ]);
      await dao.insertTransaction(tx(150, DateTime(2027, 2, 15), cat: cardPay, to: card));
      await dao.insertTransaction(tx(400, DateTime(2027, 3, 1)));
    }

    test('February: the 1st and the 28th are in, the 31st of January and 1 March are out', () async {
      await seed2027();
      await reconcile(feb1, feb28, income: 100000, expense: 110000, personMinor: 0);
    });

    test('Compare sets a running month against the same days of the month before', () async {
      await seed2027();
      int total(List<Map<String, dynamic>> rows) => rows.fold<int>(0, (s, r) => s + (r['total_minor'] as num).toInt());
      // On 27 February: 1-27 February (the 28th not yet) against 1-27 January (the 31st left out).
      final feb = await AdvancedAnalyticsQueries.periodComparison(db, '2027-02', '2027-01', today: DateTime(2027, 2, 27));
      expect(total(feb['period1']!), 20000);
      expect(feb['period2'], isEmpty);
      // On 31 March, February is whole: it has no day after the 28th.
      final mar = await AdvancedAnalyticsQueries.periodComparison(db, '2027-03', '2027-02', today: DateTime(2027, 3, 31));
      expect((total(mar['period1']!), total(mar['period2']!)), (40000, 110000));
    });

    test('the neighbouring months and an inclusive end day', () async {
      await seed2027();
      final all = await allRows();
      expect(PeriodTotals.of(all, from: DateTime(2027, 1, 1), to: jan31).expenseMinor, 10000);
      expect(PeriodTotals.of(all, from: DateTime(2027, 3, 1), to: DateTime(2027, 3, 31)).expenseMinor, 40000);
      // A range that ends on the 27th leaves out everything on the 28th.
      final short = PeriodTotals.of(all, from: feb1, to: DateTime(2027, 2, 27));
      expect((short.incomeMinor, short.expenseMinor), (0, 20000));
      final timeline = await AdvancedAnalyticsQueries.categoryTimeline(db, DateTime(2027, 3, 15));
      int monthTotal(String m) => timeline
          .where((r) => r['month'] == m)
          .fold<int>(0, (s, r) => s + (r['total_minor'] as num).toInt());
      expect([monthTotal('2027-01'), monthTotal('2027-02'), monthTotal('2027-03')],
          [10000, 110000, 40000]);
      // Neither month is running on 15 March, so both are whole.
      final pair =
          await AdvancedAnalyticsQueries.periodComparison(db, '2027-01', '2027-02', today: DateTime(2027, 3, 15));
      expect(pair['period1']!.single['total_minor'], 10000);
      expect(pair['period2']!.fold<int>(0, (s, r) => s + (r['total_minor'] as num).toInt()), 110000);
    });
  });

  test('a month with spending and no income is a deficit, not a low savings rate', () async {
    await dao.insertTransaction(tx(500, DateTime(2027, 4, 10)));
    final report = await MonthlyReportGenerator.generateReportForMonth('2027-04', await allRows(), 'INR');
    expect(report.totalIncome, 0);
    expect((report.totalExpense * 100).round(), 50000);
    expect(report.suggestions.any((s) => s.contains('CRITICAL DEFICIT')), isTrue);
    expect(report.suggestions.any((s) => s.contains('LOW SAVINGS')), isFalse);
  });

  group('rows that are not spending', () {
    // Twelve Wednesdays of INR 100 with one INR 9,000 today: a real spike.
    List<Transaction> weekly(int idStart, int category, {int? to}) => [
          for (var k = 0; k < 12; k++)
            Transaction(
              id: idStart + k, accountId: 1, categoryId: category, title: 'UAT row',
              amount: k == 0 ? 9000 : 100, type: 'expense',
              date: DateTime(now.year, now.month, now.day - 7 * k),
              transferToAccountId: to, isPrivate: false, createdAt: now,
            ),
        ];

    test('a card payment is not flagged as a spike, an ordinary purchase is', () {
      final rows = [...weekly(1, 10), ...weekly(101, 20, to: 2)];
      final flagged = AiAnalyst.detectAnomalies(rows, {10: 'Food', 20: 'Credit Card Payment'}, 'INR');
      expect(flagged.map((a) => a.transactionId), [1]);
      expect(flagged.single.amount, 9000);
    });

    test('the calendar day total counts a split once and leaves out a card payment', () {
      final day = DateTime(2027, 2, 28);
      Transaction row(int id, double amount, {int? parent, int? to, int cat = 1}) => Transaction(
            id: id, accountId: 1, categoryId: cat, title: 'UAT row', amount: amount,
            type: 'expense', date: day, parentId: parent, transferToAccountId: to,
            isPrivate: false, createdAt: now,
          );
      final totals = PeriodTotals.byDay([
        row(1, 600), row(2, 250, parent: 1), row(3, 350, parent: 1, cat: 2), row(4, 150, to: 9),
      ]);
      expect(totals['2027-02-28']!.expenseMinor, 60000);
    });
  });
}
