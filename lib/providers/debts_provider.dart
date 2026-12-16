import '../core/database/category_rules.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/database/database.dart';
import '../core/utils/money.dart';
import '../core/database/daos/debt_loan_dao.dart';
import '../models/debt_loan.dart';
import 'accounts_provider.dart';
import 'transactions_provider.dart';

class DebtsState {
  final List<DebtLoan> debts;
  final bool isLoading;
  final String? errorMessage;

  DebtsState({
    required this.debts,
    this.isLoading = false,
    this.errorMessage,
  });

  DebtsState copyWith({
    List<DebtLoan>? debts,
    bool? isLoading,
    String? errorMessage,
  }) {
    return DebtsState(
      debts: debts ?? this.debts,
      isLoading: isLoading ?? this.isLoading,
      errorMessage: errorMessage,
    );
  }
}

class DebtsNotifier extends StateNotifier<DebtsState> {
  final DebtLoanDao _debtLoanDao = DebtLoanDao();
  final Ref _ref;

  DebtsNotifier(this._ref) : super(DebtsState(debts: [], isLoading: true)) {
    loadDebts();
  }

  Future<void> loadDebts() async {
    try {
      state = state.copyWith(isLoading: true);
      final debts = await _debtLoanDao.getAllDebtLoans();
      state = DebtsState(debts: debts, isLoading: false);
    } catch (e) {
      state = state.copyWith(isLoading: false, errorMessage: 'Failed to load debts: $e');
    }
  }

  Future<bool> addDebt({
    required String name,
    required String type,
    required double balance,
    required double originalAmount,
    required double interestRate,
    required double monthlyPayment,
    required DateTime startDate,
    int? linkedAccountId,
  }) async {
    try {
      final dl = DebtLoan(
        name: name,
        type: type,
        balance: balance,
        originalAmount: originalAmount,
        interestRate: interestRate,
        monthlyPayment: monthlyPayment,
        startDate: startDate,
        createdAt: DateTime.now(),
        linkedAccountId: linkedAccountId,
      );
      await _debtLoanDao.insertDebtLoan(dl);
      await loadDebts();
      return true;
    } catch (e) {
      state = state.copyWith(errorMessage: 'Failed to add debt: $e');
      return false;
    }
  }

  Future<bool> updateDebt(DebtLoan debt) async {
    try {
      await _debtLoanDao.updateDebtLoan(debt);
      await loadDebts();
      return true;
    } catch (e) {
      state = state.copyWith(errorMessage: 'Failed to update debt: $e');
      return false;
    }
  }

  Future<bool> deleteDebt(int id) async {
    try {
      await _debtLoanDao.deleteDebtLoan(id);
      await loadDebts();
      return true;
    } catch (e) {
      state = state.copyWith(errorMessage: 'Failed to delete debt: $e');
      return false;
    }
  }

  Future<bool> recordPayment(int id, double amount, int accountId) async {
    try {
      final db = await AppDatabase.instance.database;
      final debt = state.debts.firstWhere((d) => d.id == id);
      
      final amountMinor = Money.fromMajorUnits(amount).minorUnits;
      await db.transaction((txn) async {
        // 1. Subtract balance from funding account
        final updated = await txn.rawUpdate(
          'UPDATE account SET balance = (balance_minor - ?) / 100.0, balance_minor = balance_minor - ? WHERE id = ? AND is_archived = 0',
          [amountMinor, amountMinor, accountId],
        );
        if (updated != 1) throw StateError('Select an active account.');
        // 2. Update debt balance
        // Checked against the stored balance; the throw rolls back the account too (#27).
        final owed = await txn.query('debt_loan',
            columns: ['balance', 'balance_minor', 'linked_account_id'], where: 'id = ?', whereArgs: [id]);
        if (owed.isEmpty) throw StateError('This debt no longer exists.');
        final owedMinor = owed.single['balance_minor'] as int? ??
            Money.fromMajorUnits((owed.single['balance'] as num).toDouble()).minorUnits;
        if (amountMinor <= 0 || amountMinor > owedMinor) {
          throw StateError('A payment must be above zero and no more than the amount owed.');
        }
        final newBalanceMinor = owedMinor - amountMinor;
        await txn.rawUpdate(
          'UPDATE debt_loan SET balance = ?, balance_minor = ? WHERE id = ?',
          [newBalanceMinor / 100, newBalanceMinor, id],
        );
        // A linked debt is counted through its account, so the payment has to
        // reach that account. Otherwise it is money spent.
        int? target = owed.single['linked_account_id'] as int?;
        if (target != null) {
          if (target == accountId) {
            throw StateError('Pay from a different account than the one this debt is linked to.');
          }
          final credited = await txn.rawUpdate(
            'UPDATE account SET balance = (balance_minor + ?) / 100.0, balance_minor = balance_minor + ? WHERE id = ? AND is_archived = 0',
            [amountMinor, amountMinor, target],
          );
          if (credited != 1) target = null;
        }
        // 3. Insert transaction log
        await txn.insert('transaction_log', {
          'account_id': accountId,
          if (target != null) 'transfer_to_account_id': target,
          'category_id': (target == null ? null : await CategoryRules.transferCategoryIdIfSupported(txn)) ??
              await CategoryRules.otherOrUncategorized(txn, 'expense'),
          'title': 'Debt Payment: ${debt.name}',
          'amount': amountMinor / 100,
          'amount_minor': amountMinor,
          'type': target == null ? 'expense' : 'transfer',
          'date': DateTime.now().toIso8601String().substring(0, 10),
          'note': 'Payment towards debt/loan "${debt.name}".',
          'recurrence': 'none',
          'is_private': 0,
          'created_at': DateTime.now().toIso8601String(),
        });
      });

      await loadDebts();
      _ref.read(accountsProvider.notifier).loadAccounts();
      _ref.read(transactionsProvider.notifier).loadTransactions();
      return true;
    } catch (e) {
      state = state.copyWith(errorMessage: 'Failed to record payment: $e');
      return false;
    }
  }
}

final debtsProvider = StateNotifierProvider<DebtsNotifier, DebtsState>((ref) {
  return DebtsNotifier(ref);
});
