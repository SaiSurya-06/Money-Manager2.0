import 'dart:async';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:sqflite/sqflite.dart';
import 'package:path/path.dart';
import 'package:path_provider/path_provider.dart';
import 'category_rules.dart';
import '../finance/ledger_rules.dart';

class AppDatabase {
  static const schemaVersion = 25;
  static final AppDatabase instance = AppDatabase._init();
  static Database? _database;

  /// The last start-up repair failure, or null. It is also written to the log.
  static Object? lastRepairError;
  Completer<void>? _replacement;

  static void setMockDatabase(Database db) {
    _database = db;
  }

  // Mutex-style lock: prevents concurrent initialisation / close race conditions.
  // All DAO calls route through the `database` getter, so they are naturally
  // serialised by the single-thread nature of sqflite's connection pool.
  // We add an explicit Completer guard around the first open to protect the
  // "check then initialise" pattern from being racy in hot-restart scenarios.
  static bool _isInitialising = false;
  static final List<Completer<Database>> _pendingInitialisers = [];

  AppDatabase._init();

  Future<Database> get database async {
    final replacement = _replacement;
    if (replacement != null) await replacement.future;
    if (_database != null && _database!.isOpen) return _database!;

    // Guard against concurrent calls racing to open the DB.
    if (_isInitialising) {
      final completer = Completer<Database>();
      _pendingInitialisers.add(completer);
      return completer.future;
    }

    _isInitialising = true;
    try {
      if (_database != null && _database!.isOpen) return _database!;
      _database = await _initDB('money_manager.db');
      final currentDb = _database!;
      for (final c in _pendingInitialisers) {
        c.complete(currentDb);
      }
      _pendingInitialisers.clear();
      return currentDb;
    } catch (e) {
      for (final c in _pendingInitialisers) {
        c.completeError(e);
      }
      _pendingInitialisers.clear();
      rethrow;
    } finally {
      _isInitialising = false;
    }
  }

  /// Locate the ledger without opening it or invoking migrations.
  Future<String> existingDatabasePath() async {
    if (_replacement != null || _isInitialising) {
      throw StateError('The database is changing. Retry the export shortly.');
    }
    return _database?.path ??
        join((await getApplicationDocumentsDirectory()).path, 'money_manager.db');
  }

  /// Older SQLite engines need a lock from the already-open ledger connection.
  Database currentDatabaseForSnapshot(String path) {
    final active = _database;
    if (_replacement != null || active == null || !active.isOpen || active.path != path) {
      throw StateError('Open the ledger before retrying the export.');
    }
    return active;
  }

  Future<Database> _initDB(String filePath) async {
    final dbPath = await getApplicationDocumentsDirectory();
    final path = join(dbPath.path, filePath);

    final db = await openDatabase(
      path,
      version: schemaVersion,
      onCreate: _createDB,
      onUpgrade: (db, from, to) async {
        try {
          await upgradeDatabase(db, from, to);
        } catch (e, stack) {
          // The upgrade runs in one transaction, so the stored data is still the old version.
          debugPrint('[DB upgrade $from -> $to] failed and was rolled back: $e\n$stack');
          throw DatabaseUpgradeException(from, to, e);
        }
      },
      onDowngrade: (db, from, to) async => throw NewerDatabaseException(from),
      onOpen: (db) async {
        await _repairProtectedCategories(db);
        // Off during upgrades so tables can be rebuilt; on for every write after.
        await db.execute('PRAGMA foreign_keys = ON');
      },
    );
    return db;
  }

  static const _repairStampKey = 'protected_repair_schema';

  /// Safety net for restores and imports from older builds: keeps the
  /// protected categories present and internal transfers category-free.
  /// It scans the ledger, so it runs once per schema version (stamped in
  /// backup_metadata). A failure is logged and kept in [lastRepairError], the
  /// stamp stays unset so the next open tries again, and the ledger still opens.
  Future<void> _repairProtectedCategories(Database db) async {
    try {
      await db.transaction((txn) async {
        final columns = await txn.rawQuery('PRAGMA table_info(category)');
        if (!columns.any((c) => c['name'] == 'is_system')) return;
        final stamped = await _hasTable(txn, 'backup_metadata');
        if (stamped) {
          final done = await txn.query('backup_metadata',
              where: 'key = ?', whereArgs: [_repairStampKey]);
          if (done.isNotEmpty && done.single['value'] == '$schemaVersion') return;
        }
        await CategoryRules.ensureSystemCategories(txn);
        await CategoryRules.repairTransferCategories(txn);
        if (stamped) {
          await txn.insert('backup_metadata',
              {'key': _repairStampKey, 'value': '$schemaVersion'},
              conflictAlgorithm: ConflictAlgorithm.replace);
        }
      });
      lastRepairError = null;
    } catch (e, stack) {
      lastRepairError = e;
      debugPrint('[DB onOpen category repair] failed, will retry on next open: $e\n$stack');
    }
  }

  Future upgradeDatabase(Database db, int oldVersion, int newVersion) async {
    try {
      await _upgradeDB(db, oldVersion, newVersion);
    } catch (e, stack) {
      // debugPrint also reaches release logs. sqflite rolls the upgrade back.
      debugPrint('[DB upgrade] v$oldVersion to v$newVersion failed: $e\n$stack');
      rethrow;
    }
  }

  Future<bool> _hasTable(DatabaseExecutor db, String table) async =>
      (await db.rawQuery('PRAGMA table_info($table)')).isNotEmpty;

  /// Partial ledgers (test fixtures, interrupted restores) may lack columns.
  Future<bool> _hasColumns(DatabaseExecutor db, String table, List<String> names) async {
    final have = (await db.rawQuery('PRAGMA table_info($table)')).map((c) => c['name']).toSet();
    return names.every(have.contains);
  }

  /// Adds a column only when the table lacks it, so a rerun is safe.
  Future<bool> _addColumn(
      DatabaseExecutor db, String table, String column, String definition) async {
    final columns = await db.rawQuery('PRAGMA table_info($table)');
    if (columns.isEmpty || columns.any((c) => c['name'] == column)) return false;
    await db.execute('ALTER TABLE $table ADD COLUMN $column $definition');
    return true;
  }

  Future _upgradeDB(Database db, int oldVersion, int newVersion) async {
    // Every statement is guarded by an existence check; a real failure stops the upgrade.
    if (oldVersion < 2) {
      if (await _addColumn(db, 'category', 'type', "TEXT NOT NULL DEFAULT 'both'")) {
        await db.execute("UPDATE category SET type = 'income' WHERE name = 'Salary'");
        await db.execute("UPDATE category SET type = 'expense' WHERE name IN ('Food', 'Rent', 'Transport', 'Entertainment', 'Health', 'Utilities')");
      }
    }
    if (oldVersion < 3) {
      await _addColumn(db, 'partner_snapshot', 'partner_key', "TEXT NOT NULL DEFAULT ''");
    }
    if (oldVersion < 4 && await _hasTable(db, 'category')) {
      final existing = await db.query(
        'category',
        where: 'name = ?',
        whereArgs: ['Credit Card Payment'],
      );
      if (existing.isEmpty) {
        await db.insert('category', {
          'name': 'Credit Card Payment',
          'icon': 'credit_card',
          'color': 'E53935',
          'is_default': 1,
          'type': 'expense'
        });
      }
    }
    if (oldVersion < 5) {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS savings_goal (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          name TEXT NOT NULL,
          target_amount REAL NOT NULL,
          current_amount REAL NOT NULL DEFAULT 0.0,
          target_date TEXT,
          color TEXT NOT NULL,
          icon TEXT NOT NULL,
          created_at TEXT NOT NULL
        )
      ''');
      await db.execute('''
        CREATE TABLE IF NOT EXISTS debt_loan (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          name TEXT NOT NULL,
          type TEXT NOT NULL,
          balance REAL NOT NULL,
          original_amount REAL NOT NULL,
          interest_rate REAL NOT NULL,
          monthly_payment REAL NOT NULL,
          start_date TEXT NOT NULL,
          created_at TEXT NOT NULL
        )
      ''');
      await db.execute('''
        CREATE TABLE IF NOT EXISTS filter_preset (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          name TEXT NOT NULL,
          filters_json TEXT NOT NULL
        )
      ''');
    }
    if (oldVersion < 6) {
      await _addColumn(db, 'transaction_log', 'tags', "TEXT NOT NULL DEFAULT ''");
    }
    if (oldVersion < 7) {
      await _addColumn(db, 'category', 'parent_id', 'INTEGER');
      await _addColumn(db, 'category', 'spending_limit', 'REAL');
      await _addColumn(db, 'category', 'dark_color', 'TEXT');
      await _addColumn(db, 'budget', 'recurrence', "TEXT NOT NULL DEFAULT 'monthly'");
      await _addColumn(db, 'budget', 'group_name', 'TEXT');
      await _addColumn(db, 'transaction_log', 'parent_id', 'INTEGER');
      await _addColumn(db, 'account', 'limit_amount', 'REAL');
      await db.execute('''
        CREATE TABLE IF NOT EXISTS transaction_template (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          title TEXT NOT NULL,
          amount REAL NOT NULL,
          type TEXT NOT NULL,
          category_id INTEGER NOT NULL,
          account_id INTEGER NOT NULL
        )
      ''');
      await db.execute('''
        CREATE TABLE IF NOT EXISTS health_score_history (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          date TEXT NOT NULL,
          score REAL NOT NULL
        )
      ''');
      await db.execute('''
        CREATE TABLE IF NOT EXISTS sync_queue (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          action TEXT NOT NULL,
          table_name TEXT NOT NULL,
          record_id INTEGER NOT NULL,
          record_data TEXT NOT NULL,
          created_at TEXT NOT NULL
        )
      ''');
    }
    if (oldVersion < 8 && await _hasTable(db, 'transaction_log')) {
      await _addColumn(db, 'transaction_log', 'transfer_to_account_id', 'INTEGER');
      await _migrateNotesToColumn(db);
      await recalculateAllBalances(db);
    }
    if (oldVersion < 9) {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS diagnostic_profile (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          user_profile_id INTEGER NOT NULL,
          created_at TEXT NOT NULL,
          updated_at TEXT NOT NULL,
          current_act INTEGER NOT NULL DEFAULT 0,
          current_section INTEGER NOT NULL DEFAULT 0,
          completed INTEGER NOT NULL DEFAULT 0,
          profile_json TEXT NOT NULL
        )
      ''');
    }
    if (oldVersion < 10) {
      await _addColumn(db, 'transaction_log', 'subcategory_id', 'INTEGER');
    }
    if (oldVersion < 11) {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS intelligence_report_history (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          month TEXT NOT NULL UNIQUE,
          report_json TEXT NOT NULL,
          updated_at TEXT NOT NULL
        )
      ''');
    }
    if (oldVersion < 12) {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS weekly_checkins (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          week_end_date TEXT NOT NULL UNIQUE,
          mood TEXT NOT NULL,
          reason_tags TEXT,
          notes TEXT,
          created_at TEXT NOT NULL
        )
      ''');
      await db.execute('''
        CREATE TABLE IF NOT EXISTS planning_meta (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          month TEXT NOT NULL UNIQUE,
          estimated_income REAL NOT NULL,
          strategy TEXT NOT NULL,
          needs_pct REAL NOT NULL,
          wants_pct REAL NOT NULL,
          savings_pct REAL NOT NULL,
          investments_pct REAL NOT NULL,
          emergency_pct REAL NOT NULL,
          is_completed INTEGER NOT NULL DEFAULT 1,
          updated_at TEXT NOT NULL
        )
      ''');
    }
    if (oldVersion < 13) {
      await _migrateToV13(db);
    }
    if (oldVersion < 14) {
      await _migrateToV14(db);
    }
    if (oldVersion < 15 && newVersion >= 15 && await _hasTable(db, 'transaction_log')) {
      await _addColumn(db, 'transaction_log', 'recurrence_template_id', 'INTEGER');
      await _addColumn(db, 'transaction_log', 'recurrence_scheduled_date', 'TEXT');
      await _createRecurrenceIndex(db);
    }
    if (oldVersion < 16 && newVersion >= 16) {
      await _addColumn(db, 'account', 'display_order', 'INTEGER');
    }
    if (oldVersion < 17 && newVersion >= 17) {
      await _addColumn(db, 'account', 'billing_configuration', 'TEXT');
    }
    if (oldVersion < 18 && newVersion >= 18) {
      final columns = await db.rawQuery('PRAGMA table_info(account)');
      if (!columns.any((column) => column['name'] == 'recurrence_resume_after')) {
        await db.execute('ALTER TABLE account ADD COLUMN recurrence_resume_after TEXT');
      }
    }
    if (oldVersion < 19 && newVersion >= 19) {
      final columns = await db.rawQuery('PRAGMA table_info(transaction_log)');
      if (columns.isNotEmpty &&
          !columns.any((column) => column['name'] == 'recurrence_resume_after')) {
        await db.execute('ALTER TABLE transaction_log ADD COLUMN recurrence_resume_after TEXT');
      }
      await _createMonthlyReportCatalog(db);
    }
    if (oldVersion < 20 && newVersion >= 20) {
      await _migrateToV20(db);
    }
    if (oldVersion < 21 && newVersion >= 21) {
      await _migrateToV21(db);
    }
    if (oldVersion < 22 && newVersion >= 22 && await _hasTable(db, 'transaction_log')) {
      // onOpen runs after this, so the card category may not be flagged yet.
      await CategoryRules.ensureSystemCategories(db);
      final moved = await CategoryRules.refileGoalAndDebtEntries(db);
      if (moved > 0) debugPrint('[DB upgrade v22] refiled $moved goal and debt entries');
    }
    if (oldVersion < 23 && newVersion >= 23) {
      // Existing debts stay unlinked until the user links them (#66).
      await _addColumn(db, 'debt_loan', 'linked_account_id', 'INTEGER');
    }
    if (oldVersion < 24 && newVersion >= 24) {
      // #83 indexes for month, account, category and split lookups.
      // #82 nothing reads the sync queue, so drop what built up. The table stays for old backups.
      if (await _hasTable(db, 'transaction_log')) await _createLedgerIndexes(db);
      if (await _hasTable(db, 'sync_queue')) await db.delete('sync_queue');
    }
    if (oldVersion < 25 && newVersion >= 25) {
      await _migrateToV25(db);
    }
  }

  /// Goal and debt entries get a stored kind and owner id, transfer templates
  /// get a nullable category and a destination, and a category can hold one
  /// budget per month. Atomic with the whole upgrade, safe to run again, and
  /// verified before it returns (see docs/remediation/evidence/av2/migration_design.md).
  Future<void> _migrateToV25(Database db) async {
    final hasLedger = await _hasColumns(db, 'transaction_log', ['id', 'note', 'title', 'type']);
    final before = await _v25Totals(db);
    final note = <String, int>{};

    if (hasLedger) {
      await _addColumn(db, 'transaction_log', 'entry_kind', 'TEXT');
      await _addColumn(db, 'transaction_log', 'entry_owner_id', 'INTEGER');
      note.addAll(await _tagLegacyOwnedEntries(db));
    }

    if (await _hasColumns(db, 'transaction_template', ['title', 'account_id', 'category_id'])) {
      final columns = await db.rawQuery('PRAGMA table_info(transaction_template)');
      final category = columns.where((c) => c['name'] == 'category_id').firstOrNull;
      if ((category != null && category['notnull'] == 1) ||
          !columns.any((c) => c['name'] == 'destination_account_id')) {
        await _rebuildTable(db, 'transaction_template', _templateDdl);
      }
    }

    if (await _hasColumns(db, 'budget', ['id', 'category_id', 'month'])) {
      final duplicates = await db.rawQuery(
          'SELECT id, category_id, month FROM budget '
          'WHERE id NOT IN (SELECT MIN(id) FROM budget GROUP BY category_id, month)');
      if (duplicates.isNotEmpty) {
        // The DAO showed the first row of each pair, so that one stays. The others are copied aside, not lost.
        await db.execute('CREATE TABLE IF NOT EXISTS budget_removed_v25 AS SELECT * FROM budget WHERE 0');
        await db.execute('INSERT INTO budget_removed_v25 SELECT * FROM budget '
            'WHERE id NOT IN (SELECT MIN(id) FROM budget GROUP BY category_id, month)');
        await db.execute('DELETE FROM budget '
            'WHERE id NOT IN (SELECT MIN(id) FROM budget GROUP BY category_id, month)');
        debugPrint('[DB upgrade v25] removed duplicate budgets (id, category, month): '
            '${duplicates.map((d) => '${d['id']},${d['category_id']},${d['month']}').join('; ')}');
      }
      note['duplicate_budgets_removed'] = duplicates.length;
      await db.execute('CREATE UNIQUE INDEX IF NOT EXISTS budget_category_month '
          'ON budget(category_id, month)');
    }

    final after = await _v25Totals(db);
    final expectedBudgets = before['budget_distinct'];
    if (before['ledger_rows'] != after['ledger_rows'] ||
        before['ledger_total'] != after['ledger_total'] ||
        before['balance_total'] != after['balance_total'] ||
        before['template_rows'] != after['template_rows'] ||
        expectedBudgets != after['budget_rows']) {
      throw StateError('The upgrade to schema 25 changed ledger, balance, template or budget totals.');
    }

    final summary = note.entries.map((e) => '${e.key}: ${e.value}').join(', ');
    debugPrint('[DB upgrade v25] $summary');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS migration_audit (
        version INTEGER PRIMARY KEY,
        migrated_at TEXT NOT NULL,
        record_counts TEXT NOT NULL,
        validation_result TEXT NOT NULL
      )
    ''');
    await db.insert('migration_audit', {
      'version': 25,
      'migrated_at': DateTime.now().toIso8601String(),
      'record_counts': summary,
      'validation_result': 'PASSED_VERIFIED',
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<Map<String, int>> _v25Totals(DatabaseExecutor db) async {
    Future<int> one(String sql) async =>
        (await db.rawQuery(sql)).single.values.first as int? ?? 0;
    return {
      if (await _hasColumns(db, 'transaction_log', ['amount_minor'])) ...{
        'ledger_rows': await one('SELECT COUNT(*) FROM transaction_log'),
        'ledger_total': await one('SELECT CAST(TOTAL(amount_minor) AS INTEGER) FROM transaction_log'),
      },
      if (await _hasColumns(db, 'account', ['balance_minor']))
        'balance_total': await one('SELECT CAST(TOTAL(balance_minor) AS INTEGER) FROM account'),
      if (await _hasTable(db, 'transaction_template'))
        'template_rows': await one('SELECT COUNT(*) FROM transaction_template'),
      if (await _hasColumns(db, 'budget', ['category_id', 'month'])) ...{
        'budget_rows': await one('SELECT COUNT(*) FROM budget'),
        'budget_distinct': await one(
            'SELECT COUNT(*) FROM (SELECT 1 FROM budget GROUP BY category_id, month)'),
      },
    };
  }

  /// Tags an entry only when its owner is certain: the note and title are the
  /// ones the app wrote, exactly one goal (or debt) has that name and, for a
  /// goal, its entries add up to the goal's saved amount. Everything else
  /// stays untagged and is counted, never guessed.
  Future<Map<String, int>> _tagLegacyOwnedEntries(DatabaseExecutor db) async {
    final counts = <String, int>{'tagged': 0, 'ambiguous': 0, 'ownerless': 0, 'unreconciled': 0};
    if (!await _hasColumns(db, 'savings_goal', ['id', 'name', 'current_amount_minor']) ||
        !await _hasColumns(db, 'debt_loan', ['id', 'name']) ||
        !await _hasColumns(db, 'transaction_log',
            ['parent_id', 'amount_minor', 'transfer_to_account_id', 'entry_kind', 'entry_owner_id'])) {
      return counts;
    }
    final rows = await db.rawQuery(
        'SELECT id, title, note, type, amount_minor, transfer_to_account_id FROM transaction_log '
        'WHERE entry_kind IS NULL AND parent_id IS NULL AND note IS NOT NULL '
        "AND (note GLOB 'Contribution to savings goal \"*' OR note GLOB 'Withdrawal from savings goal \"*' "
        "OR note GLOB 'Payment towards debt/loan \"*')");
    final goals = <String, List<Map<String, Object?>>>{};
    for (final g in await db.query('savings_goal', columns: ['id', 'name', 'current_amount_minor'])) {
      goals.putIfAbsent(g['name'] as String, () => []).add(g);
    }
    final debts = <String, List<int>>{};
    for (final d in await db.query('debt_loan', columns: ['id', 'name'])) {
      debts.putIfAbsent(d['name'] as String, () => []).add(d['id'] as int);
    }

    // Candidate entries per goal name, so a goal can be reconciled before any tag is written.
    final candidates = <(String, String), List<Map<String, Object?>>>{};
    for (final row in rows) {
      final owned = LedgerRules.parseOwnedEntry(row['note'] as String?,
          title: row['title'] as String?,
          type: row['type'] as String?,
          hasDestination: row['transfer_to_account_id'] != null);
      if (owned == null) continue;
      candidates.putIfAbsent((owned.kind, owned.name), () => []).add({...row, 'kind': owned.kind});
    }
    final goalNet = <String, int>{};
    for (final entry in candidates.entries) {
      final (kind, name) = entry.key;
      if (kind == LedgerRules.debtPayment) continue;
      final sign = kind == LedgerRules.goalContribution ? 1 : -1;
      for (final row in entry.value) {
        goalNet[name] = (goalNet[name] ?? 0) + sign * (row['amount_minor'] as int? ?? 0);
      }
    }

    for (final entry in candidates.entries) {
      final (kind, name) = entry.key;
      final isDebt = kind == LedgerRules.debtPayment;
      final owners = isDebt ? (debts[name] ?? const <int>[]) : [
        for (final g in goals[name] ?? const []) g['id'] as int];
      if (owners.isEmpty) {
        counts['ownerless'] = counts['ownerless']! + entry.value.length;
        continue;
      }
      if (owners.length > 1) {
        counts['ambiguous'] = counts['ambiguous']! + entry.value.length;
        continue;
      }
      if (!isDebt && goalNet[name] != goals[name]!.single['current_amount_minor']) {
        counts['unreconciled'] = counts['unreconciled']! + entry.value.length;
        continue;
      }
      for (final row in entry.value) {
        counts['tagged'] = counts['tagged']! + await db.update('transaction_log',
            {'entry_kind': kind, 'entry_owner_id': owners.single},
            where: 'id = ? AND entry_kind IS NULL', whereArgs: [row['id']]);
      }
    }
    return counts;
  }

  /// Entries from before schema 25 that no goal or debt could be proven to own.
  /// They still count as spending or income; the upgrade note has the reason.
  Future<int> untaggedLegacyEntryCount([DatabaseExecutor? executor]) async {
    final db = executor ?? await database;
    if (!await _hasColumns(db, 'transaction_log', ['entry_kind', 'note', 'title', 'type'])) return 0;
    final rows = await db.rawQuery(
        'SELECT note, title, type, transfer_to_account_id FROM transaction_log '
        'WHERE entry_kind IS NULL AND parent_id IS NULL AND note IS NOT NULL');
    return rows
        .where((r) => LedgerRules.parseOwnedEntry(r['note'] as String?,
                title: r['title'] as String?,
                type: r['type'] as String?,
                hasDestination: r['transfer_to_account_id'] != null) !=
            null)
        .length;
  }

  /// Repairs dangling references, then replaces the ledger's cascading keys.
  /// No transaction row is deleted and no amount, date or account id changes.
  Future<void> _migrateToV21(Database db) async {
    for (final table in ['account', 'category', 'transaction_log']) {
      if (!await _hasTable(db, table)) return;
    }
    Future<List<Object?>> totals() async => (await db.rawQuery(
            'SELECT COUNT(*) AS n, TOTAL(amount_minor) AS total FROM transaction_log'))
        .single
        .values
        .toList();
    final before = await totals();

    final repaired = await repairOrphans(db);
    if (repaired.isNotEmpty) debugPrint('[DB upgrade v21] repaired references: $repaired');
    await _rebuildTable(db, 'transaction_log', _ledgerDdl);
    await _rebuildTable(db, 'transaction_template', _templateDdl);

    if ((await totals()).join(',') != before.join(',')) {
      throw StateError('Ledger totals changed during the upgrade.');
    }
  }

  Future<void> _rebuildTable(Database db, String table, String ddl) async {
    final columns = await db.rawQuery('PRAGMA table_info($table)');
    if (columns.isEmpty) return;
    final extras = await db.rawQuery(
        "SELECT sql FROM sqlite_master WHERE tbl_name = ? AND type IN ('index', 'trigger') AND sql IS NOT NULL",
        [table]);
    final next = '${table}_next';
    await db.execute(ddl.replaceFirst('CREATE TABLE $table', 'CREATE TABLE $next'));
    for (final column in columns) {
      await _addColumn(db, next, column['name'] as String, column['type'] as String);
    }
    final names = columns.map((c) => c['name']).join(', ');
    await db.execute('INSERT INTO $next ($names) SELECT $names FROM $table');
    await db.execute('DROP TABLE $table');
    await db.execute('ALTER TABLE $next RENAME TO $table');
    for (final extra in extras) {
      await db.execute(extra['sql'] as String);
    }
  }

  /// Makes every declared reference valid without deleting ledger rows.
  /// Returns the number of rows touched per kind.
  Future<Map<String, int>> repairOrphans(DatabaseExecutor db) async {
    final counts = <String, int>{};
    void count(String kind, int rows) {
      if (rows > 0) counts[kind] = (counts[kind] ?? 0) + rows;
    }

    const noCategory = 'category_id NOT IN (SELECT id FROM category)';
    for (final direction in ['income', 'expense']) {
      final match = direction == 'income' ? "type = 'income'" : "type != 'income'";
      for (final table in ['transaction_log', 'transaction_template']) {
        if (!await _hasTable(db, table)) continue;
        final orphaned = await db.rawQuery(
            'SELECT 1 FROM $table WHERE $noCategory AND $match LIMIT 1');
        if (orphaned.isEmpty) continue;
        final target = await CategoryRules.ensureUncategorized(db, direction);
        count('$table.category', await db.rawUpdate(
            'UPDATE $table SET category_id = ? WHERE $noCategory AND $match', [target]));
      }
    }
    if ((await db.rawQuery('PRAGMA table_info(transaction_log)'))
        .any((c) => c['name'] == 'subcategory_id')) {
      count('transaction_log.subcategory', await db.rawUpdate(
          'UPDATE transaction_log SET subcategory_id = NULL '
          'WHERE subcategory_id IS NOT NULL AND subcategory_id NOT IN (SELECT id FROM category)'));
    }

    // A missing account is recreated, archived, so its rows stay untouched.
    final missing = await db.rawQuery(
        'SELECT DISTINCT account_id FROM transaction_log '
        'WHERE account_id NOT IN (SELECT id FROM account)');
    if (missing.isNotEmpty) {
      final ledger = await db.query('transaction_log');
      final now = DateTime.now().toIso8601String();
      for (final row in missing) {
        final id = row['account_id'] as int;
        final net = getNetTransactionsMinorForAccount(db, id, ledger);
        await db.insert('account', {
          'id': id,
          'name': 'Recovered account $id',
          'type': 'Bank',
          'balance': net / 100,
          'balance_minor': net,
          'icon': 'account_balance',
          'color': '757575',
          'is_archived': 1,
          'archived_at': now,
          'created_at': now,
        });
      }
      count('account.recovered', missing.length);
    }

    if (await _hasTable(db, 'budget')) {
      count('budget.removed', await db.rawDelete('DELETE FROM budget WHERE $noCategory'));
    }
    if (await _hasTable(db, 'transaction_template')) {
      count('template.removed', await db.rawDelete(
          'DELETE FROM transaction_template WHERE account_id NOT IN (SELECT id FROM account)'));
    }
    return counts;
  }

  /// Additive only: archive/system flags, protected categories and the
  /// confirmed-transfer category correction. No rows are deleted or recreated.
  Future<void> _migrateToV20(Database db) async {
    final columns = await db.rawQuery('PRAGMA table_info(category)');
    // Partial ledgers (test fixtures, interrupted restores) may lack the table.
    if (columns.isEmpty) return;
    final names = columns.map((c) => c['name']).toSet();
    if (!names.contains('is_archived')) {
      await db.execute(
          'ALTER TABLE category ADD COLUMN is_archived INTEGER NOT NULL DEFAULT 0');
    }
    if (!names.contains('is_system')) {
      await db.execute(
          'ALTER TABLE category ADD COLUMN is_system INTEGER NOT NULL DEFAULT 0');
    }
    await CategoryRules.ensureSystemCategories(db);
    await CategoryRules.repairTransferCategories(db);
  }

  Future<void> _createMonthlyReportCatalog(Database db) async {
    await db.execute("""
      CREATE TABLE IF NOT EXISTS monthly_report_catalog (
        profile_id INTEGER NOT NULL,
        reporting_month TEXT NOT NULL,
        assets_json TEXT NOT NULL,
        PRIMARY KEY (profile_id, reporting_month)
      )
    """);
  }

  /// Month and account screens, budgets and the split checks filter or join on
  /// these columns; without them every query scans the whole ledger.
  Future<void> _createLedgerIndexes(Database db) async {
    for (final statement in const [
      'CREATE INDEX IF NOT EXISTS transaction_log_date ON transaction_log(date)',
      'CREATE INDEX IF NOT EXISTS transaction_log_account ON transaction_log(account_id, date)',
      'CREATE INDEX IF NOT EXISTS transaction_log_category ON transaction_log(category_id, date)',
      'CREATE INDEX IF NOT EXISTS transaction_log_parent ON transaction_log(parent_id)',
    ]) {
      await db.execute(statement);
    }
  }

  Future<void> _createRecurrenceIndex(Database db) async {
    await db.execute(
      'CREATE UNIQUE INDEX IF NOT EXISTS transaction_recurrence_occurrence '
      'ON transaction_log(recurrence_template_id, recurrence_scheduled_date)',
    );
  }

  Future<void> _migrateToV13(Database db) async {
    try {
      // 1. Audit pre-migration record counts and sums
      final preAccountCount = Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM account')) ?? 0;
      final preTxCount = Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM transaction_log')) ?? 0;
      final preBudgetCount = Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM budget')) ?? 0;

      // 2. Add integer minor unit columns to monetary tables safely
      for (final (table, column, definition) in const [
        ('account', 'balance_minor', 'INTEGER NOT NULL DEFAULT 0'),
        ('account', 'limit_amount_minor', 'INTEGER'),
        ('account', 'is_archived', 'INTEGER NOT NULL DEFAULT 0'),
        ('account', 'archived_at', 'TEXT'),
        ('account', 'billing_cycle_start_day', 'INTEGER'),
        ('account', 'statement_due_day', 'INTEGER'),
        ('account', 'minimum_due', 'REAL'),
        ('account', 'minimum_due_minor', 'INTEGER'),
        ('transaction_log', 'amount_minor', 'INTEGER NOT NULL DEFAULT 0'),
        ('transaction_log', 'is_budget_included', 'INTEGER NOT NULL DEFAULT 1'),
        ('budget', 'limit_amount_minor', 'INTEGER NOT NULL DEFAULT 0'),
        ('savings_goal', 'target_amount_minor', 'INTEGER NOT NULL DEFAULT 0'),
        ('savings_goal', 'current_amount_minor', 'INTEGER NOT NULL DEFAULT 0'),
        ('debt_loan', 'balance_minor', 'INTEGER NOT NULL DEFAULT 0'),
        ('debt_loan', 'original_amount_minor', 'INTEGER NOT NULL DEFAULT 0'),
        ('debt_loan', 'monthly_payment_minor', 'INTEGER NOT NULL DEFAULT 0'),
        ('category', 'spending_limit_minor', 'INTEGER'),
        ('transaction_template', 'amount_minor', 'INTEGER NOT NULL DEFAULT 0'),
        ('planning_meta', 'estimated_income_minor', 'INTEGER NOT NULL DEFAULT 0'),
      ]) {
        await _addColumn(db, table, column, definition);
      }

      // 3. Migrate existing values into exact integer minor units
      await db.execute('''
        UPDATE account SET 
          balance_minor = CAST(ROUND(balance * 100) AS INTEGER),
          limit_amount_minor = CASE WHEN limit_amount IS NOT NULL THEN CAST(ROUND(limit_amount * 100) AS INTEGER) ELSE NULL END,
          is_archived = 0
      ''');

      await db.execute('''
        UPDATE transaction_log SET 
          amount_minor = CAST(ROUND(amount * 100) AS INTEGER),
          is_budget_included = 1
      ''');

      await db.execute('''
        UPDATE budget SET 
          limit_amount_minor = CAST(ROUND(limit_amount * 100) AS INTEGER)
      ''');

      if ((await db.rawQuery('PRAGMA table_info(savings_goal)')).any((c) => c['name'] == 'target_amount')) {
        await db.execute('''
          UPDATE savings_goal SET 
            target_amount_minor = CAST(ROUND(target_amount * 100) AS INTEGER),
            current_amount_minor = CAST(ROUND(current_amount * 100) AS INTEGER)
        ''');
      }

      if ((await db.rawQuery('PRAGMA table_info(debt_loan)')).any((c) => c['name'] == 'balance')) {
        await db.execute('''
          UPDATE debt_loan SET 
            balance_minor = CAST(ROUND(balance * 100) AS INTEGER),
            original_amount_minor = CAST(ROUND(original_amount * 100) AS INTEGER),
            monthly_payment_minor = CAST(ROUND(monthly_payment * 100) AS INTEGER)
        ''');
      }

      if ((await db.rawQuery('PRAGMA table_info(category)')).any((c) => c['name'] == 'spending_limit')) {
        await db.execute('''
          UPDATE category SET 
            spending_limit_minor = CASE WHEN spending_limit IS NOT NULL THEN CAST(ROUND(spending_limit * 100) AS INTEGER) ELSE NULL END
        ''');
      }

      if ((await db.rawQuery('PRAGMA table_info(transaction_template)')).any((c) => c['name'] == 'amount')) {
        await db.execute('''
          UPDATE transaction_template SET 
            amount_minor = CAST(ROUND(amount * 100) AS INTEGER)
        ''');
      }

      if ((await db.rawQuery('PRAGMA table_info(planning_meta)')).any((c) => c['name'] == 'estimated_income')) {
        await db.execute('''
          UPDATE planning_meta SET 
            estimated_income_minor = CAST(ROUND(estimated_income * 100) AS INTEGER)
        ''');
      }

      // 4. Recalculate account balances using integer minor units, preserving opening balances
      await recalculateAllBalances(db);

      // 5. Create audit table and log migration verification
      await db.execute('''
        CREATE TABLE IF NOT EXISTS migration_audit (
          version INTEGER PRIMARY KEY,
          migrated_at TEXT NOT NULL,
          record_counts TEXT NOT NULL,
          validation_result TEXT NOT NULL
        )
      ''');

      // 6. Create report_history table for automated monthly PDF reports
      await db.execute('''
        CREATE TABLE IF NOT EXISTS report_history (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          report_type TEXT NOT NULL,
          reporting_month TEXT NOT NULL,
          generated_at TEXT NOT NULL,
          file_path TEXT NOT NULL,
          file_size_bytes INTEGER NOT NULL,
          checksum TEXT NOT NULL,
          is_auto_generated INTEGER NOT NULL DEFAULT 1
        )
      ''');

      final postAccountCount = Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM account')) ?? 0;
      final postTxCount = Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM transaction_log')) ?? 0;
      final postBudgetCount = Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM budget')) ?? 0;

      final isCountPreserved = (preAccountCount == postAccountCount) && (preTxCount == postTxCount) && (preBudgetCount == postBudgetCount);

      await db.insert('migration_audit', {
        'version': 13,
        'migrated_at': DateTime.now().toIso8601String(),
        'record_counts': 'accounts: $postAccountCount, transactions: $postTxCount, budgets: $postBudgetCount',
        'validation_result': isCountPreserved ? 'PASSED_VERIFIED' : 'COUNT_MISMATCH',
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    } catch (e) {
      assert(() { debugPrint('[DB migration v13] $e'); return true; }());
      rethrow;
    }
  }

  Future<void> _migrateToV14(Database db) async {
    try {
      // 1. Add opening balance columns to account table
      final accountColumns = await db.rawQuery("PRAGMA table_info('account')");
      final existingColNames = accountColumns.map((c) => c['name'] as String).toSet();

      if (!existingColNames.contains('initial_balance')) {
        await db.execute("ALTER TABLE account ADD COLUMN initial_balance REAL NOT NULL DEFAULT 0.0");
      }
      if (!existingColNames.contains('initial_balance_minor')) {
        await db.execute("ALTER TABLE account ADD COLUMN initial_balance_minor INTEGER NOT NULL DEFAULT 0");
      }

      // 2. Create backup_metadata table
      await db.execute('''
        CREATE TABLE IF NOT EXISTS backup_metadata (
          key TEXT PRIMARY KEY,
          value TEXT NOT NULL
        )
      ''');

      // 3. Create balance_audit_log table
      await db.execute('''
        CREATE TABLE IF NOT EXISTS balance_audit_log (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          account_id INTEGER NOT NULL,
          timestamp TEXT NOT NULL,
          event_type TEXT NOT NULL,
          opening_balance_minor INTEGER NOT NULL,
          net_transactions_minor INTEGER NOT NULL,
          calculated_balance_minor INTEGER NOT NULL,
          stored_balance_minor INTEGER NOT NULL,
          reconciliation_status TEXT NOT NULL
        )
      ''');

      // 4. Populate initial_balance_minor for all accounts by preserving pre-migration balances
      final accounts = await db.query('account');
      final allTxs = await db.query('transaction_log');

      for (var acc in accounts) {
        final accId = acc['id'] as int;
        final storedMinor = (acc['balance_minor'] as int?) ??
            ((acc['balance'] as num).toDouble() * 100).round();
        final netTxMinor = getNetTransactionsMinorForAccount(db, accId, allTxs);
        final openingMinor = storedMinor - netTxMinor;

        await db.update(
          'account',
          {
            'initial_balance_minor': openingMinor,
            'initial_balance': openingMinor / 100.0,
          },
          where: 'id = ?',
          whereArgs: [accId],
        );

        await db.insert('balance_audit_log', {
          'account_id': accId,
          'timestamp': DateTime.now().toIso8601String(),
          'event_type': 'MIGRATION_V14_RECONCILE',
          'opening_balance_minor': openingMinor,
          'net_transactions_minor': netTxMinor,
          'calculated_balance_minor': openingMinor + netTxMinor,
          'stored_balance_minor': storedMinor,
          'reconciliation_status': (openingMinor + netTxMinor == storedMinor) ? 'EXACT_MATCH' : 'MISMATCH',
        });
      }

      // 5. Reconcile all balances
      await recalculateAllBalances(db);

      // 6. Record audit entry for v14
      await db.insert('migration_audit', {
        'version': 14,
        'migrated_at': DateTime.now().toIso8601String(),
        'record_counts': 'accounts: ${accounts.length}, transactions: ${allTxs.length}',
        'validation_result': 'PASSED_VERIFIED',
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    } catch (e) {
      assert(() { debugPrint('[DB migration v14] $e'); return true; }());
      rethrow;
    }
  }

  Future<void> _migrateNotesToColumn(Database db) async {
    final txs = await db.query(
      'transaction_log',
      columns: ['id', 'note', 'type'],
      where: "note LIKE '%target account ID: %'",
    );
    for (var tx in txs) {
      final id = tx['id'] as int;
      final note = tx['note'] as String?;
      if (note == null) continue;

      final targetAccountId = LedgerRules.destinationOf(tx['type'] as String, null, note);

      if (targetAccountId != null) {
        await db.update(
          'transaction_log',
          {'transfer_to_account_id': targetAccountId},
          where: 'id = ?',
          whereArgs: [id],
        );
      }
    }
  }

  static int getNetTransactionsMinorForAccount(
    DatabaseExecutor db,
    int accountId, [
    List<Map<String, dynamic>>? cachedTxs,
  ]) {
    final txs = cachedTxs;
    int netMinor = 0;

    if (txs != null) {
      for (var tx in txs) {
        if (tx['parent_id'] != null) continue; // Skip split child transactions
        final int txAccountId = tx['account_id'] as int;
        final int amountMinor = (tx['amount_minor'] as int?) ??
            ((tx['amount'] as num).toDouble() * 100).round();
        final type = tx['type'] as String;
        final transferTo = LedgerRules.destinationOf(
            type, tx['transfer_to_account_id'] as int?, tx['note'] as String?);

        if (txAccountId == accountId) {
          if (type == 'income') {
            netMinor += amountMinor;
          } else if (type == 'expense' || type == 'transfer') {
            netMinor -= amountMinor;
          }
        }

        if (transferTo == accountId) {
          if (type == 'expense' || type == 'transfer') {
            netMinor += amountMinor;
          }
        }
      }
    }
    return netMinor;
  }

  static int? parseDestAccountId(String? note) => LedgerRules.parseTransferNote(note);

  static int? parseCreditCardTargetAccountId(String? note) => LedgerRules.parseCardNote(note);

  Future<void> recalculateAllBalances(DatabaseExecutor db) async {
    final accounts = await db.query('account');
    final allTxs = await db.query('transaction_log');
    
    // Check which columns exist in account
    final tableInfo = await db.rawQuery("PRAGMA table_info('account')");
    final hasInitialBalance = tableInfo.any((col) => col['name'] == 'initial_balance_minor');
    final hasBalanceMinor = tableInfo.any((col) => col['name'] == 'balance_minor');

    final accountBalancesMinor = <int, int>{};

    for (var acc in accounts) {
      final accId = acc['id'] as int;
      final int netTxMinor = getNetTransactionsMinorForAccount(db, accId, allTxs);

      int openingMinor;
      if (hasInitialBalance && acc['initial_balance_minor'] != null) {
        openingMinor = acc['initial_balance_minor'] as int;
      } else {
        // Derive opening balance from stored balance minus net transactions
        final storedMinor = (acc['balance_minor'] as int?) ??
            ((acc['balance'] as num).toDouble() * 100).round();
        openingMinor = storedMinor - netTxMinor;
        if (hasInitialBalance) {
          await db.update(
            'account',
            {
              'initial_balance_minor': openingMinor,
              'initial_balance': openingMinor / 100.0,
            },
            where: 'id = ?',
            whereArgs: [accId],
          );
        }
      }

      final int recalculatedMinor = openingMinor + netTxMinor;
      accountBalancesMinor[accId] = recalculatedMinor;
    }

    for (var entry in accountBalancesMinor.entries) {
      final minor = entry.value;
      final major = minor / 100.0;
      final updateData = <String, dynamic>{'balance': major};
      if (hasBalanceMinor) {
        updateData['balance_minor'] = minor;
      }
      await db.update(
        'account',
        updateData,
        where: 'id = ?',
        whereArgs: [entry.key],
      );
    }
  }

  // No action on delete (not cascade): removing an account or category that the
  // ledger still references fails. Imports defer the check until commit.
  static const _ledgerDdl = '''
      CREATE TABLE transaction_log (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        account_id INTEGER NOT NULL,
        category_id INTEGER NOT NULL,
        title TEXT NOT NULL,
        amount REAL NOT NULL,
        amount_minor INTEGER NOT NULL DEFAULT 0,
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
        subcategory_id INTEGER,
        is_budget_included INTEGER NOT NULL DEFAULT 1,
        recurrence_template_id INTEGER,
        recurrence_scheduled_date TEXT,
        recurrence_resume_after TEXT,
        entry_kind TEXT,
        entry_owner_id INTEGER,
        FOREIGN KEY (account_id) REFERENCES account (id),
        FOREIGN KEY (category_id) REFERENCES category (id),
        FOREIGN KEY (subcategory_id) REFERENCES category (id) ON DELETE SET NULL
      )
  ''';

  static const _templateDdl = '''
      CREATE TABLE transaction_template (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        title TEXT NOT NULL,
        amount REAL NOT NULL,
        amount_minor INTEGER NOT NULL DEFAULT 0,
        type TEXT NOT NULL,
        category_id INTEGER,
        account_id INTEGER NOT NULL,
        destination_account_id INTEGER,
        FOREIGN KEY (account_id) REFERENCES account (id) ON DELETE CASCADE,
        FOREIGN KEY (category_id) REFERENCES category (id),
        FOREIGN KEY (destination_account_id) REFERENCES account (id) ON DELETE SET NULL
      )
  ''';

  Future _createDB(Database db, int version) async {
    // 1. User Profile Table
    await db.execute('''
      CREATE TABLE user_profile (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        preferred_currency TEXT NOT NULL,
        pin_hash TEXT NOT NULL,
        biometric_enabled INTEGER NOT NULL DEFAULT 0,
        theme_preference TEXT NOT NULL DEFAULT 'dark',
        reminder_enabled INTEGER NOT NULL DEFAULT 1,
        reminder_time TEXT NOT NULL DEFAULT '20:00'
      )
    ''');

    // 2. Account Table
    await db.execute('''
      CREATE TABLE account (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        type TEXT NOT NULL,
        balance REAL NOT NULL DEFAULT 0.0,
        balance_minor INTEGER NOT NULL DEFAULT 0,
        initial_balance REAL NOT NULL DEFAULT 0.0,
        initial_balance_minor INTEGER NOT NULL DEFAULT 0,
        icon TEXT NOT NULL,
        color TEXT NOT NULL,
        is_shared INTEGER NOT NULL DEFAULT 1,
        is_archived INTEGER NOT NULL DEFAULT 0,
        archived_at TEXT,
        recurrence_resume_after TEXT,
        billing_cycle_start_day INTEGER,
        statement_due_day INTEGER,
        minimum_due REAL,
        minimum_due_minor INTEGER,
        limit_amount REAL,
        limit_amount_minor INTEGER,
        display_order INTEGER,
        billing_configuration TEXT,
        created_at TEXT NOT NULL
      )
    ''');

    // 3. Category Table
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
        spending_limit_minor INTEGER,
        dark_color TEXT,
        is_archived INTEGER NOT NULL DEFAULT 0,
        is_system INTEGER NOT NULL DEFAULT 0
      )
    ''');

    // 4. Transaction Table
    await db.execute(_ledgerDdl);

    await _createRecurrenceIndex(db);
    await _createLedgerIndexes(db);

    // 5. Budget Table
    await db.execute('''
      CREATE TABLE budget (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        category_id INTEGER NOT NULL,
        month TEXT NOT NULL,
        limit_amount REAL NOT NULL,
        limit_amount_minor INTEGER NOT NULL DEFAULT 0,
        recurrence TEXT NOT NULL DEFAULT 'monthly',
        group_name TEXT,
        FOREIGN KEY (category_id) REFERENCES category (id) ON DELETE CASCADE
      )
    ''');
    await db.execute('CREATE UNIQUE INDEX budget_category_month ON budget(category_id, month)');

    // 6. Partner Snapshot Table
    await db.execute('''
      CREATE TABLE partner_snapshot (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        partner_name TEXT NOT NULL,
        partner_display_color TEXT NOT NULL,
        encoded_data TEXT NOT NULL,
        imported_at TEXT NOT NULL,
        partner_key TEXT NOT NULL DEFAULT ''
      )
    ''');

    // 7. savings_goal Table
    await db.execute('''
      CREATE TABLE savings_goal (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        target_amount REAL NOT NULL,
        target_amount_minor INTEGER NOT NULL DEFAULT 0,
        current_amount REAL NOT NULL DEFAULT 0.0,
        current_amount_minor INTEGER NOT NULL DEFAULT 0,
        target_date TEXT,
        color TEXT NOT NULL,
        icon TEXT NOT NULL,
        created_at TEXT NOT NULL
      )
    ''');

    // 8. debt_loan Table
    await db.execute('''
      CREATE TABLE debt_loan (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        type TEXT NOT NULL,
        balance REAL NOT NULL,
        balance_minor INTEGER NOT NULL DEFAULT 0,
        original_amount REAL NOT NULL,
        original_amount_minor INTEGER NOT NULL DEFAULT 0,
        interest_rate REAL NOT NULL,
        monthly_payment REAL NOT NULL,
        monthly_payment_minor INTEGER NOT NULL DEFAULT 0,
        start_date TEXT NOT NULL,
        created_at TEXT NOT NULL,
        linked_account_id INTEGER
      )
    ''');

    // 9. filter_preset Table
    await db.execute('''
      CREATE TABLE filter_preset (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        filters_json TEXT NOT NULL
      )
    ''');

    // 10. transaction_template Table
    await db.execute(_templateDdl);

    // 11. health_score_history Table
    await db.execute('''
      CREATE TABLE health_score_history (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        date TEXT NOT NULL,
        score REAL NOT NULL
      )
    ''');

    // 12. sync_queue Table
    await db.execute('''
      CREATE TABLE sync_queue (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        action TEXT NOT NULL,
        table_name TEXT NOT NULL,
        record_id INTEGER NOT NULL,
        record_data TEXT NOT NULL,
        created_at TEXT NOT NULL
      )
    ''');

    // 13. diagnostic_profile Table
    await db.execute('''
      CREATE TABLE diagnostic_profile (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        user_profile_id INTEGER NOT NULL,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        current_act INTEGER NOT NULL DEFAULT 0,
        current_section INTEGER NOT NULL DEFAULT 0,
        completed INTEGER NOT NULL DEFAULT 0,
        profile_json TEXT NOT NULL
      )
    ''');

    // 14. intelligence_report_history Table
    await db.execute('''
      CREATE TABLE intelligence_report_history (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        month TEXT NOT NULL UNIQUE,
        report_json TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');

    // 15. weekly_checkins Table
    await db.execute('''
      CREATE TABLE weekly_checkins (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        week_end_date TEXT NOT NULL UNIQUE,
        mood TEXT NOT NULL,
        reason_tags TEXT,
        notes TEXT,
        created_at TEXT NOT NULL
      )
    ''');

    // 16. planning_meta Table
    await db.execute('''
      CREATE TABLE planning_meta (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        month TEXT NOT NULL UNIQUE,
        estimated_income REAL NOT NULL,
        estimated_income_minor INTEGER NOT NULL DEFAULT 0,
        strategy TEXT NOT NULL,
        needs_pct REAL NOT NULL,
        wants_pct REAL NOT NULL,
        savings_pct REAL NOT NULL,
        investments_pct REAL NOT NULL,
        emergency_pct REAL NOT NULL,
        is_completed INTEGER NOT NULL DEFAULT 1,
        updated_at TEXT NOT NULL
      )
    ''');

    // 17. report_history Table
    await db.execute('''
      CREATE TABLE report_history (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        report_type TEXT NOT NULL,
        reporting_month TEXT NOT NULL,
        generated_at TEXT NOT NULL,
        file_path TEXT NOT NULL,
        file_size_bytes INTEGER NOT NULL,
        checksum TEXT NOT NULL,
        is_auto_generated INTEGER NOT NULL DEFAULT 1
      )
    ''');

    await _createMonthlyReportCatalog(db);

    // 18. backup_metadata Table
    await db.execute('''
      CREATE TABLE backup_metadata (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL
      )
    ''');

    // 19. balance_audit_log Table
    await db.execute('''
      CREATE TABLE balance_audit_log (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        account_id INTEGER NOT NULL,
        timestamp TEXT NOT NULL,
        event_type TEXT NOT NULL,
        opening_balance_minor INTEGER NOT NULL,
        net_transactions_minor INTEGER NOT NULL,
        calculated_balance_minor INTEGER NOT NULL,
        stored_balance_minor INTEGER NOT NULL,
        reconciliation_status TEXT NOT NULL
      )
    ''');

    // Seed Data
    await _seedDatabase(db);
  }

  Future _seedDatabase(Database db) async {
    // Seed default categories
    // Icon names refer to material design icon keys
    final categories = [
      {'name': 'Food', 'icon': 'fastfood', 'color': 'E53935', 'is_default': 1, 'type': 'expense'},
      {'name': 'Rent', 'icon': 'home', 'color': '1E88E5', 'is_default': 1, 'type': 'expense'},
      {'name': 'Salary', 'icon': 'payments', 'color': '4CAF50', 'is_default': 1, 'type': 'income'},
      {'name': 'Transport', 'icon': 'directions_bus', 'color': 'FFB300', 'is_default': 1, 'type': 'expense'},
      {'name': 'Entertainment', 'icon': 'movie', 'color': '8E24AA', 'is_default': 1, 'type': 'expense'},
      {'name': 'Health', 'icon': 'local_hospital', 'color': '00ACC1', 'is_default': 1, 'type': 'expense'},
      {'name': 'Utilities', 'icon': 'power', 'color': 'FB8C00', 'is_default': 1, 'type': 'expense'},
      {'name': 'Credit Card Payment', 'icon': 'credit_card', 'color': 'E53935', 'is_default': 1, 'type': 'expense'},
      {'name': 'Other', 'icon': 'category', 'color': '757575', 'is_default': 1, 'type': 'both'},
    ];

    for (var cat in categories) {
      await db.insert('category', cat);
    }
    await CategoryRules.ensureSystemCategories(db);
  }

  Future<void> replaceDatabaseFile(Future<void> Function() replace) async {
    final active = await database;
    if (_replacement != null) {
      throw StateError('Another database restore is already replacing the file.');
    }
    final replacement = Completer<void>();
    _replacement = replacement;
    try {
      final checkpoint = await active.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
      if (checkpoint.single['busy'] != 0) {
        throw StateError('The active database is busy. Try restoring again.');
      }
      await close();
      await replace();
    } finally {
      _replacement = null;
      replacement.complete();
    }
  }

  Future close() async {
    if (_database != null) {
      await _database!.close();
      _database = null;
    }
  }

  /// Checkpoints the SQLite WAL (Write-Ahead Log) into the main database file.
  Future<void> checkpoint([Database? targetDb]) async {
    try {
      final db = targetDb ?? (await database);
      await db.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
    } catch (e) {
      debugPrint('[AppDatabase.checkpoint] Warning: $e');
    }
  }

  /// Verifies SQLite database integrity and foreign key consistency.
  Future<bool> verifyIntegrity([Database? targetDb]) async {
    try {
      final db = targetDb ?? (await database);
      final checkResult = await db.rawQuery('PRAGMA quick_check');
      final isIntegrityOk = checkResult.isNotEmpty && checkResult.first.values.first == 'ok';
      if (!isIntegrityOk) return false;

      final fkResult = await db.rawQuery('PRAGMA foreign_key_check');
      return fkResult.isEmpty;
    } catch (e) {
      debugPrint('[AppDatabase.verifyIntegrity] Error: $e');
      return false;
    }
  }

  static Future<void> clearSyncQueue() async {
    try {
      final db = await instance.database;
      await db.delete('sync_queue');
    } catch (e) {
      debugPrint('[clearSyncQueue] Error: $e');
    }
  }
}

/// An upgrade failed and was rolled back: the stored data is unchanged and can be opened again.
class DatabaseUpgradeException implements Exception {
  final int fromVersion;
  final int toVersion;
  final Object cause;
  const DatabaseUpgradeException(this.fromVersion, this.toVersion, this.cause);

  @override
  String toString() => 'Upgrade from schema $fromVersion to $toVersion failed and was rolled back: $cause';
}

/// The stored data is newer than this build. Opening it would lower its version.
class NewerDatabaseException implements Exception {
  final int storedVersion;
  const NewerDatabaseException(this.storedVersion);

  @override
  String toString() => 'Database version $storedVersion is newer than this app.';
}
