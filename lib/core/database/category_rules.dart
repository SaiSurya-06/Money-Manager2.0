import 'package:sqflite_common/sqlite_api.dart' show DatabaseExecutor;
import '../../models/category.dart';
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

  static const _confirmedTransfer = "type = 'transfer' AND "
      '(transfer_to_account_id IS NOT NULL OR '
      "note LIKE '%Transfer to target account ID:%')";

  /// True for the protected card payment category (never decided by name alone).
  static bool isCardPayment(Category category) =>
      category.isSystem && category.name == cardPaymentName;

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
  /// name the user can edit (#53). Flags an existing one, else creates it.
  static Future<int> ensureCardPaymentCategory(DatabaseExecutor db) async {
    final rows = await db.query('category',
        columns: ['id', 'is_system', 'is_archived'],
        where: "LOWER(name) = ? AND type = 'expense'",
        whereArgs: [cardPaymentName.toLowerCase()],
        orderBy: 'is_system DESC, id ASC',
        limit: 1);
    if (rows.isEmpty) {
      return _ensure(db,
          name: cardPaymentName,
          type: 'expense',
          icon: 'credit_card',
          color: 'E53935');
    }
    final row = rows.single;
    if (row['is_system'] != 1 || row['is_archived'] == 1) {
      await db.update('category', {'is_system': 1, 'is_archived': 0, 'name': cardPaymentName},
          where: 'id = ?', whereArgs: [row['id']]);
    }
    return row['id'] as int;
  }

  /// The user-facing "Other" category by name (ids differ between installs),
  /// else the protected Uncategorized one (NEW-002).
  static Future<int> otherOrUncategorized(DatabaseExecutor db, String type) async {
    final rows = await db.query('category',
        columns: ['id'],
        where: "LOWER(name) = 'other' AND is_archived = 0 AND is_system = 0 AND type IN (?, 'both')",
        whereArgs: [type == 'income' ? 'income' : 'expense'],
        orderBy: 'id ASC',
        limit: 1);
    if (rows.isNotEmpty) return rows.single['id'] as int;
    return ensureUncategorized(db, type == 'income' ? 'income' : 'expense');
  }

  /// Creates every protected category. Safe to call repeatedly.
  static Future<void> ensureSystemCategories(DatabaseExecutor db) async {
    if (!await _hasSystemColumns(db)) return;
    await ensureCardPaymentCategory(db);
    await ensureTransferCategory(db);
    await ensureUncategorized(db, 'expense');
    await ensureUncategorized(db, 'income');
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
      "(note IS NULL OR note NOT LIKE '%Transfer to target account ID:%') "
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
