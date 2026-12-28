import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/core/database/daos/budget_dao.dart';
import 'package:money_manager/core/database/daos/transaction_dao.dart';
import 'package:money_manager/models/transaction.dart';
import 'package:money_manager/providers/budgets_provider.dart';

import 'real_ledger_support.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  group('Transaction Budget Inclusion / Exclusion (F06)', () {
    test('Default isBudgetIncluded is true', () {
      final tx = Transaction(
        id: 1,
        accountId: 1,
        categoryId: 2,
        title: 'Dinner',
        amount: 50.0,
        type: 'expense',
        date: DateTime.now(),
        isPrivate: false,
        createdAt: DateTime.now(),
      );

      expect(tx.isBudgetIncluded, isTrue);
      final map = tx.toMap();
      expect(map['is_budget_included'], 1);
    });

    test('Explicit isBudgetIncluded = false serializes to 0 in database map', () {
      final tx = Transaction(
        id: 2,
        accountId: 1,
        categoryId: 2,
        title: 'Business lunch (Reimbursable)',
        amount: 120.0,
        type: 'expense',
        date: DateTime.now(),
        isPrivate: false,
        createdAt: DateTime.now(),
        isBudgetIncluded: false,
      );

      expect(tx.isBudgetIncluded, isFalse);
      final map = tx.toMap();
      expect(map['is_budget_included'], 0);

      final fromMap = Transaction.fromMap(map);
      expect(fromMap.isBudgetIncluded, isFalse);
      expect(fromMap.amountMinorUnits, 12000);
    });

    group('against the shipped ledger', () {
      late RealLedger ledger;

      setUp(() async => ledger = await RealLedger.open());
      tearDown(() => ledger.dispose());

      test('the budget screen spends only what is marked budget-included; the ledger keeps all of it', () async {
        final bank = await ledger.account('Bank');
        final groceries = await ledger.expenseCategory();
        await BudgetDao.upsert(ledger.db, categoryId: groceries, month: '2026-04', limitMinor: 50000);
        await ledger.entry(bank, groceries, 'expense', 8000, date: '2026-04-01');
        await ledger.entry(bank, groceries, 'expense', 25000, date: '2026-04-02', budgetIncluded: false);
        await ledger.entry(bank, groceries, 'expense', 4000, date: '2026-04-03');

        final container = ProviderContainer();
        addTearDown(container.dispose);
        final budgets = container.read(budgetsProvider.notifier);
        await budgets.loadBudgetsForMonth('2026-04');
        // A transactions reload may start a newer budget load; wait until the screen has settled.
        while (container.read(budgetsProvider).isLoading) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }

        // 80.00 + 40.00 count against the budget; the 250.00 reimbursable one does not.
        expect(container.read(budgetsProvider).categorySpendings[groceries], 120.0);
        // Net cash flow still sees all three rows.
        final all = await TransactionDao().getTransactionsForMonth('2026-04');
        expect(all, hasLength(3));
        expect(all.map((t) => t.amountMinorUnits).fold<int>(0, (a, b) => a + b), 37000);
      });
    });
  });
}
