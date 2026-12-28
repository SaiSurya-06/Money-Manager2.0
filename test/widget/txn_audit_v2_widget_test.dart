import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/core/finance/input_rules.dart';
import 'package:money_manager/models/account.dart';
import 'package:money_manager/models/category.dart';
import 'package:money_manager/models/transaction.dart';
import 'package:money_manager/models/transaction_template.dart';
import 'package:money_manager/pages/accounts/account_card.dart';
import 'package:money_manager/pages/accounts/account_form.dart';
import 'package:money_manager/pages/accounts/account_form_preview.dart';
import 'package:money_manager/pages/accounts/accounts_page.dart';
import 'package:money_manager/pages/transactions/bulk_transaction_screen.dart';
import 'package:money_manager/pages/transactions/transaction_form.dart';
import 'package:money_manager/pages/transactions/transactions_page.dart';
import 'package:money_manager/providers/accounts_provider.dart';
import 'package:money_manager/providers/auth_provider.dart';
import 'package:money_manager/providers/categories_provider.dart';
import 'package:money_manager/providers/transaction_templates_provider.dart';
import 'package:money_manager/providers/transactions_provider.dart' hide DateTimeRange;
import 'package:money_manager/providers/transactions_provider.dart' as tp show DateTimeRange;
import 'package:money_manager/widgets/common/picker_theme.dart';

import 'ledger_widget_support.dart';

/// Audit v2 screens for the transaction rows: No. 42 44 51 73 101 102 103 120
/// and bulk rows (No. 39), on disposable INR rows.
class _Tx extends TestTransactions {
  _Tx(super.ref, super.rows, {bool loadFailed = false, this.rowsAfterRetry}) {
    if (loadFailed) {
      state = state.copyWith(transactions: const [], projectedTransactions: const [], loadFailed: true);
    }
    loads = 0;
  }

  final List<Transaction>? rowsAfterRetry;
  int loads = 0;
  bool restoreFails = false;
  bool presetFails = false;

  @override
  Future<void> loadTransactions({bool postDue = false}) async {
    loads++;
    final rows = rowsAfterRetry;
    if (rows != null) {
      state = state.copyWith(transactions: rows, projectedTransactions: rows, loadFailed: false);
    }
  }

  @override
  Future<bool> addTransaction({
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
    bool isBudgetIncluded = true,
  }) async {
    state = state.copyWith(errorMessage: 'The entry could not be saved.');
    return false;
  }

  @override
  Future<bool> restoreTransaction(Transaction tx) async {
    if (!restoreFails) return super.restoreTransaction(tx);
    state = state.copyWith(errorMessage: 'The entry could not be restored.');
    return false;
  }

  @override
  Future<bool> savePreset(String name) async {
    if (!presetFails) return true;
    state = state.copyWith(errorMessage: 'The filter could not be saved.');
    return false;
  }
}

class _Templates extends TransactionTemplatesNotifier {
  _Templates(List<TransactionTemplate> templates) {
    state = TransactionTemplatesState(templates: templates);
  }

  @override
  Future<void> loadTemplates() async {}
}

class _Accounts extends TestAccounts {
  _Accounts(super.accounts, {String? loadError}) {
    if (loadError != null) state = AccountsState(accounts: const [], errorMessage: loadError);
    loads = 0;
  }

  int loads = 0;
  bool deleteFails = false;
  List<Account>? afterRetry;

  @override
  Future<void> loadAccounts() async {
    loads++;
    final next = afterRetry;
    if (next != null) state = AccountsState(accounts: next);
  }

  @override
  Future<int> getTransactionCount(int accountId) async => 0;

  @override
  Future<bool> deleteAccount(int id) async {
    if (!deleteFails) return true;
    state = AccountsState(accounts: state.accounts, errorMessage: 'Failed to delete account: boom');
    return false;
  }
}

class _Categories extends TestCategories {
  _Categories(super.ref, super.categories, {this.afterRetry, String? loadError}) {
    if (loadError != null) {
      state = CategoriesState(categories: const [], isLoading: false, errorMessage: loadError);
    }
    loads = 0;
  }

  final List<Category>? afterRetry;
  int loads = 0;

  @override
  Future<void> loadCategories() async {
    loads++;
    final next = afterRetry;
    if (next != null) state = CategoriesState(categories: next, isLoading: false);
  }
}

class _GatedSplits extends TestTransactions {
  _GatedSplits(super.ref, super.rows);

  final gate = Completer<List<Transaction>>();

  @override
  Future<List<Transaction>> getSplitsForParent(int parentId) => gate.future;
}

const _food = Category(
    id: 1, name: 'Food', icon: 'restaurant', color: '#E53935', isDefault: true, type: 'expense');
const _salary = Category(
    id: 2, name: 'Salary', icon: 'work', color: '#43A047', isDefault: true, type: 'income');

Account _card(int id, String name, double balance, {double limit = 10000}) => Account(
    id: id, name: name, type: 'Credit Card', balance: balance, limitAmount: limit,
    icon: 'credit_card', color: '#7950AB', isShared: false, createdAt: DateTime(2026, 1, 1));

void _bigView(WidgetTester tester, {Size size = const Size(800, 900)}) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
}

Future<void> _drain(WidgetTester tester) =>
    tester.pump(const Duration(seconds: 4)).then((_) => tester.pumpAndSettle());

void main() {
  group('Ledger tab', () {
    late _Tx txs;

    Future<ProviderContainer> openLedger(
      WidgetTester tester, {
      List<Transaction> rows = const [],
      bool loadFailed = false,
      List<Transaction>? rowsAfterRetry,
      List<TransactionTemplate> templates = const [],
    }) async {
      _bigView(tester);
      await tester.pumpWidget(ProviderScope(
        overrides: [
          accountsProvider.overrideWith((_) => TestAccounts([testBank()])),
          categoriesProvider.overrideWith((ref) => TestCategories(ref, [testFood])),
          authProvider.overrideWith((_) => TestAuth()),
          transactionTemplatesProvider.overrideWith((_) => _Templates(templates)),
          transactionsProvider.overrideWith((ref) => txs =
              _Tx(ref, List.of(rows), loadFailed: loadFailed, rowsAfterRetry: rowsAfterRetry)),
        ],
        child: MaterialApp(theme: ThemeData.dark(), home: const Scaffold(body: TransactionsPage())),
      ));
      await tester.pumpAndSettle();
      return ProviderScope.containerOf(tester.element(find.byType(TransactionsPage)));
    }

    testWidgets('No. 42 a filter on a deleted category is cleared and the ledger still draws', (tester) async {
      final container = await openLedger(tester, rows: [testExpense(1, 'UAT_Lunch')]);
      container.read(transactionsProvider.notifier).applyPreset({
        'filterCategoryId': 99, // deleted or merged away
        'filterSubcategoryId': 98,
      });
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(container.read(transactionsProvider).filterCategoryId, isNull);
      expect(container.read(transactionsProvider).filterSubcategoryId, isNull);
      expect(find.text('All Categories'), findsOneWidget);
      expect(find.text('UAT_Lunch'), findsOneWidget, reason: 'the cleared filter no longer hides rows');
    });

    testWidgets('No. 42 a filter on a category that still exists is kept', (tester) async {
      final container = await openLedger(tester, rows: [testExpense(1, 'UAT_Lunch')]);
      container.read(transactionsProvider.notifier).setFilterCategory(testFood.id);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(container.read(transactionsProvider).filterCategoryId, testFood.id);
      expect(find.text('Food'), findsWidgets);
    });

    testWidgets('the filters open when the chosen amounts are above every entry left', (tester) async {
      final container = await openLedger(tester, rows: [testExpense(1, 'UAT_Lunch')]);
      container.read(transactionsProvider.notifier).setMinAmount(5000);
      await tester.pumpAndSettle();
      showModalBottomSheet<void>(
          context: tester.element(find.byType(TransactionsPage)),
          isScrollControlled: true,
          builder: (_) => const AdvancedFiltersSheet());
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Amount Range'), findsOneWidget);
    });

    testWidgets('a range over a year end is not labelled as one month', (tester) async {
      final container = await openLedger(tester, rows: [testExpense(1, 'UAT_Lunch')]);
      tester.view.physicalSize = const Size(1600, 900); // the date chip is the last in its row
      final notifier = container.read(transactionsProvider.notifier);
      notifier.setFilterDateRange(tp.DateTimeRange(start: DateTime(2024, 12), end: DateTime(2025, 12, 31)));
      await tester.pumpAndSettle();
      expect(find.text('Dec 01, 2024 - Dec 31, 2025'), findsOneWidget);
      notifier.setFilterDateRange(tp.DateTimeRange(start: DateTime(2024, 12), end: DateTime(2024, 12, 31)));
      await tester.pumpAndSettle();
      expect(find.text('December 2024'), findsOneWidget);
    });

    testWidgets('No. 51 a failed load shows an error with Retry, not an empty ledger', (tester) async {
      await openLedger(tester,
          loadFailed: true, rowsAfterRetry: [testExpense(1, 'UAT_Lunch')]);
      expect(find.text('Could not load your transactions.'), findsOneWidget);
      expect(find.text('No transactions found.'), findsNothing);
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(txs.loads, 1);
      expect(find.text('UAT_Lunch'), findsOneWidget);
      expect(find.text('Could not load your transactions.'), findsNothing);
    });

    testWidgets('No. 102 Quick Log tells the user when the entry was not saved', (tester) async {
      await openLedger(tester, templates: [
        TransactionTemplate(id: 1, title: 'UAT_Tea', amount: 40, type: 'expense', categoryId: 1, accountId: 1),
      ]);
      // Same taps and pumps as the passing Quick Log test: the save is awaited, then the toast animates in.
      await tester.tap(find.text('Quick Log').first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('The entry could not be saved.'), findsWidgets);
      expect(find.textContaining('Quick Logged'), findsNothing);
      await _drain(tester);
    });

    testWidgets('No. 102 Undo tells the user when the entry could not be put back', (tester) async {
      await openLedger(tester, rows: [testExpense(1, 'UAT_Swipe'), testExpense(2, 'UAT_Stays')]);
      txs.restoreFails = true;
      await tester.drag(find.text('UAT_Swipe'), const Offset(-600, 0));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ElevatedButton, 'Delete'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pumpAndSettle();
      expect(find.text('Undo'), findsOneWidget);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(find.text('The entry could not be restored.'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await _drain(tester);
    });

    testWidgets('No. 102 Save Preset says when the filter was not saved', (tester) async {
      await openLedger(tester, rows: [testExpense(1, 'UAT_Lunch')]);
      txs.presetFails = true;
      await tester.tap(find.byTooltip('Advanced Filters'));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextFormField, 'Preset Name'), 'UAT_Preset');
      final save = find.text('Save Preset');
      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(find.text('The filter could not be saved.'), findsOneWidget);
      expect(find.text('Preset "UAT_Preset" saved.'), findsNothing);
      await _drain(tester);
    });
  });

  group('Accounts', () {
    late _Accounts accounts;

    Future<void> openAccounts(WidgetTester tester, _Accounts model) async {
      _bigView(tester, size: const Size(390, 1400));
      accounts = model;
      await tester.pumpWidget(ProviderScope(
        overrides: [
          accountsProvider.overrideWith((_) => accounts),
          authProvider.overrideWith((_) => TestAuth()),
        ],
        child: MaterialApp(theme: ThemeData.dark(), home: const AccountsPage()),
      ));
      await tester.pumpAndSettle();
    }

    testWidgets('No. 51 an accounts load failure shows an error with Retry, not "no accounts"', (tester) async {
      final model = _Accounts(const [], loadError: 'Failed to load accounts: boom')
        ..afterRetry = [testBank()];
      await openAccounts(tester, model);
      expect(find.text('Could not load your accounts.'), findsOneWidget);
      expect(find.textContaining('No active financial accounts'), findsNothing);
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(accounts.loads, 1);
      expect(find.text('UAT_Bank'), findsOneWidget);
    });

    testWidgets('No. 44 an overpaid card shows zero utilisation on the credit card summary', (tester) async {
      await openAccounts(tester, _Accounts([_card(1, 'UAT_Overpaid', 500)]));
      expect(find.text('0.0%'), findsOneWidget);
    });

    testWidgets('No. 103 deleting an account that has a balance but no entries warns about net worth', (tester) async {
      await openAccounts(tester, _Accounts([testBank().copyWith(balance: 1500.50)]));
      await tester.drag(find.text('UAT_Bank'), const Offset(-600, 0));
      await tester.pumpAndSettle();
      expect(find.text('Delete Account'), findsOneWidget);
      expect(find.textContaining('net worth'), findsOneWidget);
      expect(find.descendant(of: find.byType(AlertDialog), matching: find.textContaining('1,500.50')),
          findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.text('UAT_Bank'), findsOneWidget);
    });

    testWidgets('No. 102 a failed swipe delete leaves the row in place and says so', (tester) async {
      final model = _Accounts([testBank().copyWith(balance: 0)])..deleteFails = true;
      await openAccounts(tester, model);
      await tester.drag(find.text('UAT_Bank'), const Offset(-600, 0));
      await tester.pumpAndSettle();
      expect(find.textContaining('Delete empty account'), findsOneWidget);
      await tester.tap(find.widgetWithText(ElevatedButton, 'Delete'));
      await tester.pumpAndSettle();
      expect(find.text('The account could not be deleted.'), findsOneWidget);
      expect(find.text('UAT_Bank'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await _drain(tester);
    });

    test('No. 103 the delete message names the balance only when there is one', () {
      expect(deleteAccountMessage(testBank().copyWith(balance: 0), 'INR'),
          'Delete empty account "UAT_Bank"?');
      expect(deleteAccountMessage(testBank().copyWith(balance: 1500.50), 'INR'),
          allOf(contains('net worth'), contains('1,500.50')));
    });

    testWidgets('No. 44 an overpaid card shows no utilisation and its full limit', (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: Column(children: [
              AccountCard(account: _card(1, 'UAT_Overpaid', 500), currency: 'INR', onTap: () {}),
              AccountCard(account: _card(2, 'UAT_Owing', -2500), currency: 'INR', onTap: () {}),
            ]),
          ),
        ),
      ));
      expect(find.textContaining('Utilized: 0% of'), findsOneWidget);
      expect(find.textContaining('Utilized: 25% of'), findsOneWidget);
      expect(find.textContaining('9,500'), findsNothing, reason: 'the 500 credit is not debt');
      expect(find.textContaining('7,500'), findsOneWidget);
    });

    testWidgets('No. 44 the add and edit preview agrees', (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: AccountFormPreview(account: _card(1, 'UAT_Overpaid', 500), currency: 'INR')),
      ));
      expect(find.textContaining('Utilized: 0% of'), findsOneWidget);
      expect(find.textContaining('9,500'), findsNothing);
    });
  });

  group('Account form balance (No. 103)', () {
    test('the shared rule accepts money amounts and refuses the rest', () {
      for (final good in ['0', '250.5', '-300.25', '1000000']) {
        expect(InputRules.balanceError(good), isNull, reason: good);
      }
      for (final bad in ['', 'abc', '1e9', '1.234', '--5', '1,000', 'NaN', '9999999999999']) {
        expect(InputRules.balanceError(bad), isNotNull, reason: bad);
      }
    });

    testWidgets('a balance like 1e9 is refused beside the field and nothing is created', (tester) async {
      _bigView(tester, size: const Size(390, 2600));
      final model = _Accounts([testBank()]);
      await tester.pumpWidget(ProviderScope(
        overrides: [
          accountsProvider.overrideWith((_) => model),
          categoriesProvider.overrideWith((ref) => TestCategories(ref, [testFood])),
          authProvider.overrideWith((_) => TestAuth()),
          transactionsProvider.overrideWith((ref) => TestTransactions(ref, [])),
        ],
        child: MaterialApp(theme: ThemeData.dark(), home: const Scaffold(body: AccountForm())),
      ));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField).at(0), 'UAT_New');
      await tester.enterText(find.byType(TextFormField).at(1), '1e9');
      await tester.pump();
      final create = find.text('Create Account').last;
      await tester.ensureVisible(create);
      await tester.tap(create);
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.textContaining('up to 2 decimals'), findsOneWidget);
      await _drain(tester);
    });
  });

  group('Bulk screen', () {
    Future<void> openBulk(WidgetTester tester, {List<Category> categories = const [_food, _salary],
        _Categories Function(Ref)? categoriesModel, BulkMode mode = BulkMode.add,
        List<Transaction>? initial}) async {
      _bigView(tester, size: const Size(390, 2400));
      await tester.pumpWidget(ProviderScope(
        overrides: [
          accountsProvider.overrideWith((_) => TestAccounts([testBank()])),
          categoriesProvider.overrideWith(
              (ref) => categoriesModel?.call(ref) ?? TestCategories(ref, categories)),
          authProvider.overrideWith((_) => TestAuth()),
          transactionsProvider.overrideWith((ref) => TestTransactions(ref, [])),
        ],
        child: MaterialApp(
          theme: ThemeData.dark(),
          home: BulkTransactionScreen(mode: mode, initialTransactions: initial),
        ),
      ));
      await tester.pumpAndSettle();
    }

    testWidgets('No. 73 a failed load shows a message and Retry instead of a spinner for ever', (tester) async {
      late _Categories model;
      await openBulk(tester, categoriesModel: (ref) => model = _Categories(ref, const [],
          afterRetry: const [_food, _salary], loadError: 'Failed to load categories: boom'));
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('Could not load your accounts and categories.'), findsOneWidget);
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(model.loads, 1);
      expect(find.text('Transaction #1'), findsOneWidget);
      expect(find.text('Could not load your accounts and categories.'), findsNothing);
    });

    testWidgets('No. 73 with nothing selected, bulk edit says so instead of spinning', (tester) async {
      await openBulk(tester, mode: BulkMode.edit, initial: const []);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('There is nothing selected to edit.'), findsOneWidget);
    });

    testWidgets('No. 39 a row offers only categories of its own type and follows a type change', (tester) async {
      await openBulk(tester);
      await tester.tap(find.byTooltip('Remove').last); // leave one row, so every label is unique
      await tester.pumpAndSettle();
      final category = find.byType(DropdownButtonFormField<int>).at(1);
      expect(tester.widget<DropdownButtonFormField<int>>(category).initialValue, _food.id,
          reason: 'a new expense row starts with an expense category');

      await tester.tap(find.text('Income'));
      await tester.pumpAndSettle();
      expect(tester.widget<DropdownButtonFormField<int>>(category).initialValue, _salary.id,
          reason: 'income cannot keep an expense category');

      await tester.tap(category);
      await tester.pumpAndSettle();
      expect(find.text('Food'), findsNothing);
      expect(find.text('Salary'), findsWidgets);
    });
  });

  group('Date range pickers', () {
    testWidgets('No. 101 the limits follow today and still contain a saved range outside them', (tester) async {
      DateRangePickerDialog openPicker() => tester.widget<DateRangePickerDialog>(find.byType(DateRangePickerDialog));
      late BuildContext host;
      await tester.pumpWidget(MaterialApp(
        home: Builder(builder: (context) {
          host = context;
          return const Scaffold(body: SizedBox());
        }),
      ));

      final thisYear = DateTime.now().year;
      unawaited(pickDateRange(host));
      await tester.pumpAndSettle();
      expect(openPicker().firstDate, DateTime(thisYear - 20));
      expect(openPicker().lastDate, DateTime(thisYear + 20, 12, 31));
      Navigator.of(host).pop();
      await tester.pumpAndSettle();

      unawaited(pickDateRange(host,
          current: DateTimeRange(start: DateTime(thisYear - 30, 3, 1), end: DateTime(thisYear + 25, 6, 1))));
      await tester.pumpAndSettle();
      expect(openPicker().firstDate, DateTime(thisYear - 30));
      expect(openPicker().lastDate, DateTime(thisYear + 25, 12, 31));
      Navigator.of(host).pop();
      await tester.pumpAndSettle();
    });
  });

  group('Transaction form', () {
    Future<NavigatorState> openForm(WidgetTester tester, Transaction edit,
        {TestTransactions Function(Ref)? model}) async {
      _bigView(tester, size: const Size(390, 2400));
      final cash = testBank().copyWith(id: 2, name: 'UAT_Cash', type: 'Cash');
      await tester.pumpWidget(ProviderScope(
        overrides: [
          accountsProvider.overrideWith((_) => TestAccounts([testBank(), cash])),
          categoriesProvider.overrideWith((ref) => TestCategories(ref, [_food, _salary])),
          authProvider.overrideWith((_) => TestAuth()),
          transactionsProvider.overrideWith((ref) => model?.call(ref) ?? _Tx(ref, [])),
        ],
        child: MaterialApp(
          theme: ThemeData.dark(),
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.push(context,
                    MaterialPageRoute<void>(builder: (_) => Scaffold(body: TransactionForm(transaction: edit)))),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      ProviderScope.containerOf(tester.element(find.byType(TransactionForm))).read(transactionsProvider);
      return tester.state<NavigatorState>(find.byType(Navigator).first);
    }

    final transfer = Transaction(
      id: 7, accountId: 1, categoryId: 1, title: 'UAT_Move', amount: 300, type: 'transfer',
      date: DateTime(2026, 12, 4), transferToAccountId: 2,
      note: 'Transfer to target account ID: 2 (UAT_Cash). ', isPrivate: false,
      createdAt: DateTime(2026, 1, 1));

    testWidgets('No. 101 leaving an unchanged transfer does not ask to discard', (tester) async {
      final navigator = await openForm(tester, transfer);
      await navigator.maybePop();
      await tester.pumpAndSettle();
      expect(find.text('Discard Changes?'), findsNothing);
      expect(find.byType(TransactionForm), findsNothing);
    });

    testWidgets('No. 101 leaving an edited transfer still asks to discard', (tester) async {
      final navigator = await openForm(tester, transfer);
      await tester.enterText(find.widgetWithText(TextFormField, 'Title'), 'UAT_Move 2');
      await tester.pump(); // typing alone must be enough to make the form ask before closing
      await navigator.maybePop();
      await tester.pumpAndSettle();
      expect(find.text('Discard Changes?'), findsOneWidget);
      expect(find.byType(TransactionForm), findsOneWidget);
    });

    testWidgets('No. 101 a repeat end date before the start date is refused', (tester) async {
      late _Tx txs;
      await openForm(
        tester,
        testExpense(5, 'UAT_Rent', amount: 200, recurrence: 'monthly',
            date: DateTime(2026, 12, 10), recurrenceEndDate: DateTime(2026, 12, 1)),
        model: (ref) => txs = _Tx(ref, []),
      );
      final save = find.text('Save Changes').last;
      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('The repeat end date cannot be before the start date'), findsOneWidget);
      expect(txs.updated, isEmpty);
      await _drain(tester);
    });

    testWidgets('No. 120 closing the form before its split parts arrive raises no error', (tester) async {
      late _GatedSplits txs;
      final navigator = await openForm(tester, testExpense(5, 'UAT_Shop', amount: 100),
          model: (ref) => txs = _GatedSplits(ref, []));
      navigator.pop(); // closes the form while getSplitsForParent is still waiting
      await tester.pumpAndSettle();
      txs.gate.complete([
        testExpense(50, 'UAT_Shop (Split)', amount: 60),
        testExpense(51, 'UAT_Shop (Split)', amount: 40),
      ]);
      await tester.pump();
      await tester.pump();
      expect(tester.takeException(), isNull);
    });
  });
}
