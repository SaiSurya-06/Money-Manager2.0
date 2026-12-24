import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/utils/money.dart';
import '../core/database/daos/debt_loan_dao.dart';
import '../models/debt_loan.dart';
import 'accounts_provider.dart';
import 'transactions_provider.dart';

/// A message the app wrote (a StateError) is shown as it is; anything else is
/// logged and replaced by a plain sentence.
String _plain(Object e, StackTrace stack, String fallback) {
  if (e is StateError) return e.message;
  debugPrint('[debts] $fallback: $e\n$stack');
  return fallback;
}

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
    } catch (e, s) {
      state = state.copyWith(isLoading: false, errorMessage: _plain(e, s, 'The debts could not be loaded.'));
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
    } catch (e, s) {
      state = state.copyWith(errorMessage: _plain(e, s, 'The debt could not be added.'));
      return false;
    }
  }

  Future<bool> updateDebt(DebtLoan debt) async {
    try {
      await _debtLoanDao.updateDebtLoan(debt);
      await loadDebts();
      return true;
    } catch (e, s) {
      state = state.copyWith(errorMessage: _plain(e, s, 'The debt could not be saved.'));
      return false;
    }
  }

  Future<bool> deleteDebt(int id) async {
    try {
      await _debtLoanDao.deleteDebtLoan(id);
      await loadDebts();
      return true;
    } catch (e, s) {
      state = state.copyWith(errorMessage: _plain(e, s, 'The debt could not be deleted.'));
      return false;
    }
  }

  /// [interestMinor] of the payment is interest: it is saved as an expense of its
  /// own and only the rest lowers the debt. [date] dates the entries (today by default).
  Future<bool> recordPayment(int id, double amount, int accountId,
          {int interestMinor = 0, DateTime? date}) =>
      _move(
          'The payment could not be saved.',
          () => _debtLoanDao.recordPayment(
              debtId: id,
              fromAccountId: accountId,
              amountMinor: Money.fromMajorUnits(amount).minorUnits,
              interestMinor: interestMinor,
              date: date));

  /// Undoes one payment, restoring the debt and the accounts it moved.
  Future<bool> reverseEntry(int entryId) =>
      _move('The payment could not be undone.', () => _debtLoanDao.reverseEntry(entryId));

  Future<List<Map<String, Object?>>> entriesFor(int debtId) => _debtLoanDao.entriesFor(debtId);

  Future<bool> _move(String fallback, Future<void> Function() action) async {
    try {
      await action();
      await loadDebts();
      _ref.read(accountsProvider.notifier).loadAccounts();
      _ref.read(transactionsProvider.notifier).loadTransactions();
      return true;
    } catch (e, s) {
      state = state.copyWith(errorMessage: _plain(e, s, fallback));
      return false;
    }
  }
}

final debtsProvider = StateNotifierProvider<DebtsNotifier, DebtsState>((ref) {
  return DebtsNotifier(ref);
});
