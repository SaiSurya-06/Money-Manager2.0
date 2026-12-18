import '../database.dart';
import '../../credit_cards/card_billing.dart';
import '../../../models/transaction.dart' as ledger;
import '../../../models/account.dart';
import 'package:sqflite/sqflite.dart';

class AccountDao {
  final AppDatabase _dbProvider = AppDatabase.instance;

  Future<Map<String, dynamic>> _filterToExistingColumns(
    DatabaseExecutor db,
    String table,
    Map<String, dynamic> map,
  ) async {
    try {
      final tableInfo = await db.rawQuery("PRAGMA table_info('$table')");
      if (tableInfo.isEmpty) return map;
      final columnNames = tableInfo.map((c) => c['name'] as String).toSet();
      final filtered = Map<String, dynamic>.from(map);
      filtered.removeWhere((key, _) => !columnNames.contains(key));
      return filtered;
    } catch (_) {
      return map;
    }
  }

  Future<int> insertAccount(Account account) async {
    try {
      final db = await _dbProvider.database;
      final map = account.toMap();
      if (account.billingConfiguration != null) {
        map['billing_configuration'] = account.billingConfiguration;
      }
      if (!map.containsKey('initial_balance_minor') ||
          map['initial_balance_minor'] == null) {
        map['initial_balance_minor'] = account.balanceMinorUnits;
        map['initial_balance'] = account.balance;
      }
      final safeMap = await _filterToExistingColumns(db, 'account', map);
      return await db.insert('account', safeMap);
    } catch (e) {
      throw Exception('AccountDao.insertAccount failed: $e');
    }
  }

  Future<int> updateAccount(
    Account account, {
    bool updateBalance = false,
    Account? billingPrevious,
  }) async {
    final db = await _dbProvider.database;
    return db.transaction((txn) async {
      final values = account.toMap()
        ..remove('initial_balance')
        ..remove('initial_balance_minor')
        ..remove('balance')
        ..remove('balance_minor');
      if (billingPrevious != null) {
        final rows = await txn
            .query('account', where: 'id = ?', whereArgs: [account.id]);
        if (rows.isEmpty) return 0;
        final saved = Account.fromMap(rows.single);
        if (saved.billingConfiguration !=
                billingPrevious.billingConfiguration ||
            saved.balanceMinorUnits != billingPrevious.balanceMinorUnits ||
            saved.isArchived != billingPrevious.isArchived ||
            saved.type != billingPrevious.type) {
          throw StateError(
              'The card changed while editing. Reopen it and review the billing split.');
        }
        final encoded = account.billingConfiguration;
        if (encoded != null && saved.billingConfiguration == null) {
          final config = BillingConfiguration.decode(encoded);
          final futureRows = await txn.query('transaction_log',
              where: 'date > ?', whereArgs: [billingDateKey(config.opened)]);
          final expected = CardBilling.initialOutstanding(
              updateBalance ? account : saved,
              futureRows.map(ledger.Transaction.fromMap),
              config.opened);
          if (config.initialOutstanding != expected) {
            throw StateError(
                'Transactions changed. Reopen the card and review the initial billing split.');
          }
        }
        values['billing_configuration'] = encoded;
      }
      if (updateBalance) {
        final id = account.id;
        if (id == null) throw ArgumentError('A saved account is required.');
        // Only this account's rows (and legacy rows whose note names it) can change its balance.
        final ledger = await txn.query('transaction_log',
            where: 'account_id = ? OR transfer_to_account_id = ? OR note LIKE ?',
            whereArgs: [id, id, '%$id%']);
        final net =
            AppDatabase.getNetTransactionsMinorForAccount(txn, id, ledger);
        final opening = account.balanceMinorUnits - net;
        values.addAll({
          'balance': account.balanceMinorUnits / 100,
          'balance_minor': account.balanceMinorUnits,
          'initial_balance': opening / 100,
          'initial_balance_minor': opening,
        });
      }
      final safeMap = await _filterToExistingColumns(txn, 'account', values);
      return txn
          .update('account', safeMap, where: 'id = ?', whereArgs: [account.id]);
    });
  }

  /// Checks the count of transactions associated with this account (both as primary and transfer target).
  Future<int> getTransactionCountForAccount(int accountId) async {
    try {
      final db = await _dbProvider.database;
      final result = await db.rawQuery(
        'SELECT COUNT(*) FROM transaction_log WHERE account_id = ? OR transfer_to_account_id = ?',
        [accountId, accountId],
      );
      return Sqflite.firstIntValue(result) ?? 0;
    } catch (e) {
      throw Exception('AccountDao.getTransactionCountForAccount failed: $e');
    }
  }

  /// Safe deletion: Throws [StateError] if the account has any associated transactions.
  Future<int> deleteAccount(int id) async {
    final txCount = await getTransactionCountForAccount(id);
    if (txCount > 0) {
      throw StateError(
          'Cannot permanently delete account with $txCount associated transactions. Archive the account instead to protect historical records.');
    }
    try {
      final db = await _dbProvider.database;
      return await db.delete(
        'account',
        where: 'id = ?',
        whereArgs: [id],
      );
    } catch (e) {
      throw Exception('AccountDao.deleteAccount failed: $e');
    }
  }

  /// Archives an account, preserving its records and balance while hiding it from transaction entry by default.
  Future<int> archiveAccount(int id) async {
    try {
      final db = await _dbProvider.database;
      return await db.update(
        'account',
        {
          'is_archived': 1,
          'archived_at': DateTime.now().toIso8601String(),
        },
        where: 'id = ?',
        whereArgs: [id],
      );
    } catch (e) {
      throw Exception('AccountDao.archiveAccount failed: $e');
    }
  }

  /// Restores an archived account back to active status.
  Future<int> restoreAccount(int id) async {
    try {
      final db = await _dbProvider.database;
      return await db.update(
        'account',
        {
          'is_archived': 0,
          'archived_at': null,
          'recurrence_resume_after': DateTime.now().toIso8601String().substring(0, 10),
        },
        where: 'id = ? AND is_archived = 1',
        whereArgs: [id],
      );
    } catch (e) {
      throw Exception('AccountDao.restoreAccount failed: $e');
    }
  }

  Future<Account?> getAccount(int id) async {
    try {
      final db = await _dbProvider.database;
      final maps = await db.query(
        'account',
        where: 'id = ?',
        whereArgs: [id],
      );

      if (maps.isEmpty) return null;
      return Account.fromMap(maps.first);
    } catch (e) {
      throw Exception('AccountDao.getAccount failed: $e');
    }
  }

  Future<List<Account>> getAllAccounts({bool includeArchived = true}) async {
    try {
      final db = await _dbProvider.database;
      final result = await db.query(
        'account',
        where: includeArchived ? null : 'is_archived = 0',
        orderBy: 'id ASC',
      );
      return result.map((json) => Account.fromMap(json)).toList();
    } catch (e) {
      throw Exception('AccountDao.getAllAccounts failed: $e');
    }
  }

  Future<List<int>> getActiveAccountOrder() async {
    final db = await _dbProvider.database;
    final rows = await db.query(
      'account',
      columns: ['id'],
      where: 'is_archived = 0 AND display_order IS NOT NULL',
      orderBy: 'display_order ASC, id ASC',
    );
    return rows.map((row) => row['id'] as int).toList();
  }

  Future<void> saveActiveAccountOrder(List<int> ids) async {
    final db = await _dbProvider.database;
    await db.transaction((txn) async {
      final rows = await txn.query(
        'account',
        columns: ['id'],
        where: 'is_archived = 0',
      );
      final activeIds = rows.map((row) => row['id'] as int).toSet();
      if (ids.length != activeIds.length ||
          ids.toSet().length != ids.length ||
          !activeIds.containsAll(ids)) {
        throw StateError('The active accounts changed. Open Reorder again.');
      }
      final batch = txn.batch();
      for (var index = 0; index < ids.length; index++) {
        batch.update('account', {'display_order': index},
            where: 'id = ?', whereArgs: [ids[index]]);
      }
      await batch.commit(noResult: true);
    });
  }

  Future<void> recalculateAllBalances() async {
    try {
      final db = await _dbProvider.database;
      await _dbProvider.recalculateAllBalances(db);
    } catch (e) {
      throw Exception('AccountDao.recalculateAllBalances failed: $e');
    }
  }

  Future<int> updateBalance(int accountId, double newBalance) async {
    try {
      final db = await _dbProvider.database;
      final minor = (newBalance * 100).round();
      return await db.rawUpdate(
        'UPDATE account SET balance = ?, balance_minor = ? WHERE id = ?',
        [newBalance, minor, accountId],
      );
    } catch (e) {
      throw Exception('AccountDao.updateBalance failed: $e');
    }
  }
}
