import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/core/database/database.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('F01: Upgrade from the version 12 schema', () {
    test('Production upgrade safely converts REAL to integer minor units and preserves data', () async {
      final db = await databaseFactory.openDatabase(inMemoryDatabasePath);

      // 1. Simulate existing v12 schema
      await db.execute('''
        CREATE TABLE account (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          name TEXT NOT NULL,
          type TEXT NOT NULL,
          balance REAL NOT NULL DEFAULT 0.0,
          icon TEXT NOT NULL,
          color TEXT NOT NULL,
          is_shared INTEGER NOT NULL DEFAULT 1,
          limit_amount REAL,
          created_at TEXT NOT NULL
        )
      ''');

      await db.execute('''
        CREATE TABLE transaction_log (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          account_id INTEGER NOT NULL,
          category_id INTEGER NOT NULL,
          title TEXT NOT NULL,
          amount REAL NOT NULL,
          type TEXT NOT NULL,
          date TEXT NOT NULL,
          note TEXT,
          recurrence TEXT NOT NULL DEFAULT 'none',
          recurrence_end_date TEXT,
          is_private INTEGER NOT NULL DEFAULT 0,
          tags TEXT NOT NULL DEFAULT '',
          parent_id INTEGER,
          transfer_to_account_id INTEGER,
          created_at TEXT NOT NULL,
          subcategory_id INTEGER
        )
      ''');

      await db.execute('''
        CREATE TABLE budget (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          category_id INTEGER NOT NULL,
          month TEXT NOT NULL,
          limit_amount REAL NOT NULL,
          recurrence TEXT NOT NULL DEFAULT 'monthly',
          group_name TEXT
        )
      ''');

      await db.execute('''
        CREATE TABLE category (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          name TEXT NOT NULL,
          icon TEXT NOT NULL,
          color TEXT NOT NULL,
          is_default INTEGER NOT NULL DEFAULT 0,
          type TEXT NOT NULL DEFAULT 'both',
          parent_id INTEGER,
          spending_limit REAL,
          dark_color TEXT
        )
      ''');

      // 2. Insert test records with REAL values
      await db.insert('account', {
        'name': 'HDFC Savings',
        'type': 'Bank',
        'balance': 15250.75,
        'icon': 'account_balance',
        'color': '#1E88E5',
        'is_shared': 1,
        'limit_amount': 50000.00,
        'created_at': '2026-01-01',
      });

      await db.insert('transaction_log', {
        'account_id': 1,
        'category_id': 1,
        'title': 'Salary',
        'amount': 25000.50,
        'type': 'income',
        'date': '2026-10-01',
        'created_at': '2026-10-01',
      });

      await db.insert('transaction_log', {
        'account_id': 1,
        'category_id': 2,
        'title': 'Rent',
        'amount': 9749.75,
        'type': 'expense',
        'date': '2026-10-02',
        'created_at': '2026-10-02',
      });

      await db.insert('budget', {
        'category_id': 2,
        'month': '2026-10',
        'limit_amount': 10000.00,
      });

      // Verify pre-migration counts
      final preAccounts = await db.query('account');
      final preTxs = await db.query('transaction_log');
      final preBudgets = await db.query('budget');

      expect(preAccounts.length, equals(1));
      expect(preTxs.length, equals(2));
      expect(preBudgets.length, equals(1));

      // 3. Run the production upgrade, not a copy of its SQL
      await AppDatabase.instance
          .upgradeDatabase(db, 12, AppDatabase.schemaVersion);

      // 4. Verification of migrated records
      final postAccounts = await db.query('account');
      final postTxs = await db.query('transaction_log');
      final postBudgets = await db.query('budget');

      expect(postAccounts.length, equals(1));
      expect(postTxs.length, equals(2));
      expect(postBudgets.length, equals(1));

      // Assert exact minor units
      expect(postAccounts.first['balance_minor'], equals(1525075));
      expect(postAccounts.first['limit_amount_minor'], equals(5000000));
      expect(postAccounts.first['is_archived'], equals(0));

      expect(postTxs[0]['amount_minor'], equals(2500050));
      expect(postTxs[0]['is_budget_included'], equals(1));

      expect(postTxs[1]['amount_minor'], equals(974975));
      expect(postTxs[1]['is_budget_included'], equals(1));

      expect(postBudgets.first['limit_amount_minor'], equals(1000000));

      // Reconciliation from the migrated rows themselves: opening + net of the
      // stored transactions must equal the stored balance, to the paisa. The
      // legacy balance (15250.75) already included both entries, so the opening is 0.
      final opening = postAccounts.first['initial_balance_minor'] as int;
      final net = postTxs.fold<int>(
          0, (sum, t) => sum + (t['type'] == 'income' ? 1 : -1) * (t['amount_minor'] as int));
      expect(opening, equals(0));
      expect(opening + net, equals(postAccounts.first['balance_minor']));

      await db.close();
    });
  });
}
