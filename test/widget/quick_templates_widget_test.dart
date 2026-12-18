import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/models/account.dart';
import 'package:money_manager/models/transaction_template.dart';
import 'package:money_manager/pages/transactions/transactions_page.dart';
import 'package:money_manager/providers/accounts_provider.dart';
import 'package:money_manager/providers/auth_provider.dart';
import 'package:money_manager/providers/categories_provider.dart';
import 'package:money_manager/providers/transaction_templates_provider.dart';
import 'package:money_manager/providers/transactions_provider.dart';

import 'ledger_widget_support.dart';

class _Templates extends TransactionTemplatesNotifier {
  _Templates(List<TransactionTemplate> templates) {
    state = TransactionTemplatesState(templates: templates);
  }

  @override
  Future<void> loadTemplates() async {}
}

/// Records what Quick Log sends to the ledger instead of writing it.
class _Ledger extends TestTransactions {
  _Ledger(Ref ref) : super(ref, const []);

  final logged = <(int account, int category, String title, double amount)>[];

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
    logged.add((accountId, categoryId, title, amount));
    return true;
  }
}

Account _account(int id, String name, {bool archived = false}) => Account(
      id: id,
      name: name,
      type: 'Bank',
      balance: 1000,
      icon: 'account_balance',
      color: '#1E88E5',
      isShared: false,
      createdAt: DateTime(2026, 1, 1),
      isArchived: archived,
    );

/// F04: Quick-Add templates on the ledger screen show where they will post.
void main() {
  late _Ledger ledger;

  Future<void> open(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 900);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        accountsProvider.overrideWith((_) => TestAccounts([
              _account(2, 'Paytm Wallet'),
              _account(3, 'Old Closed Card', archived: true),
            ])),
        categoriesProvider.overrideWith((ref) => TestCategories(ref, [testFood])),
        authProvider.overrideWith((_) => TestAuth()),
        transactionsProvider.overrideWith((ref) => ledger = _Ledger(ref)),
        transactionTemplatesProvider.overrideWith((_) => _Templates([
              TransactionTemplate(id: 1, title: 'Metro', amount: 30, type: 'expense', categoryId: 1, accountId: 2),
              TransactionTemplate(id: 2, title: 'Old Subscription', amount: 299, type: 'expense', categoryId: 1, accountId: 3),
              TransactionTemplate(id: 3, title: 'Gym', amount: 1500, type: 'expense', categoryId: 99, accountId: 999),
            ])),
      ],
      child: MaterialApp(
        theme: ThemeData.dark(),
        home: const Scaffold(body: TransactionsPage()),
      ),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('each template names its account, flags an archived or missing one, and falls back to Uncategorized', (tester) async {
    await open(tester);

    expect(find.text('Paytm Wallet'), findsOneWidget);
    expect(find.text('Old Closed Card (Archived)'), findsOneWidget);
    expect(find.text('Missing Account'), findsOneWidget);
    expect(find.text('Uncategorized'), findsOneWidget, reason: 'category 99 does not exist');
  });

  testWidgets('Quick Log posts a template with an active account to that account and says so', (tester) async {
    await open(tester);

    await tester.tap(find.text('Quick Log').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(ledger.logged, [(2, 1, 'Metro', 30.0)]);
    expect(find.textContaining('Quick Logged: Metro'), findsOneWidget);
    expect(find.textContaining('to Paytm Wallet'), findsOneWidget);
  });
}
