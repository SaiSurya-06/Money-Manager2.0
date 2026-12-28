import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/utils/money.dart';
import '../core/database/daos/savings_goal_dao.dart';
import '../models/savings_goal.dart';
import 'accounts_provider.dart';
import 'transactions_provider.dart';

/// A message the app wrote (a StateError) is shown as it is; anything else is
/// logged and replaced by a plain sentence.
String _plain(Object e, StackTrace stack, String fallback) {
  if (e is StateError) return e.message;
  debugPrint('[savings goals] $fallback: $e\n$stack');
  return fallback;
}

class SavingsGoalsState {
  final List<SavingsGoal> goals;
  final bool isLoading;
  final String? errorMessage;

  SavingsGoalsState({
    required this.goals,
    this.isLoading = false,
    this.errorMessage,
  });

  SavingsGoalsState copyWith({
    List<SavingsGoal>? goals,
    bool? isLoading,
    String? errorMessage,
  }) {
    return SavingsGoalsState(
      goals: goals ?? this.goals,
      isLoading: isLoading ?? this.isLoading,
      errorMessage: errorMessage,
    );
  }
}

class SavingsGoalsNotifier extends StateNotifier<SavingsGoalsState> {
  final SavingsGoalDao _savingsGoalDao = SavingsGoalDao();
  final Ref _ref;

  SavingsGoalsNotifier(this._ref) : super(SavingsGoalsState(goals: [], isLoading: true)) {
    loadGoals();
  }

  Future<void> loadGoals() async {
    try {
      state = state.copyWith(isLoading: true);
      final goals = await _savingsGoalDao.getAllSavingsGoals();
      state = SavingsGoalsState(goals: goals, isLoading: false);
    } catch (e, s) {
      state = state.copyWith(isLoading: false, errorMessage: _plain(e, s, 'The savings goals could not be loaded.'));
    }
  }

  Future<bool> addGoal({
    required String name,
    required double targetAmount,
    DateTime? targetDate,
    required String color,
    required String icon,
  }) async {
    try {
      final sg = SavingsGoal(
        name: name,
        targetAmount: targetAmount,
        targetDate: targetDate,
        color: color,
        icon: icon,
        createdAt: DateTime.now(),
      );
      await _savingsGoalDao.insertSavingsGoal(sg);
      await loadGoals();
      return true;
    } catch (e, s) {
      state = state.copyWith(errorMessage: _plain(e, s, 'The savings goal could not be added.'));
      return false;
    }
  }

  Future<bool> updateGoal(SavingsGoal goal) async {
    try {
      await _savingsGoalDao.updateSavingsGoal(goal);
      await loadGoals();
      return true;
    } catch (e, s) {
      state = state.copyWith(errorMessage: _plain(e, s, 'The savings goal could not be saved.'));
      return false;
    }
  }

  /// A funded goal needs [returnToAccountId]; its money goes back to that
  /// account in the same transaction.
  Future<bool> deleteGoal(int id, {int? returnToAccountId}) async {
    try {
      await _savingsGoalDao.deleteSavingsGoal(id, returnToAccountId: returnToAccountId);
      await loadGoals();
      _refreshLedger();
      return true;
    } catch (e, s) {
      state = state.copyWith(errorMessage: _plain(e, s, 'The savings goal could not be deleted.'));
      return false;
    }
  }

  Future<bool> addContribution({
    required int goalId,
    required int fromAccountId,
    required double amount,
  }) => _move('The contribution could not be saved.', () => _savingsGoalDao.contribute(
        goalId: goalId,
        fromAccountId: fromAccountId,
        amountMinor: Money.fromMajorUnits(amount).minorUnits,
      ));

  Future<bool> withdrawFunds({
    required int goalId,
    required int toAccountId,
    required double amount,
  }) => _move('The withdrawal could not be saved.', () => _savingsGoalDao.withdraw(
        goalId: goalId,
        toAccountId: toAccountId,
        amountMinor: Money.fromMajorUnits(amount).minorUnits,
      ));

  /// Undoes one contribution or withdrawal, restoring the account and the goal.
  Future<bool> reverseEntry(int entryId) =>
      _move('The entry could not be undone.', () => _savingsGoalDao.reverseEntry(entryId));

  Future<List<Map<String, Object?>>> entriesFor(int goalId) => _savingsGoalDao.entriesFor(goalId);

  Future<bool> _move(String fallback, Future<void> Function() action) async {
    try {
      await action();
      await loadGoals();
      _refreshLedger();
      return true;
    } catch (e, s) {
      state = state.copyWith(errorMessage: _plain(e, s, fallback));
      return false;
    }
  }

  void _refreshLedger() {
    _ref.read(accountsProvider.notifier).loadAccounts();
    _ref.read(transactionsProvider.notifier).loadTransactions();
  }
}

final savingsGoalsProvider = StateNotifierProvider<SavingsGoalsNotifier, SavingsGoalsState>((ref) {
  return SavingsGoalsNotifier(ref);
});
