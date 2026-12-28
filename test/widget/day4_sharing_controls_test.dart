import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/models/account.dart';
import 'package:money_manager/pages/accounts/account_form.dart';
import 'package:money_manager/pages/transactions/transaction_form.dart';
import 'package:money_manager/providers/accounts_provider.dart';
import 'package:money_manager/providers/auth_provider.dart';
import 'package:money_manager/providers/categories_provider.dart';
import 'package:money_manager/providers/transactions_provider.dart';

import 'ledger_widget_support.dart';

/// #37: the Private and "Share with partner" controls reach what is saved.
class RecordingAccounts extends TestAccounts {
  RecordingAccounts(super.accounts);

  final addedShared = <bool>[];
  final updated = <Account>[];

  @override
  Future<int?> addAccount(
    String name,
    String type,
    double balance,
    String icon,
    String color,
    bool isShared, [
    double? limitAmount,
    int? billingCycleStartDay,
    int? statementDueDay,
    double? minimumDue,
    String? billingConfiguration,
  ]) async {
    addedShared.add(isShared);
    return 99;
  }

  @override
  Future<bool> updateAccount(Account account,
      {bool updateBalance = false, Account? billingPrevious}) async {
    updated.add(account);
    return true;
  }
}

void main() {
  late RecordingAccounts accounts;
  late TestTransactions txs;

  Future<void> open(WidgetTester tester, Widget form) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 2600);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    accounts = RecordingAccounts([testBank()]);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        accountsProvider.overrideWith((_) => accounts),
        categoriesProvider.overrideWith((ref) => TestCategories(ref, [testFood])),
        authProvider.overrideWith((_) => TestAuth()),
        transactionsProvider.overrideWith((ref) => txs = TestTransactions(ref, [])),
      ],
      child: MaterialApp(
        theme: ThemeData.dark(),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.push(context,
                  MaterialPageRoute<void>(builder: (_) => Scaffold(body: form))),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    final container =
        ProviderScope.containerOf(tester.element(find.byType(form.runtimeType)));
    container.read(transactionsProvider);
    container.read(accountsProvider);
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.tap(finder);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
  }

  // Lets the toast and its timers finish.
  Future<void> drain(WidgetTester tester) =>
      tester.pump(const Duration(seconds: 4)).then((_) => tester.pumpAndSettle());

  final privateSwitch = find.byKey(const Key('transaction-private-switch'));
  final sharedSwitch = find.byKey(const Key('account-shared-switch'));

  testWidgets('editing a private transaction keeps it private', (tester) async {
    await open(tester,
        TransactionForm(transaction: testExpense(5, 'UAT_Gift').copyWith(isPrivate: true)));
    await tap(tester, find.text('Save Changes').last);
    expect(txs.updated.single.isPrivate, isTrue);
    await drain(tester);
  });

  testWidgets('switching Private on is saved', (tester) async {
    await open(tester, TransactionForm(transaction: testExpense(5, 'UAT_Gift')));
    await tap(tester, privateSwitch);
    await tap(tester, find.text('Save Changes').last);
    expect(txs.updated.single.isPrivate, isTrue);
    await drain(tester);
  });

  Future<void> fillNewAccount(WidgetTester tester) async {
    await tester.enterText(find.byType(TextFormField).at(0), 'UAT_New');
    await tester.enterText(find.byType(TextFormField).at(1), '1500');
    await tester.pump();
  }

  testWidgets('a new account is not shared unless switched on', (tester) async {
    await open(tester, const AccountForm());
    await fillNewAccount(tester);
    await tap(tester, find.text('Create Account').last);
    expect(accounts.addedShared, [false]);
    await drain(tester);
  });

  testWidgets('a new account switched on is shared', (tester) async {
    await open(tester, const AccountForm());
    await fillNewAccount(tester);
    await tap(tester, sharedSwitch);
    await tap(tester, find.text('Create Account').last);
    expect(accounts.addedShared, [true]);
    await drain(tester);
  });

  testWidgets('sharing can be switched off for an existing account', (tester) async {
    await open(tester, AccountForm(account: testBank().copyWith(isShared: true)));
    await tap(tester, sharedSwitch);
    await tap(tester, find.text('Save Changes').last);
    expect(accounts.updated.single.isShared, isFalse);
    await drain(tester);
  });
}
