import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart' show DatabaseExecutor;

import '../database.dart';
import '../category_rules.dart';
import '../../analytics/recurrence_engine.dart';
import '../../../models/transaction.dart';

class TransactionDao {
  final AppDatabase _dbProvider = AppDatabase.instance;

  Future<int> insertTransaction(Transaction tx, {bool restoring = false}) async {
    final db = await _dbProvider.database;
    return db.transaction((txn) async {
      if (!restoring) return insertInTransaction(txn, tx);
      return _insertAndAdjust(txn, tx);
    });
  }

  Future<int> insertInTransaction(DatabaseExecutor txn, Transaction tx) async {
    await _validateAccounts(txn, tx);
    return _insertAndAdjust(txn, tx);
  }

  /// Internal transfers never carry an income/expense category. Every write
  /// path (form, bulk, import, recurrence, sync) funnels through here, so a
  /// caller-supplied category can never leak onto a transfer.
  Future<Transaction> _withTransferCategory(
      DatabaseExecutor txn, Transaction tx) async {
    if (tx.type != 'transfer') return tx;
    final transferId = await CategoryRules.transferCategoryIdIfSupported(txn);
    if (transferId == null ||
        (tx.categoryId == transferId && tx.subcategoryId == null)) {
      return tx;
    }
    return tx.copyWith(categoryId: transferId, subcategoryId: null);
  }

  Future<int> _insertAndAdjust(DatabaseExecutor txn, Transaction original) async {
    final tx = await _withTransferCategory(txn, original);
    final id = await txn.insert('transaction_log', tx.toMap());
    await _adjustBalances(txn, tx, 1);
    return id;
  }

  Future<List<int>> insertBatch(List<Transaction> transactions) async {
    final db = await _dbProvider.database;
    return db.transaction((txn) async => [
      for (final transaction in transactions)
        await insertInTransaction(txn, transaction),
    ]);
  }

  Future<bool> postDueRecurrences(DateTime today) async {
    final db = await _dbProvider.database;
    return db.transaction((txn) async {
      final templates = await txn.query(
        'transaction_log',
        where: "recurrence != 'none' AND parent_id IS NULL",
      );
      var posted = false;
      for (final row in templates) {
        final template = Transaction.fromMap(row);
        final templateId = template.id!;
        final source = await _accountState(txn, template.accountId);
        final destinationId = _balanceDestination(template);
        final destination = destinationId == null
            ? null
            : await _accountState(txn, destinationId);
        if (!_isActive(source) ||
            (destinationId != null && !_isActive(destination))) {
          continue;
        }
        final ruleResume = row['recurrence_resume_after'] as String?;
        final sourceResume = source?['recurrence_resume_after'] as String?;
        final destinationResume = destination?['recurrence_resume_after'] as String?;
        final postedRows = await txn.query(
          'transaction_log',
          columns: ['recurrence_scheduled_date'],
          where: 'recurrence_template_id = ?',
          whereArgs: [templateId],
        );
        final postedDates = postedRows
            .map((row) => row['recurrence_scheduled_date'] as String)
            .toSet();

        // Older builds recorded an identifying note, but used a drifting
        // schedule. Preserve their history through the last known posting.
        final legacyNote = 'Auto-posted recurring instance of "${template.title}".';
        final legacyRows = await txn.query(
          'transaction_log',
          columns: ['date'],
          where: "recurrence_template_id IS NULL AND recurrence = 'none' "
              'AND parent_id IS NULL AND note = ? AND account_id = ? '
              'AND category_id = ? AND amount_minor = ? AND type = ? AND date >= ?',
          whereArgs: [
            legacyNote, template.accountId, template.categoryId,
            template.amountMinorUnits, template.type, row['date'],
          ],
          orderBy: 'date DESC',
          limit: 1,
        );
        final legacyThrough =
            legacyRows.isEmpty ? null : legacyRows.single['date'] as String;

        for (final date in RecurrenceEngine.datesThrough(template, today)) {
          final scheduledDate = date.toIso8601String().substring(0, 10);
          if ((ruleResume != null && scheduledDate.compareTo(ruleResume) <= 0) ||
              (sourceResume != null && scheduledDate.compareTo(sourceResume) <= 0) ||
              (destinationResume != null && scheduledDate.compareTo(destinationResume) <= 0) ||
              postedDates.contains(scheduledDate) ||
              (legacyThrough != null && scheduledDate.compareTo(legacyThrough) <= 0)) {
            continue;
          }

          final entry = (await _withTransferCategory(txn, template)).copyWith(
            id: null,
            date: date,
            note: template.note ?? legacyNote,
            recurrence: 'none',
            recurrenceEndDate: null,
            createdAt: today,
          );
          await txn.insert('transaction_log', {
            ...entry.toMap(),
            'recurrence_template_id': templateId,
            'recurrence_scheduled_date': scheduledDate,
          });
          await _adjustBalances(txn, entry, 1);
          posted = true;
        }
      }
      return posted;
    });
  }

  Future<int> updateTransaction(Transaction newTx, Transaction oldTx) async {
    final db = await _dbProvider.database;
    return db.transaction((txn) => _updateInTransaction(txn, newTx, oldTx));
  }

  Future<void> updateBatch(
      List<Transaction> updated, List<Transaction> original) async {
    if (updated.length != original.length) {
      throw ArgumentError('Every edit must reference an original transaction.');
    }
    final db = await _dbProvider.database;
    await db.transaction((txn) async {
      for (var index = 0; index < original.length; index++) {
        if (await _updateInTransaction(txn, updated[index], original[index]) != 1) {
          throw StateError('A transaction no longer exists.');
        }
      }
    });
  }

  Future<int> _updateInTransaction(
      DatabaseExecutor txn, Transaction proposed, Transaction oldTx) async {
    final newTx = await _withTransferCategory(txn, proposed);
    if (newTx.id == null || newTx.id != oldTx.id) {
      throw ArgumentError('An edit must reference the same saved transaction.');
    }
    final saved = await _getTransaction(txn, newTx.id!);
    if (saved == null) return 0;

    // Compare the persisted representation so date-only fields and rounded
    // amounts are compared with the same precision as SQLite.
    if (!mapEquals(saved.toMap(), Transaction.fromMap(oldTx.toMap()).toMap())) {
      throw StateError('This transaction changed. Reopen it before editing.');
    }

    await _validateAccounts(txn, newTx, previous: saved);
    final updates = newTx.toMap();
    if (saved.recurrence != 'none' && newTx.recurrence != 'none') {
      final previousDestination = _balanceDestination(saved);
      final replacedArchivedSource = saved.accountId != newTx.accountId &&
          (await _accountState(txn, saved.accountId))?['is_archived'] == 1;
      final replacedArchivedDestination = previousDestination != null &&
          previousDestination != _balanceDestination(newTx) &&
          (await _accountState(txn, previousDestination))?['is_archived'] == 1;
      if (replacedArchivedSource || replacedArchivedDestination) {
        updates['recurrence_resume_after'] =
            DateTime.now().toIso8601String().substring(0, 10);
      }
    }
    final count = await txn.update(
      'transaction_log',
      updates,
      where: 'id = ?',
      whereArgs: [newTx.id],
    );
    if (count != 1) throw StateError('The transaction could not be updated.');
    await _adjustBalances(txn, saved, -1);
    await _adjustBalances(txn, newTx, 1);
    await _markMonthlyReportsOutdated(txn, [saved.date, newTx.date]);
    return count;
  }

  Future<int> deleteTransaction(Transaction tx) async {
    final id = tx.id;
    if (id == null) return 0;

    final db = await _dbProvider.database;
    return db.transaction((txn) => _deleteTransaction(txn, id));
  }

  Future<int> _deleteTransaction(DatabaseExecutor db, int id) async {
    final saved = await _getTransaction(db, id);
    if (saved == null) return 0;

    await db.delete('transaction_log', where: 'parent_id = ?', whereArgs: [id]);
    final count = await db.delete('transaction_log', where: 'id = ?', whereArgs: [id]);
    if (count != 1) throw StateError('The transaction could not be deleted.');
    await _adjustBalances(db, saved, -1);
    await _markMonthlyReportsOutdated(db, [saved.date]);
    return count;
  }

  Future<void> _markMonthlyReportsOutdated(
    DatabaseExecutor db, List<DateTime> dates,
  ) async {
    final tables = await db.rawQuery(
      "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'report_history'",
    );
    if (tables.isEmpty) return;
    final months = dates.map((date) => date.toIso8601String().substring(0, 7)).toSet();
    for (final month in months) {
      await db.update('report_history', {'file_size_bytes': 0},
          where: 'reporting_month = ?', whereArgs: [month]);
    }
  }

  Future<Map<String, Object?>?> _accountState(DatabaseExecutor db, int id) async {
    final rows = await db.query('account', where: 'id = ?', whereArgs: [id]);
    return rows.firstOrNull;
  }

  bool _isActive(Map<String, Object?>? row) =>
      row != null && row['is_archived'] != 1;

  int? _balanceDestination(Transaction tx) {
    if (tx.type != 'expense' && tx.type != 'transfer') return null;
    return tx.transferToAccountId ??
        (tx.type == 'expense'
            ? _parseCreditCardTargetAccountId(tx.note)
            : _parseDestAccountId(tx.note));
  }

  Future<void> _validateAccounts(
    DatabaseExecutor db,
    Transaction tx, {
    Transaction? previous,
  }) async {
    if (tx.accountId != previous?.accountId &&
        !_isActive(await _accountState(db, tx.accountId))) {
      throw StateError('Select an active transaction account.');
    }
    final destination = _balanceDestination(tx);
    if (destination == null) return;
    if (destination == _balanceDestination(previous ?? tx) &&
        previous != null && previous.type == tx.type) {
      return;
    }
    if (destination == tx.accountId) {
      throw StateError('Source and destination accounts must differ.');
    }
    final target = await _accountState(db, destination);
    if (!_isActive(target) ||
        (tx.type == 'expense' && target?['type'] != 'Credit Card')) {
      throw StateError('Select an eligible active destination account.');
    }
  }

  Future<void> _adjustBalances(
    DatabaseExecutor db,
    Transaction tx,
    int direction,
  ) async {
    // Split rows allocate the parent's amount across categories.
    if (tx.parentId != null) return;

    final amount = tx.amountMinorUnits * direction;
    switch (tx.type) {
      case 'income':
        await _adjustAccount(db, tx.accountId, amount);
        break;
      case 'expense':
      case 'transfer':
        await _adjustAccount(db, tx.accountId, -amount);
        final destination = _balanceDestination(tx);
        if (destination != null) {
          await _adjustAccount(db, destination, amount);
        }
        break;
    }
  }

  Future<void> _adjustAccount(DatabaseExecutor db, int id, int delta) async {
    await db.rawUpdate(
      'UPDATE account SET balance_minor = balance_minor + ?, '
      'balance = (balance_minor + ?) / 100.0 WHERE id = ?',
      [delta, delta, id],
    );
  }

  Future<Transaction?> getTransaction(int id) async {
    final db = await _dbProvider.database;
    return _getTransaction(db, id);
  }

  Future<Transaction?> _getTransaction(DatabaseExecutor db, int id) async {
    final rows = await db.query('transaction_log', where: 'id = ?', whereArgs: [id]);
    return rows.isEmpty ? null : Transaction.fromMap(rows.single);
  }

  Future<List<Transaction>> getAllTransactions() async {
    final db = await _dbProvider.database;
    final result = await db.query('transaction_log', orderBy: 'date DESC, id DESC');
    return result.map<Transaction>((json) => Transaction.fromMap(json)).toList();
  }

  Future<List<Transaction>> getTransactionsForAccount(int accountId) async {
    final db = await _dbProvider.database;
    final result = await db.query(
      'transaction_log',
      where: 'account_id = ?',
      whereArgs: [accountId],
      orderBy: 'date DESC, id DESC',
    );
    return result.map<Transaction>((json) => Transaction.fromMap(json)).toList();
  }

  Future<List<Transaction>> getTransactionsForCategory(int categoryId) async {
    final db = await _dbProvider.database;
    final result = await db.query(
      'transaction_log',
      where: 'category_id = ?',
      whereArgs: [categoryId],
      orderBy: 'date DESC, id DESC',
    );
    return result.map<Transaction>((json) => Transaction.fromMap(json)).toList();
  }

  Future<List<Transaction>> getTransactionsForMonth(String monthStr) async {
    final db = await _dbProvider.database;
    final result = await db.query(
      'transaction_log',
      where: "strftime('%Y-%m', date) = ?",
      whereArgs: [monthStr],
      orderBy: 'date DESC, id DESC',
    );
    return result.map<Transaction>((json) => Transaction.fromMap(json)).toList();
  }

  Future<void> bulkDeleteTransactions(List<Transaction> txs) async {
    final db = await _dbProvider.database;
    await db.transaction((txn) async {
      for (final id in txs.map((tx) => tx.id).whereType<int>().toSet()) {
        await _deleteTransaction(txn, id);
      }
    });
  }

  int? _parseDestAccountId(String? note) {
    if (note == null || note.trim().isEmpty) return null;
    final regExp = RegExp(r'Transfer to target account ID:\s*(\d+)', caseSensitive: false);
    final match = regExp.firstMatch(note);
    if (match != null) {
      return int.tryParse(match.group(1) ?? '');
    }
    return null;
  }

  int? _parseCreditCardTargetAccountId(String? note) {
    if (note == null || note.trim().isEmpty) return null;
    final regExp = RegExp(r'Credit Card payment to account ID:\s*(\d+)', caseSensitive: false);
    final match = regExp.firstMatch(note);
    if (match != null) {
      return int.tryParse(match.group(1) ?? '');
    }
    return null;
  }
}
