import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/core/database/category_rules.dart';
import 'package:money_manager/models/account.dart';
import 'package:money_manager/models/category.dart';
import 'package:money_manager/models/transaction.dart';
import 'package:money_manager/pages/transactions/quick_add_sheet.dart';
import 'package:money_manager/providers/accounts_provider.dart';
import 'package:money_manager/providers/categories_provider.dart';
import 'package:money_manager/providers/transactions_provider.dart';

import '../widget/ledger_widget_support.dart';

/// Keeps every field Quick add saves, and shows the new row as the real provider's reload would.
class _Saving extends TestTransactions {
  _Saving(super.ref, [super.rows = const []]);

  final saved = <Transaction>[];

  @override
  Future<int?> addTransactionAndReturnId({
    required int accountId,
    required int categoryId,
    required String title,
    required double amount,
    required String type,
    required DateTime date,
    String? note,
    required String recurrence,
    DateTime? recurrenceEndDate,
    required bool isPrivate,
    String tags = '',
    int? transferToAccountId,
    int? subcategoryId,
    bool isBudgetIncluded = true,
    List<Map<String, dynamic>>? splits,
  }) async {
    final tx = Transaction(
      id: 99,
      accountId: accountId,
      categoryId: categoryId,
      subcategoryId: subcategoryId,
      title: title,
      amount: amount,
      type: type,
      date: date,
      isPrivate: isPrivate,
      createdAt: DateTime(2026, 1, 1),
      transferToAccountId: transferToAccountId,
    );
    saved.add(tx);
    state = state.copyWith(transactions: [...state.transactions, tx]);
    return 99;
  }
}

/// Quick add on the phone, without a key: the questions it asks and the rows it saves. Disposable INR data.
void main() {
  Account account(int id, String name, [String type = 'Bank']) => Account(
      id: id, name: name, type: type, balance: 10000, icon: 'account_balance', color: '#1E88E5',
      isShared: false, createdAt: DateTime(2026, 1, 1));
  Category category(int id, String name, {int? parentId, bool isSystem = false, String type = 'expense'}) => Category(
      id: id, name: name, icon: 'category', color: '#757575', isDefault: false, type: type,
      parentId: parentId, isSystem: isSystem);
  final bank = account(1, 'UAT_HDFC');
  final cash = account(2, 'UAT_Cash');
  final card = account(3, 'UAT_Card', 'Credit Card');
  final categories = [
    category(1, 'Food'),
    category(2, 'Transport'),
    category(8, 'Snacks', parentId: 1),
    category(9, CategoryRules.cardPaymentName, isSystem: true),
    category(10, 'UAT_Interest', type: 'income'),
    category(11, 'UAT_Salary', type: 'income'),
  ];

  setUp(() => FlutterSecureStorage.setMockInitialValues({})); // no AI key saved

  Future<_Saving> open(WidgetTester tester, List<Account> accounts, {List<Transaction> history = const []}) async {
    tester.view.physicalSize = const Size(1200, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final container = ProviderContainer(overrides: [
      accountsProvider.overrideWith((_) => TestAccounts(accounts)),
      categoriesProvider.overrideWith((ref) => TestCategories(ref, categories)),
      transactionsProvider.overrideWith((ref) => _Saving(ref, history)),
    ]);
    addTearDown(container.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: Scaffold(body: QuickAddSheet())),
    ));
    await tester.pump();
    return container.read(transactionsProvider.notifier) as _Saving;
  }

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
  }

  Future<void> type(WidgetTester tester, String text) async {
    await tester.enterText(find.byType(TextField), text);
    await tester.tap(find.byTooltip('Add record'));
    await settle(tester);
  }

  Future<void> pick(WidgetTester tester, String label) async {
    await tester.tap(find.widgetWithText(ActionChip, label));
    await settle(tester);
  }

  testWidgets('a transfer to the usual account asks where it came from and keeps the typed target', (tester) async {
    final saving = await open(tester, [bank, cash]);
    await type(tester, 'transferred 5000 to UAT_HDFC');
    expect(find.textContaining('come from'), findsOneWidget);
    expect(find.widgetWithText(ActionChip, 'UAT_HDFC'), findsNothing);
    await pick(tester, 'UAT_Cash');
    final tx = saving.saved.single;
    expect((tx.type, tx.accountId, tx.transferToAccountId), ('transfer', 2, 1));
    expect(find.textContaining('moved from UAT_Cash to UAT_HDFC'), findsOneWidget);
  });

  testWidgets('"transferred 2000 to" a person can be saved as spending', (tester) async {
    final saving = await open(tester, [bank, cash]);
    await type(tester, 'transferred 2000 to UAT_Ravi');
    await pick(tester, 'Paid someone (spending)');
    expect(find.text('Which category is this?'), findsOneWidget);
    await pick(tester, 'Food');
    final tx = saving.saved.single;
    expect((tx.type, tx.amount, tx.categoryId, tx.transferToAccountId), ('expense', 2000.0, 1, null));
  });

  testWidgets('a subcategory is saved under its parent; Change category clears it; Credit Card Payment is never offered',
      (tester) async {
    final saving = await open(tester, [bank, cash]);
    await type(tester, 'spent 60 on snacks at station');
    final tx = saving.saved.single;
    expect((tx.categoryId, tx.subcategoryId), (1, 8));
    expect(find.textContaining('in Snacks'), findsOneWidget);

    await tester.tap(find.text('Change category'));
    await settle(tester);
    expect(find.widgetWithText(ActionChip, CategoryRules.cardPaymentName), findsNothing);
    await pick(tester, 'Food');
    final moved = saving.updated.single;
    expect((moved.categoryId, moved.subcategoryId), (1, null));
  });

  testWidgets('"uber 230" asks spent or received, and Change account moves the saved row', (tester) async {
    final saving = await open(tester, [bank, cash]);
    await type(tester, 'uber 230');
    expect(find.textContaining('Spent or received'), findsOneWidget);
    await pick(tester, 'Spent');
    final tx = saving.saved.single;
    expect((tx.type, tx.amount, tx.title, tx.categoryId, tx.accountId), ('expense', 230.0, 'Uber', 2, 1));

    await tester.tap(find.text('Change account'));
    await settle(tester);
    await pick(tester, 'UAT_Cash');
    expect(saving.updated.single.accountId, 2);
  });

  testWidgets('a card bill with no paying account typed asks which account paid it', (tester) async {
    final saving = await open(tester, [cash, bank, card]);
    await type(tester, 'paid 12000 UAT_Card bill');
    expect(find.textContaining('come from'), findsOneWidget);
    expect(find.widgetWithText(ActionChip, 'UAT_Card'), findsNothing);
    await pick(tester, 'UAT_HDFC');
    final tx = saving.saved.single;
    expect((tx.type, tx.accountId, tx.transferToAccountId), ('transfer', 1, 3));
  });

  testWidgets('"got paid 50000" names nothing, so an older record titled "Income" does not pick its category',
      (tester) async {
    final older = Transaction(
        id: 7, accountId: 1, categoryId: 10, title: 'Income', amount: 800, type: 'income',
        date: DateTime(2026, 11, 30), isPrivate: false, createdAt: DateTime(2026, 11, 30));
    final saving = await open(tester, [bank, cash], history: [older, older.copyWith(id: 8), older.copyWith(id: 9)]);
    await type(tester, 'got paid 50000');
    expect(find.text('Which category is this?'), findsOneWidget);
    expect(saving.saved, isEmpty);
    await pick(tester, 'UAT_Salary');
    expect((saving.saved.single.type, saving.saved.single.categoryId), ('income', 11));
  });

  test('for a card bill with no card named, the cards are offered first as where it went', () {
    final targets = [
      for (final a in [cash, bank, card]) (id: a.id!, label: a.name, icon: null as IconData?),
    ];
    List<String> order(String text) => [for (final t in quickAddTargetOrder(text, targets, [cash, bank, card])) t.label];
    expect(order('paid 12000 credit card bill'), ['UAT_Card', 'UAT_Cash', 'UAT_HDFC']);
    expect(order('transferred 5000'), ['UAT_Cash', 'UAT_HDFC', 'UAT_Card']);
  });

  testWidgets('an amount sent to an own account with no money word is not offered spent or received', (tester) async {
    final saving = await open(tester, [bank, cash]);
    await type(tester, '5000 to UAT_HDFC');
    expect(find.textContaining('Spent or received'), findsNothing);
    expect(find.textContaining('I could not read that'), findsOneWidget);
    expect(saving.saved, isEmpty);
  });

  testWidgets('"last month" with no day, or with only "on 5th", asks which day', (tester) async {
    final saving = await open(tester, [bank, cash]);
    for (final text in ['paid 5000 rent last month', 'paid 5000 rent last month on 5th']) {
      await type(tester, text);
      expect(find.textContaining('Which day?'), findsOneWidget, reason: text);
    }
    expect(saving.saved, isEmpty);
  });
}
