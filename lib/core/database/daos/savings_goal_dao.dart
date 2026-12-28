import 'package:sqflite/sqflite.dart' show DatabaseExecutor;

import '../database.dart';
import '../category_rules.dart';
import '../../finance/ledger_rules.dart';
import '../../../../models/savings_goal.dart';
import 'transaction_dao.dart';

class SavingsGoalDao {
  final AppDatabase _dbProvider = AppDatabase.instance;

  Future<int> insertSavingsGoal(SavingsGoal sg) async {
    try {
      final db = await _dbProvider.database;
      return await db.insert('savings_goal', sg.toMap());
    } catch (e) {
      throw Exception('SavingsGoalDao.insertSavingsGoal failed: $e');
    }
  }

  /// Saves what the form edits. The running total is never written from a
  /// copy of the goal: only contributions and withdrawals change it.
  Future<int> updateSavingsGoal(SavingsGoal sg) async {
    try {
      final db = await _dbProvider.database;
      return await db.transaction((txn) async {
        final old = await txn.query('savings_goal',
            columns: ['name'], where: 'id = ?', whereArgs: [sg.id]);
        final oldName = old.isEmpty ? null : old.single['name'] as String;
        final values = sg.toMap()
          ..remove('id')
          ..remove('current_amount')
          ..remove('current_amount_minor');
        final count = await txn.update('savings_goal', values,
            where: 'id = ?', whereArgs: [sg.id]);
        // Entries belong to the goal by id; their note and title show its new name.
        if (oldName != null && oldName != sg.name) {
          await txn.update('transaction_log',
              {'note': 'Contribution to savings goal "${sg.name}".', 'title': 'Savings: ${sg.name}'},
              where: 'entry_kind = ? AND entry_owner_id = ?',
              whereArgs: [LedgerRules.goalContribution, sg.id]);
          await txn.update('transaction_log',
              {'note': 'Withdrawal from savings goal "${sg.name}".', 'title': 'Withdrawal: ${sg.name}'},
              where: 'entry_kind = ? AND entry_owner_id = ?',
              whereArgs: [LedgerRules.goalWithdrawal, sg.id]);
        }
        return count;
      });
    } catch (e) {
      throw Exception('SavingsGoalDao.updateSavingsGoal failed: $e');
    }
  }

  /// Deletes a goal. A funded goal needs [returnToAccountId]: its money goes back
  /// to that account in the same database transaction, so net worth is unchanged.
  Future<int> deleteSavingsGoal(int id, {int? returnToAccountId, DateTime? now}) async {
    try {
      final db = await _dbProvider.database;
      return await db.transaction((txn) async {
        final rows = await txn.query('savings_goal', where: 'id = ?', whereArgs: [id]);
        if (rows.isEmpty) return 0;
        final goal = SavingsGoal.fromMap(rows.single);
        final held = goal.currentAmountMinorUnits;
        if (held > 0) {
          if (returnToAccountId == null) {
            throw StateError('Choose an account to receive the saved money before deleting this goal.');
          }
          await _moveToAccount(txn, returnToAccountId, held);
          await _insertEntry(txn,
              accountId: returnToAccountId,
              type: 'income',
              title: 'Goal closed: ${goal.name}',
              note: 'Returned from savings goal "${goal.name}" when it was deleted.',
              minor: held,
              kind: LedgerRules.goalRefund,
              ownerId: id,
              now: now);
        }
        return txn.delete('savings_goal', where: 'id = ?', whereArgs: [id]);
      });
    } catch (e) {
      if (e is StateError) rethrow;
      throw Exception('SavingsGoalDao.deleteSavingsGoal failed: $e');
    }
  }

  /// Moves [amountMinor] from an active account into the goal.
  Future<void> contribute(
      {required int goalId, required int fromAccountId, required int amountMinor, DateTime? now}) {
    return _run((txn) async {
      if (amountMinor <= 0) throw StateError('Enter an amount above zero.');
      final goal = await _goal(txn, goalId);
      await _moveToAccount(txn, fromAccountId, -amountMinor);
      await _addToGoal(txn, goalId, amountMinor);
      await _insertEntry(txn,
          accountId: fromAccountId,
          type: 'expense',
          title: 'Savings: ${goal.name}',
          note: 'Contribution to savings goal "${goal.name}".',
          minor: amountMinor,
          kind: LedgerRules.goalContribution,
          ownerId: goalId,
          now: now);
    });
  }

  /// Moves [amountMinor] from the goal to an active account. The limit is
  /// checked against the stored balance inside the transaction, so a repeated
  /// tap or a stale screen can never overdraw the goal.
  Future<void> withdraw(
      {required int goalId, required int toAccountId, required int amountMinor, DateTime? now}) {
    return _run((txn) async {
      if (amountMinor <= 0) throw StateError('Enter an amount above zero.');
      final goal = await _goal(txn, goalId);
      if (amountMinor > goal.currentAmountMinorUnits) {
        throw StateError('Cannot withdraw more than the goal holds.');
      }
      await _moveToAccount(txn, toAccountId, amountMinor);
      await _addToGoal(txn, goalId, -amountMinor);
      await _insertEntry(txn,
          accountId: toAccountId,
          type: 'income',
          title: 'Withdrawal: ${goal.name}',
          note: 'Withdrawal from savings goal "${goal.name}".',
          minor: amountMinor,
          kind: LedgerRules.goalWithdrawal,
          ownerId: goalId,
          now: now);
    });
  }

  /// Undoes one contribution or withdrawal: the account and the goal go back
  /// to what they were and the entry is removed, all in one transaction.
  Future<void> reverseEntry(int entryId) {
    return _run((txn) async {
      final rows = await txn.query('transaction_log', where: 'id = ?', whereArgs: [entryId]);
      if (rows.isEmpty) throw StateError('This entry was already undone.');
      final row = rows.single;
      final kind = row['entry_kind'] as String?;
      final ownerId = row['entry_owner_id'] as int?;
      if ((kind != LedgerRules.goalContribution && kind != LedgerRules.goalWithdrawal) ||
          ownerId == null) {
        throw StateError('This entry cannot be undone here.');
      }
      final goal = await _goal(txn, ownerId);
      final minor = row['amount_minor'] as int;
      final delta = kind == LedgerRules.goalContribution ? -minor : minor;
      if (goal.currentAmountMinorUnits + delta < 0) {
        throw StateError('The goal no longer holds this amount, so the contribution cannot be undone.');
      }
      await _addToGoal(txn, ownerId, delta);
      await TransactionDao().deleteOwnedEntry(txn, entryId);
    });
  }

  /// The contributions and withdrawals of a goal, newest first.
  Future<List<Map<String, Object?>>> entriesFor(int goalId) async {
    final db = await _dbProvider.database;
    return db.query('transaction_log',
        columns: ['id', 'date', 'amount_minor', 'type', 'entry_kind', 'account_id'],
        where: "entry_owner_id = ? AND entry_kind IN (?, ?)",
        whereArgs: [goalId, LedgerRules.goalContribution, LedgerRules.goalWithdrawal],
        orderBy: 'date DESC, id DESC');
  }

  Future<T> _run<T>(Future<T> Function(DatabaseExecutor txn) body) async {
    final db = await _dbProvider.database;
    return db.transaction((txn) => body(txn));
  }

  Future<SavingsGoal> _goal(DatabaseExecutor txn, int id) async {
    final rows = await txn.query('savings_goal', where: 'id = ?', whereArgs: [id]);
    if (rows.isEmpty) throw StateError('This savings goal no longer exists.');
    return SavingsGoal.fromMap(rows.single);
  }

  Future<void> _addToGoal(DatabaseExecutor txn, int id, int deltaMinor) async {
    await txn.rawUpdate(
      'UPDATE savings_goal SET current_amount = (current_amount_minor + ?) / 100.0, '
      'current_amount_minor = current_amount_minor + ? WHERE id = ?',
      [deltaMinor, deltaMinor, id],
    );
  }

  Future<void> _moveToAccount(DatabaseExecutor txn, int accountId, int deltaMinor) async {
    final updated = await txn.rawUpdate(
      'UPDATE account SET balance = (balance_minor + ?) / 100.0, balance_minor = balance_minor + ? '
      'WHERE id = ? AND is_archived = 0',
      [deltaMinor, deltaMinor, accountId],
    );
    if (updated != 1) throw StateError('Select an active account.');
  }

  Future<void> _insertEntry(
    DatabaseExecutor txn, {
    required int accountId,
    required String type,
    required String title,
    required String note,
    required int minor,
    required String kind,
    required int ownerId,
    DateTime? now,
  }) async {
    final at = now ?? DateTime.now();
    await txn.insert('transaction_log', {
      'account_id': accountId,
      'category_id': await CategoryRules.otherOrUncategorized(txn, type),
      'title': title,
      'amount': minor / 100,
      'amount_minor': minor,
      'type': type,
      'date': at.toIso8601String().substring(0, 10),
      'note': note,
      'recurrence': 'none',
      'is_private': 0,
      'created_at': at.toIso8601String(),
      'entry_kind': kind,
      'entry_owner_id': ownerId,
    });
  }

  Future<SavingsGoal?> getSavingsGoal(int id) async {
    try {
      final db = await _dbProvider.database;
      final maps = await db.query(
        'savings_goal',
        where: 'id = ?',
        whereArgs: [id],
      );
      if (maps.isEmpty) return null;
      return SavingsGoal.fromMap(maps.first);
    } catch (e) {
      throw Exception('SavingsGoalDao.getSavingsGoal failed: $e');
    }
  }

  Future<List<SavingsGoal>> getAllSavingsGoals() async {
    try {
      final db = await _dbProvider.database;
      final result = await db.query('savings_goal', orderBy: 'created_at DESC');
      return result.map<SavingsGoal>((json) => SavingsGoal.fromMap(json)).toList();
    } catch (e) {
      throw Exception('SavingsGoalDao.getAllSavingsGoals failed: $e');
    }
  }
}
