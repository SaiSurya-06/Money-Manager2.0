import 'dart:math' show max;

import 'package:sqflite/sqflite.dart' show DatabaseExecutor;

import '../database.dart';
import '../category_rules.dart';
import '../../finance/ledger_rules.dart';
import '../../../../models/debt_loan.dart';
import 'transaction_dao.dart';

class DebtLoanDao {
  final AppDatabase _dbProvider = AppDatabase.instance;

  Future<int> insertDebtLoan(DebtLoan dl) async {
    try {
      final db = await _dbProvider.database;
      return await db.insert('debt_loan', dl.toMap());
    } catch (e) {
      throw Exception('DebtLoanDao.insertDebtLoan failed: $e');
    }
  }

  Future<int> updateDebtLoan(DebtLoan dl) async {
    try {
      final db = await _dbProvider.database;
      return await db.transaction((txn) async {
        final old = await txn.query('debt_loan',
            columns: ['name'], where: 'id = ?', whereArgs: [dl.id]);
        final oldName = old.isEmpty ? null : old.single['name'] as String;
        final count = await txn.update('debt_loan', dl.toMap(),
            where: 'id = ?', whereArgs: [dl.id]);
        // Entries belong to the debt by id; their note and title show its new name.
        if (oldName != null && oldName != dl.name) {
          await txn.update('transaction_log',
              {'note': 'Payment towards debt/loan "${dl.name}".', 'title': 'Debt Payment: ${dl.name}'},
              where: 'entry_kind = ? AND entry_owner_id = ?',
              whereArgs: [LedgerRules.debtPayment, dl.id]);
        }
        return count;
      });
    } catch (e) {
      throw Exception('DebtLoanDao.updateDebtLoan failed: $e');
    }
  }

  Future<int> deleteDebtLoan(int id) async {
    try {
      final db = await _dbProvider.database;
      return await db.delete(
        'debt_loan',
        where: 'id = ?',
        whereArgs: [id],
      );
    } catch (e) {
      throw Exception('DebtLoanDao.deleteDebtLoan failed: $e');
    }
  }

  /// Pays [amountMinor] towards a debt from an active account. The balance and
  /// limit checks run inside the transaction, so a repeated tap cannot pay twice.
  /// A debt linked to an active account owes what that account owes, and the
  /// payment credits that account (a transfer, not spending). For any other debt
  /// [interestMinor] of the payment is the month's interest: it is saved as its
  /// own expense and only the rest lowers the debt. [date] is the day the entries
  /// are dated, today when it is not given.
  Future<void> recordPayment(
      {required int debtId,
      required int fromAccountId,
      required int amountMinor,
      int interestMinor = 0,
      DateTime? date,
      DateTime? now}) async {
    final db = await _dbProvider.database;
    await db.transaction((txn) async {
      final owed = await _debt(txn, debtId);
      final linked = owed.linkedAccountId == null
          ? const <Map<String, Object?>>[]
          : await txn.query('account',
              columns: ['balance_minor'],
              where: 'id = ? AND is_archived = 0',
              whereArgs: [owed.linkedAccountId]);
      final owedMinor =
          linked.isEmpty ? owed.balanceMinorUnits : max(0, -(linked.single['balance_minor'] as int));
      final principal = amountMinor - interestMinor;
      if (amountMinor <= 0 || interestMinor < 0 || principal < 0 || principal > owedMinor ||
          (linked.isNotEmpty && interestMinor > 0)) {
        throw StateError('A payment must be above zero and no more than the amount owed.');
      }
      await _moveAccount(txn, fromAccountId, -amountMinor);
      final newBalance = owedMinor - principal;
      await txn.rawUpdate(
        'UPDATE debt_loan SET balance = ?, balance_minor = ? WHERE id = ?',
        [newBalance / 100, newBalance, debtId],
      );
      // A linked debt is counted through its account, so the payment has to
      // reach that account. Otherwise it is money spent.
      int? target = owed.linkedAccountId;
      if (target != null) {
        if (target == fromAccountId) {
          throw StateError('Pay from a different account than the one this debt is linked to.');
        }
        try {
          await _moveAccount(txn, target, principal);
        } on StateError {
          target = null;
        }
      }
      final at = now ?? DateTime.now();
      final day = (date ?? at).toIso8601String().substring(0, 10);
      // A plain expense, so it is not tied to the debt: Undo of the payment keeps
      // it, and it can be edited or deleted like any other expense.
      if (interestMinor > 0) {
        await txn.insert('transaction_log', {
          'account_id': fromAccountId,
          'category_id': await CategoryRules.otherOrUncategorized(txn, 'expense'),
          'title': 'Debt Interest: ${owed.name}',
          'amount': interestMinor / 100,
          'amount_minor': interestMinor,
          'type': 'expense',
          'date': day,
          'note': 'Interest on debt/loan "${owed.name}".',
          'recurrence': 'none',
          'is_private': 0,
          'created_at': at.toIso8601String(),
        });
      }
      if (principal == 0) return; // an interest-only payment leaves the debt as it is
      await txn.insert('transaction_log', {
        'account_id': fromAccountId,
        if (target != null) 'transfer_to_account_id': target,
        'category_id': (target == null ? null : await CategoryRules.transferCategoryIdIfSupported(txn)) ??
            await CategoryRules.otherOrUncategorized(txn, 'expense'),
        'title': 'Debt Payment: ${owed.name}',
        'amount': principal / 100,
        'amount_minor': principal,
        'type': target == null ? 'expense' : 'transfer',
        'date': day,
        'note': 'Payment towards debt/loan "${owed.name}".',
        'recurrence': 'none',
        'is_private': 0,
        'created_at': at.toIso8601String(),
        'entry_kind': LedgerRules.debtPayment,
        'entry_owner_id': debtId,
      });
    });
  }

  /// Undoes one payment: the accounts it moved and the debt balance go back
  /// to what they were and the entry is removed, in one transaction.
  Future<void> reverseEntry(int entryId) async {
    final db = await _dbProvider.database;
    await db.transaction((txn) async {
      final rows = await txn.query('transaction_log', where: 'id = ?', whereArgs: [entryId]);
      if (rows.isEmpty) throw StateError('This payment was already undone.');
      final row = rows.single;
      final ownerId = row['entry_owner_id'] as int?;
      if (row['entry_kind'] != LedgerRules.debtPayment || ownerId == null) {
        throw StateError('This entry cannot be undone here.');
      }
      final debt = await _debt(txn, ownerId);
      final restored = debt.balanceMinorUnits + (row['amount_minor'] as int);
      await txn.rawUpdate(
        'UPDATE debt_loan SET balance = ?, balance_minor = ? WHERE id = ?',
        [restored / 100, restored, ownerId],
      );
      await TransactionDao().deleteOwnedEntry(txn, entryId);
    });
  }

  /// The payments recorded for a debt, newest first.
  Future<List<Map<String, Object?>>> entriesFor(int debtId) async {
    final db = await _dbProvider.database;
    return db.query('transaction_log',
        columns: ['id', 'date', 'amount_minor', 'type', 'entry_kind', 'account_id'],
        where: 'entry_owner_id = ? AND entry_kind = ?',
        whereArgs: [debtId, LedgerRules.debtPayment],
        orderBy: 'date DESC, id DESC');
  }

  Future<DebtLoan> _debt(DatabaseExecutor txn, int id) async {
    final rows = await txn.query('debt_loan', where: 'id = ?', whereArgs: [id]);
    if (rows.isEmpty) throw StateError('This debt no longer exists.');
    return DebtLoan.fromMap(rows.single);
  }

  Future<void> _moveAccount(DatabaseExecutor txn, int accountId, int deltaMinor) async {
    final updated = await txn.rawUpdate(
      'UPDATE account SET balance = (balance_minor + ?) / 100.0, balance_minor = balance_minor + ? '
      'WHERE id = ? AND is_archived = 0',
      [deltaMinor, deltaMinor, accountId],
    );
    if (updated != 1) throw StateError('Select an active account.');
  }

  Future<DebtLoan?> getDebtLoan(int id) async {
    try {
      final db = await _dbProvider.database;
      final maps = await db.query(
        'debt_loan',
        where: 'id = ?',
        whereArgs: [id],
      );
      if (maps.isEmpty) return null;
      return DebtLoan.fromMap(maps.first);
    } catch (e) {
      throw Exception('DebtLoanDao.getDebtLoan failed: $e');
    }
  }

  Future<List<DebtLoan>> getAllDebtLoans() async {
    try {
      final db = await _dbProvider.database;
      final result = await db.query('debt_loan', orderBy: 'created_at DESC');
      return result.map<DebtLoan>((json) => DebtLoan.fromMap(json)).toList();
    } catch (e) {
      throw Exception('DebtLoanDao.getAllDebtLoans failed: $e');
    }
  }
}
