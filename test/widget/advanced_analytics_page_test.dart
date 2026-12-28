import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/core/database/database.dart';
import 'package:money_manager/core/utils/currency_formatter.dart';
import 'package:money_manager/models/transaction.dart';
import 'package:money_manager/pages/analytics/analytics_advanced_page.dart';
import 'package:money_manager/providers/accounts_provider.dart';
import 'package:money_manager/providers/analytics_provider.dart';
import 'package:money_manager/providers/auth_provider.dart';
import 'package:money_manager/providers/categories_provider.dart';
import 'package:money_manager/providers/transactions_provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' hide Transaction;

import 'ledger_widget_support.dart';

/// Audit v2 No. 8 and 71: the More > Advanced Analytics screen shows rupees (not paise) from
/// the database, loads each tab once per ledger change, and shows an error with Retry.
/// Disposable INR data; the profile has no currency set, so figures are formatted as USD.
class _Analytics extends AnalyticsNotifier {
  _Analytics(super.ref) {
    state = AnalyticsState(
        monthlyData: [], categoryData: [], netWorthData: [], isLoading: false, hasData: true);
  }

  @override
  void refreshAnalytics() {}
}

class _Ledger extends TestTransactions {
  _Ledger(super.ref, super.rows);

  /// What a reload after an add, edit or delete would publish.
  void publish(List<Transaction> rows) =>
      state = TransactionsState(transactions: rows, projectedTransactions: rows);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  final now = DateTime.now();
  String day(DateTime d) => '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-01';
  final thisMonth = day(now);
  final lastMonth = day(DateTime(now.year, now.month - 1, 1));
  final lastYear = day(DateTime(now.year - 1, now.month, 1));
  String usd(double amount) => CurrencyFormatter.format(amount, 'USD');

  Future<Database> openEmpty() => databaseFactoryFfi.openDatabase(inMemoryDatabasePath);

  Future<void> seed(Database db) async {
    await db.execute('''CREATE TABLE category (
        id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL, icon TEXT NOT NULL,
        color TEXT NOT NULL, is_default INTEGER NOT NULL DEFAULT 0,
        type TEXT NOT NULL DEFAULT 'both', parent_id INTEGER, spending_limit REAL,
        spending_limit_minor INTEGER, dark_color TEXT,
        is_archived INTEGER NOT NULL DEFAULT 0, is_system INTEGER NOT NULL DEFAULT 0)''');
    await db.execute('''CREATE TABLE transaction_log (
        id INTEGER PRIMARY KEY AUTOINCREMENT, account_id INTEGER NOT NULL,
        category_id INTEGER NOT NULL, title TEXT NOT NULL, amount REAL NOT NULL,
        amount_minor INTEGER NOT NULL DEFAULT 0, type TEXT NOT NULL, date TEXT NOT NULL,
        note TEXT, recurrence TEXT NOT NULL DEFAULT 'none', recurrence_end_date TEXT,
        is_private INTEGER NOT NULL DEFAULT 0, tags TEXT NOT NULL DEFAULT '',
        parent_id INTEGER, transfer_to_account_id INTEGER, created_at TEXT NOT NULL,
        subcategory_id INTEGER, is_budget_included INTEGER NOT NULL DEFAULT 1,
        recurrence_template_id INTEGER, recurrence_scheduled_date TEXT,
        recurrence_resume_after TEXT, entry_kind TEXT, entry_owner_id INTEGER)''');
    for (final (id, name, type) in [(1, 'Rent', 'expense'), (2, 'Salary', 'income'), (3, 'Food', 'expense')]) {
      await db.insert('category',
          {'id': id, 'name': name, 'icon': 'x', 'color': '123456', 'type': type, 'is_default': 0});
    }
  }

  Future<void> add(Database db, int category, String type, double amount, String date) =>
      db.insert('transaction_log', {
        'account_id': 1, 'category_id': category, 'title': 'UAT row', 'amount': amount,
        'amount_minor': (amount * 100).round(), 'type': type, 'date': date,
        'created_at': '2027-01-01',
      });

  Future<void> seedRows(Database db) async {
    await add(db, 1, 'expense', 25300, thisMonth); // Rent this month
    await add(db, 1, 'expense', 1000, lastMonth); // Rent last month
    await add(db, 2, 'income', 50000, thisMonth);
    await add(db, 3, 'expense', 1234.56, lastYear);
  }

  /// A framework error (overflow, build exception) would only say "see exception logs above"; say what it was.
  void noFrameworkError(WidgetTester tester, String when) {
    final error = tester.takeException();
    if (error != null) fail('A framework error appeared when $when: ${error.toString().split('\n').take(3).join(' | ')}');
  }

  late _Ledger ledger;

  Future<void> show(WidgetTester tester) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [
        accountsProvider.overrideWith((_) => TestAccounts([testBank()])),
        categoriesProvider.overrideWith((ref) => TestCategories(ref, [testFood])),
        authProvider.overrideWith((_) => TestAuth()),
        transactionsProvider.overrideWith((ref) => ledger = _Ledger(ref, const [])),
        analyticsProvider.overrideWith((ref) => _Analytics(ref)),
      ],
      child: const MaterialApp(home: AnalyticsAdvancedPage()),
    ));
    await settle(tester);
    noFrameworkError(tester, 'opening the page');
  }


  Future<void> openTab(WidgetTester tester, String label) async {
    await tester.tap(find.text(label).last);
    await settle(tester);
    noFrameworkError(tester, 'opening the $label tab');
  }

  testWidgets('no Advanced Analytics tab offers an alert it cannot set (#21)', (tester) async {
    tester.view.physicalSize = const Size(1600, 3200);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final db = await tester.runAsync(openEmpty) as Database;
    addTearDown(() => tester.runAsync(db.close));
    await tester.runAsync(() async {
      await seed(db);
      await seedRows(db);
    });
    AppDatabase.setMockDatabase(db);
    await show(tester);

    for (final tab in ['Compare', 'YoY', 'Category Timeline']) {
      await openTab(tester, tab);
      expect(find.textContaining(RegExp('Set Alert|Alert Reminder')), findsNothing, reason: tab);
    }
  });

  testWidgets('Compare shows rupees, not paise', (tester) async {
    tester.view.physicalSize = const Size(1600, 3200);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final db = await tester.runAsync(openEmpty) as Database;
    addTearDown(() => tester.runAsync(db.close));
    await tester.runAsync(() async {
      await seed(db);
      await seedRows(db);
    });
    AppDatabase.setMockDatabase(db);
    await show(tester);

    await openTab(tester, 'Compare');
    expect(find.text(usd(25300)), findsOneWidget, reason: 'this month');
    expect(find.text(usd(2530000)), findsNothing, reason: 'paise must never show as currency');
    expect(find.text(usd(1000)), findsWidgets, reason: 'last month');
  });

  testWidgets('Year on year shows rupees for the same month of each year', (tester) async {
    tester.view.physicalSize = const Size(1600, 3200);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final db = await tester.runAsync(openEmpty) as Database;
    addTearDown(() => tester.runAsync(db.close));
    await tester.runAsync(() async {
      await seed(db);
      await seedRows(db);
    });
    AppDatabase.setMockDatabase(db);
    await show(tester);

    await openTab(tester, 'YoY');
    expect(find.text(usd(50000)), findsOneWidget, reason: 'income this year');
    expect(find.text(usd(25300)), findsOneWidget, reason: 'spending this year');
    expect(find.text(usd(24700)), findsOneWidget, reason: 'net this year');
    expect(find.text(usd(1234.56)), findsOneWidget, reason: 'spending a year ago');
    expect(find.text(usd(5000000)), findsNothing);
  });

  testWidgets('Category Timeline draws the months that have rows', (tester) async {
    tester.view.physicalSize = const Size(1600, 3200);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final db = await tester.runAsync(openEmpty) as Database;
    addTearDown(() => tester.runAsync(db.close));
    await tester.runAsync(() async {
      await seed(db);
      await seedRows(db);
    });
    AppDatabase.setMockDatabase(db);
    await show(tester);

    await openTab(tester, 'Category Timeline');
    expect(find.text('Rent'), findsWidgets, reason: 'two months of rent are drawn');
    expect(find.text('Food'), findsNothing, reason: 'last year is outside the six months');
  });

  testWidgets('a tab keeps its figures until the ledger changes', (tester) async {
    final db = await tester.runAsync(openEmpty) as Database;
    addTearDown(() => tester.runAsync(db.close));
    await tester.runAsync(() async {
      await seed(db);
      await seedRows(db);
    });
    AppDatabase.setMockDatabase(db);
    await show(tester);
    await openTab(tester, 'Compare');
    expect(find.text(usd(25300)), findsOneWidget);

    // The table changes behind the page's back, then the user leaves and returns to the tab.
    await tester.runAsync(() => add(db, 1, 'expense', 777, thisMonth));
    await openTab(tester, 'YoY');
    await openTab(tester, 'Compare');
    expect(find.text(usd(25300)), findsOneWidget, reason: 'not queried again on a tab switch');
    expect(find.text(usd(26077)), findsNothing);

    // The ledger publishes a change: every tab loads again.
    ledger.publish([testExpense(1, 'UAT row')]);
    await settle(tester);
    expect(find.text(usd(26077)), findsOneWidget, reason: 'queried again after a ledger change');
  });

  testWidgets('a failed query shows an error with Retry, then the figures', (tester) async {
    final db = await tester.runAsync(openEmpty) as Database;
    addTearDown(() => tester.runAsync(db.close));
    AppDatabase.setMockDatabase(db); // no tables yet: every query fails
    await show(tester);

    await openTab(tester, 'Compare');
    expect(find.text('Could not load the comparison.'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);

    await tester.runAsync(() async {
      await seed(db);
      await seedRows(db);
    });
    await tester.tap(find.text('Retry'));
    await settle(tester);
    expect(find.text(usd(25300)), findsOneWidget);
  });
}

/// Real database work finishes outside the fake clock, so give it real time, then draw.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump(const Duration(milliseconds: 100));
  }
}
