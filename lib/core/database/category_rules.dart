import 'package:sqflite_common/sqlite_api.dart' show DatabaseExecutor;
import '../../models/category.dart';
import '../finance/ledger_rules.dart';
import 'package:sqflite_common/utils/utils.dart' show firstIntValue;

/// Result of a historical transfer-category audit.
class TransferRepairReport {
  /// Transfers whose invalid income/expense category was cleared.
  final int corrected;

  /// Transfers already carrying the protected Transfer category.
  final int alreadyValid;

  /// Transfers with no verifiable destination. They are never modified.
  final List<int> ambiguousIds;

  const TransferRepairReport({
    required this.corrected,
    required this.alreadyValid,
    required this.ambiguousIds,
  });

  static const empty =
      TransferRepairReport(corrected: 0, alreadyValid: 0, ambiguousIds: []);
}

/// Shared rules for protected system categories.
///
/// * `Transfer` (type `transfer`) is the category-free representation of an
///   internal account transfer. `transaction_log.category_id` is NOT NULL, so
///   a hidden system category stands in for "no income/expense category".
/// * `Uncategorized` exists once per direction (expense and income) and is the
///   explicit target when a user chooses to move transactions out of a
///   deleted category.
///
/// Every operation here only touches `category_id`; amounts, dates, notes,
/// account ids and balances are never modified.
class CategoryRules {
  CategoryRules._();

  static const transferName = 'Transfer';
  static const uncategorizedName = 'Uncategorized';
  static const transferType = 'transfer';
  static const cardPaymentName = 'Credit Card Payment';

  // One reading of the legacy note, shared with LedgerRules (anchored at the start).
  static const _confirmedTransfer = "type = 'transfer' AND "
      '(transfer_to_account_id IS NOT NULL OR '
      'note GLOB ${LedgerRules.transferNoteGlob})';

  /// True for the protected card payment category (never decided by name alone).
  static bool isCardPayment(Category category) =>
      category.isSystem && category.name == cardPaymentName;

  /// True when [id] is the protected card payment category. Old schemas without
  /// the system column have no protected category, so the answer is false.
  static Future<bool> isCardPaymentId(DatabaseExecutor db, int id) async {
    if (!await _hasSystemColumns(db)) return false;
    return (await db.query('category',
            columns: ['id'],
            where: 'id = ? AND is_system = 1 AND name = ?',
            whereArgs: [id, cardPaymentName]))
        .isNotEmpty;
  }

  static Future<Set<Object?>> _columns(DatabaseExecutor db, String table) async =>
      (await db.rawQuery('PRAGMA table_info($table)')).map((c) => c['name']).toSet();

  static Future<bool> _hasSystemColumns(DatabaseExecutor db) async {
    final names = await _columns(db, 'category');
    return names.containsAll(const ['is_system', 'is_archived', 'name', 'type']);
  }

  static Future<bool> _canRepairTransfers(DatabaseExecutor db) async {
    final names = await _columns(db, 'transaction_log');
    return names.containsAll(const [
      'type', 'category_id', 'subcategory_id', 'transfer_to_account_id', 'note',
    ]);
  }

  static Future<int> _ensure(
    DatabaseExecutor db, {
    required String name,
    required String type,
    required String icon,
    required String color,
  }) async {
    final rows = await db.query(
      'category',
      columns: ['id'],
      where: 'is_system = 1 AND name = ? AND type = ?',
      whereArgs: [name, type],
      orderBy: 'id ASC',
      limit: 1,
    );
    if (rows.isNotEmpty) return rows.single['id'] as int;
    return db.insert('category', {
      'name': name,
      'icon': icon,
      'color': color,
      'is_default': 1,
      'is_system': 1,
      'is_archived': 0,
      'type': type,
    });
  }

  /// Returns the id of the protected Transfer category, creating it once.
  static Future<int> ensureTransferCategory(DatabaseExecutor db) => _ensure(
        db,
        name: transferName,
        type: transferType,
        icon: 'transfer',
        color: '757575',
      );

  /// Like [ensureTransferCategory] but returns null on ledgers that predate
  /// the protected-category columns instead of failing.
  static Future<int?> transferCategoryIdIfSupported(DatabaseExecutor db) async {
    if (!await _hasSystemColumns(db)) return null;
    return ensureTransferCategory(db);
  }

  /// Returns the id of the protected Uncategorized category for [type]
  /// (`expense` or `income`), creating it once.
  static Future<int> ensureUncategorized(
      DatabaseExecutor db, String type) async {
    if (type != 'expense' && type != 'income') {
      throw ArgumentError.value(type, 'type', 'Must be expense or income.');
    }
    return _ensure(
      db,
      name: uncategorizedName,
      type: type,
      icon: 'category',
      color: '9E9E9E',
    );
  }

  /// The card payment category is identified by this protected flag, not by a
  /// name the user can edit (#53). Flags the existing one on installs that
  /// already have it; it never creates one (fresh installs seed it).
  static Future<void> protectCardPaymentCategory(DatabaseExecutor db) async {
    final rows = await db.query('category',
        columns: ['id', 'is_system', 'is_archived'],
        where: "LOWER(name) = ? AND type = 'expense'",
        whereArgs: [cardPaymentName.toLowerCase()],
        orderBy: 'is_system DESC, id ASC',
        limit: 1);
    if (rows.isEmpty) return;
    final row = rows.single;
    if (row['is_system'] != 1 || row['is_archived'] == 1) {
      await db.update('category', {'is_system': 1, 'is_archived': 0, 'name': cardPaymentName},
          where: 'id = ?', whereArgs: [row['id']]);
    }
  }

  /// The user's active "Other" category for [type] (ids differ between
  /// installs), or null when there is none.
  static Future<int?> otherOrNull(DatabaseExecutor db, String type) async {
    final rows = await db.query('category',
        columns: ['id'],
        where: "LOWER(name) = 'other' AND is_archived = 0 AND is_system = 0 AND type IN (?, 'both')",
        whereArgs: [type == 'income' ? 'income' : 'expense'],
        orderBy: 'id ASC',
        limit: 1);
    return rows.isEmpty ? null : rows.single['id'] as int;
  }

  /// [otherOrNull], else the protected Uncategorized category (NEW-002).
  static Future<int> otherOrUncategorized(DatabaseExecutor db, String type) async =>
      await otherOrNull(db, type) ??
      await ensureUncategorized(db, type == 'income' ? 'income' : 'expense');

  static final _generatedNote = RegExp(
      r'^(Contribution to savings goal|Withdrawal from savings goal|Payment towards debt/loan) "(.+)"\.$',
      dotAll: true);
  static const _generatedRows = {
    'Contribution to savings goal': (title: 'Savings: ', type: 'expense'),
    'Withdrawal from savings goal': (title: 'Withdrawal: ', type: 'income'),
    'Payment towards debt/loan': (title: 'Debt Payment: ', type: 'expense'),
  };

  /// Older builds filed goal and debt entries under category id 8, which is
  /// Credit Card Payment (#24). Moves only rows that are exactly as the app
  /// wrote them; anything edited, split, linked or merely similar is left alone,
  /// and so is every row for which no active Other category exists.
  /// Only `category_id` changes. Returns the number of rows moved.
  /// The split check is a plain list of parent ids, not a lookup per row: this runs before the
  /// parent_id index exists, and a per-row lookup made a 20,195-row upgrade take 27 s on a CI runner.
  static Future<int> refileGoalAndDebtEntries(DatabaseExecutor db) async {
    if (!await _hasSystemColumns(db)) return 0;
    final columns = await _columns(db, 'transaction_log');
    if (!columns.containsAll(const [
      'title', 'note', 'type', 'category_id', 'subcategory_id', 'parent_id', 'transfer_to_account_id',
    ])) {
      return 0;
    }
    final rows = await db.rawQuery('''
      SELECT t.id, t.title, t.note, t.type FROM transaction_log t
      JOIN category c ON c.id = t.category_id
      WHERE c.is_system = 1 AND c.name = ? AND c.type = 'expense'
        AND t.transfer_to_account_id IS NULL AND t.parent_id IS NULL AND t.subcategory_id IS NULL
        AND t.id NOT IN (SELECT parent_id FROM transaction_log WHERE parent_id IS NOT NULL)
    ''', [cardPaymentName]);
    var moved = 0;
    for (final row in rows) {
      final match = _generatedNote.firstMatch(row['note'] as String? ?? '');
      if (match == null) continue;
      final expected = _generatedRows[match.group(1)]!;
      if (row['type'] != expected.type) continue;
      if (row['title'] != '${expected.title}${match.group(2)}') continue;
      final other = await otherOrNull(db, expected.type);
      if (other == null) continue;
      moved += await db.update(
        'transaction_log',
        {'category_id': other},
        where: 'id = ?',
        whereArgs: [row['id']],
      );
    }
    return moved;
  }

  /// Creates every protected category. Safe to call repeatedly.
  static Future<void> ensureSystemCategories(DatabaseExecutor db) async {
    if (!await _hasSystemColumns(db)) return;
    await ensureTransferCategory(db);
    await ensureUncategorized(db, 'expense');
    await ensureUncategorized(db, 'income');
    await protectCardPaymentCategory(db);
  }

  /// [preferred] while it still exists, else the protected Uncategorized one.
  static Future<int> existingOrUncategorized(
      DatabaseExecutor db, int preferred, String type) async {
    final table = await db.rawQuery('PRAGMA table_info(category)');
    if (table.isEmpty) return preferred;
    final found = await db.query('category', where: 'id = ?', whereArgs: [preferred], limit: 1);
    if (found.isNotEmpty) return preferred;
    return ensureUncategorized(db, type == 'income' ? 'income' : 'expense');
  }

  /// Audits and repairs historical transfers.
  ///
  /// Only rows that are verifiably internal transfers (type `transfer` with a
  /// recorded destination account, or the legacy destination note) are
  /// changed. Rows without either are reported as ambiguous and left alone.
  /// Idempotent: a second run reports zero corrections.
  static Future<TransferRepairReport> repairTransferCategories(
      DatabaseExecutor db) async {
    if (!await _hasSystemColumns(db) || !await _canRepairTransfers(db)) {
      return TransferRepairReport.empty;
    }
    final transferId = await ensureTransferCategory(db);

    final corrected = await db.rawUpdate(
      'UPDATE transaction_log SET category_id = ?, subcategory_id = NULL '
      'WHERE $_confirmedTransfer AND '
      '(category_id != ? OR subcategory_id IS NOT NULL)',
      [transferId, transferId],
    );
    final valid = firstIntValue(await db.rawQuery(
          'SELECT COUNT(*) FROM transaction_log '
          'WHERE $_confirmedTransfer AND category_id = ?',
          [transferId],
        )) ??
        0;
    final ambiguous = await db.rawQuery(
      'SELECT id FROM transaction_log '
      "WHERE type = 'transfer' AND transfer_to_account_id IS NULL AND "
      '(note IS NULL OR note NOT GLOB ${LedgerRules.transferNoteGlob}) '
      'AND category_id != ?',
      [transferId],
    );
    return TransferRepairReport(
      corrected: corrected,
      alreadyValid: valid,
      ambiguousIds: [for (final row in ambiguous) row['id'] as int],
    );
  }
}
