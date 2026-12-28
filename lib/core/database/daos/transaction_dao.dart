import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart' show DatabaseExecutor;

import '../database.dart';
import '../category_rules.dart';
import '../../finance/ledger_rules.dart';
import '../../analytics/recurrence_engine.dart';
import '../../../models/transaction.dart';
import '../../utils/money.dart';
import '../../utils/date_helpers.dart';

/// A deleted ledger entry kept exactly as stored (including recurrence link
/// columns and split parts) so Undo can put it back unchanged.
class DeletedEntry {
  final Map<String, Object?> row;
  final List<Map<String, Object?>> parts;
  const DeletedEntry(this.row, this.parts);
}

class TransactionDao {
  final AppDatabase _dbProvider = AppDatabase.instance;

  /// [splits] (categoryId + amount per part) are saved with the parent in one
  /// database transaction: all of it or none of it.
  Future<int> insertTransaction(Transaction tx,
      {bool restoring = false, List<Map<String, dynamic>>? splits}) async {
    final db = await _dbProvider.database;
    return db.transaction((txn) async {
      final id = restoring
          ? await _insertAndAdjust(txn, tx)
          : await insertInTransaction(txn, tx, requireDestination: true);
      if (splits != null && splits.isNotEmpty) {
        // Undo puts back what the user deleted, including an older split saved before this rule.
        await _replaceParts(txn, id, tx, splits, allowCardPayment: restoring);
      }
      return id;
    });
  }

  /// Replaces the parts of [parent]. Parts add up to the parent to the paisa and
  /// take type, date, account, privacy and budget flag from it.
  Future<void> _replaceParts(DatabaseExecutor txn, int parentId,
      Transaction parent, List<Map<String, dynamic>> splits,
      {bool allowCardPayment = false}) async {
    await txn.delete('transaction_log', where: 'parent_id = ?', whereArgs: [parentId]);
    if (splits.isEmpty) return;
    var sum = 0;
    for (final s in splits) {
      if (!allowCardPayment && await CategoryRules.isCardPaymentId(txn, s['categoryId'] as int)) {
        throw StateError('A split part cannot use Credit Card Payment; use the card payment flow.');
      }
      final minor = Money.fromMajorUnits(s['amount'] as double).minorUnits;
      if (minor <= 0) throw StateError('Every split part must be above zero.');
      sum += minor;
    }
    if (sum != parent.amountMinorUnits) {
      throw StateError('Split parts must add up to the transaction amount.');
    }
    for (final s in splits) {
      final part = Transaction(
        accountId: parent.accountId,
        categoryId: s['categoryId'] as int,
        title: '${parent.title} (Split)',
        amount: s['amount'] as double,
        type: parent.type,
        date: parent.date,
        note: s['note'] as String? ?? 'Split from "${parent.title}".',
        isPrivate: parent.isPrivate,
        tags: s['tags'] as String? ?? parent.tags,
        parentId: parentId,
        createdAt: DateTime.now(),
        isBudgetIncluded: parent.isBudgetIncluded,
      );
      await txn.insert('transaction_log', part.toMap());
    }
  }

  /// An income or expense row uses a category of its own kind (or one for both).
  Future<void> _requireCategoryFitsType(DatabaseExecutor txn, Transaction tx) async {
    if (tx.type == 'transfer') return;
    final rows = await txn.query('category', columns: ['type'], where: 'id = ?', whereArgs: [tx.categoryId]);
    if (rows.isEmpty) return; // the foreign key rejects a category that does not exist
    final type = rows.single['type'] as String;
    if (type != 'both' && type != 'person' && type != tx.type) {
      throw StateError('"${tx.title}" is ${tx.type}, but its category is for ${type == 'transfer' ? 'transfers' : type}. Choose a matching category.');
    }
  }

  /// [requireDestination] is set for entries typed in the app (form, bulk,
  /// Quick Log); imports keep their old, more lenient behaviour.
  Future<int> insertInTransaction(DatabaseExecutor txn, Transaction tx,
      {bool requireDestination = false}) async {
    await _validateAccounts(txn, tx);
    if (requireDestination) {
      _requireRecurrenceEndAfterStart(tx);
      await _requireDestination(txn, tx);
    }
    return _insertAndAdjust(txn, tx);
  }

  void _requireRecurrenceEndAfterStart(Transaction tx) {
    final end = tx.recurrenceEndDate;
    if (tx.recurrence == 'none' || end == null) return;
    if (DateTime(end.year, end.month, end.day).isBefore(DateTime(tx.date.year, tx.date.month, tx.date.day))) {
      throw StateError('The repeat end date cannot be before the start date.');
    }
  }

  /// A transfer or card payment always moves money between two accounts (#2).
  Future<void> _requireDestination(DatabaseExecutor txn, Transaction tx) async {
    if (_balanceDestination(tx) != null) return;
    if (tx.type == 'transfer') {
      throw StateError('A transfer needs a destination account.');
    }
    if (tx.type == 'expense' &&
        (await txn.rawQuery('PRAGMA table_info(category)')).any((c) => c['name'] == 'is_system')) {
      final card = await txn.query('category',
          columns: ['id'],
          where: 'id = ? AND is_system = 1 AND name = ?',
          whereArgs: [tx.categoryId, CategoryRules.cardPaymentName]);
      if (card.isNotEmpty) throw StateError('A credit card payment needs a card.');
    }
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
    return db.transaction((txn) async {
      final ids = <int>[];
      for (final transaction in transactions) {
        await _requireCategoryFitsType(txn, transaction);
        ids.add(await insertInTransaction(txn, transaction, requireDestination: true));
      }
      return ids;
    });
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
        // Older builds moved a daily rule's weekend dates onto weekdays, so those
        // days were never posted. Which of them the user wanted cannot be told, so a
        // daily rule only posts days after its latest posted day; nothing is back-filled.
        final dailyFloor = template.recurrence == 'daily' && postedDates.isNotEmpty
            ? postedDates.reduce((a, b) => a.compareTo(b) >= 0 ? a : b)
            : null;
        final templateParts = await txn.query('transaction_log',
            where: 'parent_id = ?', whereArgs: [templateId], orderBy: 'id ASC');

        for (final date in RecurrenceEngine.datesThrough(template, today)) {
          final scheduledDate = date.toIso8601String().substring(0, 10);
          if ((dailyFloor != null && scheduledDate.compareTo(dailyFloor) < 0) ||
              (ruleResume != null && scheduledDate.compareTo(ruleResume) <= 0) ||
              (sourceResume != null && scheduledDate.compareTo(sourceResume) <= 0) ||
              (destinationResume != null && scheduledDate.compareTo(destinationResume) <= 0) ||
              postedDates.contains(scheduledDate) ||
              _postedOnOldHoliday(template.recurrence, date, postedDates) ||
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
          final entryMap = entry.toMap();
          final copyId = await txn.insert('transaction_log', {
            ...entryMap,
            'recurrence_template_id': templateId,
            'recurrence_scheduled_date': scheduledDate,
          });
          // Each copy carries the same category split as its rule.
          for (final part in templateParts) {
            await txn.insert('transaction_log', {
              ...part,
              'id': null,
              'parent_id': copyId,
              'account_id': entry.accountId,
              'type': entry.type,
              'date': entryMap['date'],
              'created_at': entryMap['created_at'],
              'is_private': entryMap['is_private'],
              'is_budget_included': entryMap['is_budget_included'],
            });
          }
          await _adjustBalances(txn, entry, 1);
          posted = true;
        }
      }
      return posted;
    });
  }

  /// [splits] null keeps the existing parts; an empty list removes them.
  /// Older builds could post an occurrence on 1 January or 25 December. The
  /// corrected schedule moves it to a working day; do not post it a second time.
  bool _postedOnOldHoliday(String recurrence, DateTime date, Set<String> posted) {
    if (recurrence == 'daily') return false;
    return posted.any((iso) {
      final d = DateTime.parse(iso);
      final holiday = (d.month == 1 && d.day == 1) || (d.month == 12 && d.day == 25);
      return holiday && d.difference(date).inDays.abs() <= 3;
    });
  }

  /// Moves entries to [categoryId] in one database transaction. Only an active
  /// category that fits every selected entry is accepted, and split rows keep
  /// the categories chosen in their split (#49).
  Future<void> bulkChangeCategory(List<Transaction> txs, int categoryId) async {
    final db = await _dbProvider.database;
    await db.transaction((txn) async {
      final cat = await txn.query('category', where: 'id = ?', whereArgs: [categoryId]);
      if (cat.isEmpty || cat.single['is_archived'] == 1 || cat.single['type'] == 'transfer') {
        throw StateError('Choose an active income or expense category.');
      }
      if (await CategoryRules.isCardPaymentId(txn, categoryId)) {
        throw StateError('Credit Card Payment is only for card payments; use the card payment flow.');
      }
      final catType = cat.single['type'] as String;
      final targets = txs.where((tx) => tx.id != null && tx.type != 'transfer').toList();
      for (final tx in targets) {
        if (catType != 'both' && catType != 'person' && catType != tx.type) {
          throw StateError('That category does not fit ${tx.type} entries.');
        }
        final split = await txn.query('transaction_log',
            columns: ['id'],
            where: 'parent_id = ? OR (id = ? AND parent_id IS NOT NULL)',
            whereArgs: [tx.id, tx.id],
            limit: 1);
        if (split.isNotEmpty) {
          throw StateError('Split transactions keep the categories chosen in their split.');
        }
      }
      for (final tx in targets) {
        // The old subcategory belonged to the old category.
        await txn.update('transaction_log', {'category_id': categoryId, 'subcategory_id': null},
            where: 'id = ?', whereArgs: [tx.id]);
      }
      await _markMonthlyReportsOutdated(txn, [for (final tx in targets) tx.date]);
    });
  }

  /// Goal and debt entries moved a goal or debt balance too, so changing them
  /// from the ledger would count the money twice (#26). An entry is tied to its
  /// owner by the stored id; one from before schema 25 that could not be tied
  /// to an owner is matched by the name in its note. Entries whose goal or debt
  /// no longer exists are free again. Undo them from the goal or debt screen.
  Future<void> _refuseGoalOrDebtEntry(DatabaseExecutor txn, int id) async {
    final rows = await txn.query('transaction_log', where: 'id = ?', whereArgs: [id]);
    if (rows.isEmpty) return;
    final row = rows.single;
    final kind = row['entry_kind'] as String?;
    final ownerId = row['entry_owner_id'] as int?;
    final legacy = kind == null ? LedgerRules.parseOwnedEntry(row['note'] as String?) : null;
    if (kind == null && legacy == null) return;
    final byId = kind != null && ownerId != null;
    final isDebt = (kind ?? legacy!.kind) == LedgerRules.debtPayment;
    final owner = await txn.query(isDebt ? 'debt_loan' : 'savings_goal',
        columns: ['id', 'name'],
        where: byId ? 'id = ?' : 'name = ?',
        whereArgs: [byId ? ownerId : legacy?.name],
        limit: 1);
    if (owner.isEmpty) return;
    final name = owner.single['name'];
    throw LinkedEntryException(isDebt
        ? 'This is a payment towards "$name" and also changed that debt, so it cannot be edited or deleted here. Undo it from the debt screen.'
        : 'This entry belongs to the savings goal "$name", so it cannot be edited or deleted here. Undo it from the goal screen.');
  }

  /// Removes a goal or debt entry and restores the accounts it moved. The
  /// caller restores the goal or debt itself in the same transaction.
  Future<void> deleteOwnedEntry(DatabaseExecutor txn, int id) async {
    await _deleteTransaction(txn, id);
  }

  Future<int> updateTransaction(Transaction newTx, Transaction oldTx,
      {List<Map<String, dynamic>>? splits}) async {
    final db = await _dbProvider.database;
    return db.transaction((txn) async {
      final count = await _updateInTransaction(txn, newTx, oldTx, splits: splits);
      if (count == 1 && splits != null) {
        await _replaceParts(txn, newTx.id!, newTx, splits);
      }
      return count;
    });
  }

  Future<List<Transaction>> getParts(int parentId) async {
    final db = await _dbProvider.database;
    final rows = await db.query('transaction_log',
        where: 'parent_id = ?', whereArgs: [parentId], orderBy: 'id ASC');
    return rows.map(Transaction.fromMap).toList();
  }

  Future<void> updateBatch(
      List<Transaction> updated, List<Transaction> original) async {
    if (updated.length != original.length) {
      throw ArgumentError('Every edit must reference an original transaction.');
    }
    final db = await _dbProvider.database;
    await db.transaction((txn) async {
      for (var index = 0; index < original.length; index++) {
        // A saved entry that already breaks the rule can still be edited in other ways.
        if (updated[index].categoryId != original[index].categoryId ||
            updated[index].type != original[index].type) {
          await _requireCategoryFitsType(txn, updated[index]);
        }
        if (await _updateInTransaction(txn, updated[index], original[index]) != 1) {
          throw StateError('A transaction no longer exists.');
        }
      }
    });
  }

  Future<int> _updateInTransaction(
      DatabaseExecutor txn, Transaction proposed, Transaction oldTx,
      {List<Map<String, dynamic>>? splits}) async {
    final newTx = await _withTransferCategory(txn, proposed);
    if (newTx.id == null || newTx.id != oldTx.id) {
      throw ArgumentError('An edit must reference the same saved transaction.');
    }
    await _refuseGoalOrDebtEntry(txn, newTx.id!);
    final saved = await _getTransaction(txn, newTx.id!);
    if (saved == null) return 0;
    if (saved.parentId != null || newTx.parentId != saved.parentId) throw _partRefusal();
    // An older entry whose dates already disagree can still be edited in other ways.
    if (newTx.toMap()['date'] != saved.toMap()['date'] ||
        newTx.recurrenceEndDate != saved.recurrenceEndDate ||
        newTx.recurrence != saved.recurrence) {
      _requireRecurrenceEndAfterStart(newTx);
    }

    // Compare the persisted representation so date-only fields and rounded
    // amounts are compared with the same precision as SQLite.
    if (!mapEquals(saved.toMap(), Transaction.fromMap(oldTx.toMap()).toMap())) {
      throw StateError('This transaction changed. Reopen it before editing.');
    }
    // As on insert and bulk change: Credit Card Payment only on a payment into a card. An
    // older row that already breaks this can still be edited in other ways.
    final destination = _balanceDestination(newTx);
    if (destination == null &&
        (newTx.categoryId != saved.categoryId || newTx.type != saved.type ||
            _balanceDestination(saved) != null) &&
        await CategoryRules.isCardPaymentId(txn, newTx.categoryId)) {
      throw StateError('Credit Card Payment is only for card payments; use the card payment flow.');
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
    // Existing parts follow their parent; a changed amount needs a new split.
    if (splits == null) {
      final hasParts = (await txn.query('transaction_log',
              columns: ['id'], where: 'parent_id = ?', whereArgs: [newTx.id], limit: 1))
          .isNotEmpty;
      if (hasParts) {
        if (saved.amountMinorUnits != newTx.amountMinorUnits) {
          throw StateError('Edit the amount of a split transaction from its form.');
        }
        await txn.update(
            'transaction_log',
            {
              'type': newTx.type,
              'date': newTx.toMap()['date'],
              'account_id': newTx.accountId,
              'is_private': newTx.isPrivate ? 1 : 0,
              'is_budget_included': newTx.isBudgetIncluded ? 1 : 0,
            },
            where: 'parent_id = ?',
            whereArgs: [newTx.id]);
      }
    }
    await _markMonthlyReportsOutdated(txn, [saved.date, newTx.date]);
    return count;
  }

  Future<int> deleteTransaction(Transaction tx) async {
    final id = tx.id;
    if (id == null) return 0;

    final db = await _dbProvider.database;
    return db.transaction((txn) async {
      await _refuseGoalOrDebtEntry(txn, id);
      return _deleteTransaction(txn, id);
    });
  }

  /// Deletes an entry and returns it as stored, for Undo.
  Future<DeletedEntry?> deleteCapturing(int id) async {
    final db = await _dbProvider.database;
    return db.transaction((txn) async {
      final rows = await txn.query('transaction_log', where: 'id = ?', whereArgs: [id]);
      if (rows.isEmpty) return null;
      await _refuseGoalOrDebtEntry(txn, id);
      final parts = await txn.query('transaction_log',
          where: 'parent_id = ?', whereArgs: [id], orderBy: 'id ASC');
      await _deleteTransaction(txn, id);
      return DeletedEntry(Map.of(rows.single), parts.map(Map<String, Object?>.of).toList());
    });
  }

  /// Puts a deleted entry back with its original id, recurrence link and
  /// parts, in one database transaction.
  Future<int> restoreDeleted(DeletedEntry entry) async {
    final db = await _dbProvider.database;
    return db.transaction((txn) async {
      final id = await txn.insert('transaction_log', entry.row);
      for (final part in entry.parts) {
        await txn.insert('transaction_log', part);
      }
      await _adjustBalances(txn, Transaction.fromMap(entry.row), 1);
      await _markMonthlyReportsOutdated(txn, [Transaction.fromMap(entry.row).date]);
      return id;
    });
  }

  /// A split part only changes through its parent, so the parts always add up
  /// to the parent's amount.
  LinkedEntryException _partRefusal() => LinkedEntryException(
      'This is one part of a split transaction. Change or delete the whole transaction instead.');

  Future<int> _deleteTransaction(DatabaseExecutor db, int id) async {
    final saved = await _getTransaction(db, id);
    if (saved == null) return 0;
    if (saved.parentId != null) throw _partRefusal();

    // A deleted automatic occurrence must stay deleted: the rule skips every
    // date up to it (all earlier dates are already posted or skipped).
    final link = (await db.query('transaction_log', where: 'id = ?', whereArgs: [id])).single;
    var templateId = link['recurrence_template_id'] as int?;
    if (templateId == null && saved.recurrence == 'none' && saved.note != null &&
        saved.note!.startsWith('Auto-posted recurring instance of "')) {
      // Older builds posted without a link; find their rule the way posting does.
      final rules = await db.query('transaction_log',
          columns: ['id'],
          where: "recurrence != 'none' AND parent_id IS NULL AND account_id = ? "
              'AND category_id = ? AND amount_minor = ? AND type = ? AND title = ?',
          whereArgs: [saved.accountId, saved.categoryId, saved.amountMinorUnits, saved.type,
            saved.title],
          limit: 1);
      if (rules.isNotEmpty) templateId = rules.single['id'] as int;
    }
    if (templateId != null) {
      final scheduled = (link['recurrence_scheduled_date'] as String?) ??
          saved.toMap()['date'] as String;
      await db.rawUpdate(
          'UPDATE transaction_log SET recurrence_resume_after = ? '
          'WHERE id = ? AND (recurrence_resume_after IS NULL OR recurrence_resume_after < ?)',
          [scheduled, templateId, scheduled]);
    }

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
    final tables = {
      for (final row in await db.rawQuery("SELECT name FROM sqlite_master WHERE type = 'table' "
          "AND name IN ('report_history', 'monthly_report_catalog')"))
        row['name'],
    };
    final months = dates.map((date) => date.toIso8601String().substring(0, 7)).toSet();
    for (final month in months) {
      if (tables.contains('report_history')) {
        await db.update('report_history', {'file_size_bytes': 0},
            where: 'reporting_month = ?', whereArgs: [month]);
      }
      // The stored PDF pair no longer matches its month; the next generation makes a new one.
      if (tables.contains('monthly_report_catalog')) {
        await db.delete('monthly_report_catalog', where: 'reporting_month = ?', whereArgs: [month]);
      }
    }
  }

  Future<Map<String, Object?>?> _accountState(DatabaseExecutor db, int id) async {
    final rows = await db.query('account', where: 'id = ?', whereArgs: [id]);
    return rows.firstOrNull;
  }

  bool _isActive(Map<String, Object?>? row) =>
      row != null && row['is_archived'] != 1;

  int? _balanceDestination(Transaction tx) {
    return LedgerRules.destinationOf(tx.type, tx.transferToAccountId, tx.note);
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

  /// Every entry dated on or after the first day of [monthStr] ('yyyy-MM'), newest first.
  Future<List<Transaction>> getTransactionsFromMonth(String monthStr) async {
    final db = await _dbProvider.database;
    final result = await db.query(
      'transaction_log',
      where: 'date >= ?',
      whereArgs: [DateHelpers.monthRange(monthStr).first],
      orderBy: 'date DESC, id DESC',
    );
    return result.map<Transaction>((json) => Transaction.fromMap(json)).toList();
  }

  Future<List<Transaction>> getTransactionsForMonth(String monthStr) async {
    final db = await _dbProvider.database;
    final result = await db.query(
      'transaction_log',
      where: 'date >= ? AND date < ?',
      whereArgs: DateHelpers.monthRange(monthStr),
      orderBy: 'date DESC, id DESC',
    );
    return result.map<Transaction>((json) => Transaction.fromMap(json)).toList();
  }

  Future<void> bulkDeleteTransactions(List<Transaction> txs) async {
    final db = await _dbProvider.database;
    await db.transaction((txn) async {
      for (final id in txs.map((tx) => tx.id).whereType<int>().toSet()) {
        await _refuseGoalOrDebtEntry(txn, id);
        await _deleteTransaction(txn, id);
      }
    });
  }
}

class LinkedEntryException implements Exception {
  LinkedEntryException(this.message);
  final String message;
  @override
  String toString() => message;
}
