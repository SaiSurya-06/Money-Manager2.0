import 'package:sqflite/sqflite.dart';

import '../category_rules.dart';
import '../database.dart';
import '../../../models/category.dart';

class CategoryDao {
  static const int otherCategoryId = 8;
  final AppDatabase _dbProvider = AppDatabase.instance;

  Future<int> insertCategory(Category category) async {
    try {
      final db = await _dbProvider.database;
      return await db.insert('category', category.toMap());
    } catch (e) {
      throw Exception('CategoryDao.insertCategory failed: $e');
    }
  }

  Future<int> updateCategory(Category category) async {
    try {
      final db = await _dbProvider.database;
      final saved = await db.query('category', where: 'id = ?', whereArgs: [category.id]);
      if (saved.isNotEmpty &&
          saved.single['is_system'] == 1 &&
          (saved.single['name'] != category.name ||
              saved.single['type'] != category.type ||
              category.isArchived ||
              !category.isSystem)) {
        throw StateError('Protected categories cannot be renamed, retyped or archived.');
      }
      if (saved.isNotEmpty && saved.single['type'] != category.type) {
        await _refuseTypeThatBreaksEntries(db, category);
      }
      return await db.update(
        'category',
        category.toMap(),
        where: 'id = ?',
        whereArgs: [category.id],
      );
    } catch (e) {
      throw Exception('CategoryDao.updateCategory failed: $e');
    }
  }

  /// An income category cannot take over expense entries or the reverse. 'both'
  /// and person categories fit either direction.
  Future<void> _refuseTypeThatBreaksEntries(DatabaseExecutor db, Category category) async {
    if (category.type != 'income' && category.type != 'expense') return;
    final clash = category.type == 'income' ? 'expense' : 'income';
    final used = Sqflite.firstIntValue(await db.rawQuery(
            'SELECT COUNT(*) FROM transaction_log '
            'WHERE (category_id = ? OR subcategory_id = ?) AND type = ?',
            [category.id, category.id, clash])) ??
        0;
    final budgets = category.type == 'income'
        ? Sqflite.firstIntValue(await db.rawQuery(
                'SELECT COUNT(*) FROM budget WHERE category_id = ?', [category.id])) ??
            0
        : 0;
    if (used + budgets > 0) {
      throw StateError('This category already holds $clash entries or budgets, so it cannot become '
          '${category.type}. Create a new category instead.');
    }
  }

  /// Counts the records that depend on [id] so the UI can explain the impact.
  /// Internal transfers never reference a user category and are not counted.
  Future<CategoryUsage> getUsage(int id) async {
    final db = await _dbProvider.database;
    final tx = await db.rawQuery(
      'SELECT COUNT(*) AS n, COALESCE(SUM(amount_minor), 0) AS total '
      "FROM transaction_log WHERE category_id = ? AND type != 'transfer'",
      [id],
    );
    Future<int> one(String table) async => Sqflite.firstIntValue(await db.rawQuery(
            'SELECT COUNT(*) FROM $table WHERE category_id = ?', [id])) ??
        0;
    final subs = Sqflite.firstIntValue(await db.rawQuery(
            'SELECT COUNT(*) FROM transaction_log WHERE subcategory_id = ?',
            [id])) ??
        0;
    final children = Sqflite.firstIntValue(await db.rawQuery(
            'SELECT COUNT(*) FROM category WHERE parent_id = ?', [id])) ??
        0;
    return CategoryUsage(
      transactionCount: tx.single['n'] as int,
      transactionTotalMinor: tx.single['total'] as int,
      budgetCount: await one('budget'),
      templateCount: await one('transaction_template'),
      subcategoryReferenceCount: subs,
      childCategoryCount: children,
    );
  }

  /// Removes [id] according to an explicit, user-chosen [action].
  ///
  /// * [CategoryDeleteAction.archive] keeps every record and its
  ///   classification; the category is only hidden from new entries.
  /// * [CategoryDeleteAction.moveToUncategorized] moves each transaction to
  ///   the protected Uncategorized category of its own direction.
  /// * [CategoryDeleteAction.moveToCategory] moves records to [targetId],
  ///   which must be compatible with every moved transaction type.
  ///
  /// Everything runs in one transaction; any failure rolls it all back.
  /// Amounts, dates, notes, account ids and balances are never touched.
  Future<int> deleteCategory(
    int id, {
    CategoryDeleteAction action = CategoryDeleteAction.archive,
    int? targetId,
  }) async {
    final db = await _dbProvider.database;
    return db.transaction((txn) async {
      final rows = await txn.query('category', where: 'id = ?', whereArgs: [id]);
      if (rows.isEmpty) return 0;
      final category = Category.fromMap(rows.single);
      if (category.isSystem) {
        throw StateError('Protected categories cannot be deleted or archived.');
      }

      final usedRows = await txn.rawQuery(
        'SELECT 1 FROM transaction_log WHERE category_id = ? OR subcategory_id = ? '
        'UNION ALL SELECT 1 FROM budget WHERE category_id = ? '
        'UNION ALL SELECT 1 FROM transaction_template WHERE category_id = ? LIMIT 1',
        [id, id, id, id],
      );
      final inUse = usedRows.isNotEmpty;

      if (!inUse) {
        // Nothing depends on it: detach children and delete outright.
        await txn.update('category', {'parent_id': null},
            where: 'parent_id = ?', whereArgs: [id]);
        return txn.delete('category', where: 'id = ?', whereArgs: [id]);
      }

      switch (action) {
        case CategoryDeleteAction.archive:
          return txn.update('category', {'is_archived': 1},
              where: 'id = ?', whereArgs: [id]);
        case CategoryDeleteAction.moveToUncategorized:
          await _moveRecords(txn, category, null);
        case CategoryDeleteAction.moveToCategory:
          if (targetId == null || targetId == id) {
            throw ArgumentError('Choose a different category to move to.');
          }
          final targets =
              await txn.query('category', where: 'id = ?', whereArgs: [targetId]);
          if (targets.isEmpty) throw StateError('The target category was not found.');
          final target = Category.fromMap(targets.single);
          if (target.isArchived || target.type == CategoryRules.transferType) {
            throw StateError('Choose an active income or expense category.');
          }
          await _moveRecords(txn, category, target);
      }
      await txn.update('category', {'parent_id': null},
          where: 'parent_id = ?', whereArgs: [id]);
      return txn.delete('category', where: 'id = ?', whereArgs: [id]);
    });
  }

  Future<void> _moveRecords(
      Transaction txn, Category source, Category? target) async {
    final types = (await txn.rawQuery(
      'SELECT DISTINCT type FROM transaction_log '
      "WHERE category_id = ? AND type != 'transfer'",
      [source.id],
    ))
        .map((r) => r['type'] as String)
        .toList();

    for (final type in types) {
      if (type != 'income' && type != 'expense') continue;
      if (target != null && target.type != 'both' && target.type != type) {
        throw StateError(
            'The selected category cannot hold ${type == 'income' ? 'income' : 'expense'} transactions.');
      }
      final destination =
          target?.id ?? await CategoryRules.ensureUncategorized(txn, type);
      await txn.update(
        'transaction_log',
        {'category_id': destination},
        where: "category_id = ? AND type = ?",
        whereArgs: [source.id, type],
      );
    }

    // Budgets and templates are expense plans. Do not silently merge budgets.
    final budgetDestination = target != null
        ? (target.type == 'income' ? null : target.id)
        : await CategoryRules.ensureUncategorized(txn, 'expense');
    final sourceBudgets =
        await txn.query('budget', where: 'category_id = ?', whereArgs: [source.id]);
    if (sourceBudgets.isNotEmpty) {
      if (budgetDestination == null) {
        throw StateError('Budgets cannot move to an income category.');
      }
      for (final budget in sourceBudgets) {
        final clash = await txn.query('budget',
            where: 'category_id = ? AND month = ?',
            whereArgs: [budgetDestination, budget['month']]);
        if (clash.isNotEmpty) {
          throw StateError(
              'The target already has a budget for ${budget['month']}. '
              'Archive the category instead or resolve the budget first.');
        }
      }
      await txn.update('budget', {'category_id': budgetDestination},
          where: 'category_id = ?', whereArgs: [source.id]);
    }

    final templates = await txn.query('transaction_template',
        where: 'category_id = ?', whereArgs: [source.id]);
    for (final template in templates) {
      final type = template['type'] as String?;
      final destination = target?.id ??
          await CategoryRules.ensureUncategorized(
              txn, type == 'income' ? 'income' : 'expense');
      if (target != null && target.type != 'both' && type != null &&
          type != 'transfer' && target.type != type) {
        throw StateError('The selected category is incompatible with a saved template.');
      }
      await txn.update('transaction_template', {'category_id': destination},
          where: 'id = ?', whereArgs: [template['id']]);
    }

    await txn.update('transaction_log', {'subcategory_id': null},
        where: 'subcategory_id = ?', whereArgs: [source.id]);
    // Unconfirmed legacy transfers can still point here and would block removal.
    final left = await txn.query('transaction_log',
        where: 'category_id = ?', whereArgs: [source.id], limit: 1);
    if (left.isNotEmpty) {
      await txn.update('transaction_log',
          {'category_id': await CategoryRules.ensureUncategorized(txn, 'expense')},
          where: 'category_id = ?', whereArgs: [source.id]);
    }
  }

  /// Makes an archived category selectable for new entries again.
  Future<int> restoreCategory(int id) async {
    final db = await _dbProvider.database;
    return db.update('category', {'is_archived': 0},
        where: 'id = ?', whereArgs: [id]);
  }

  Future<Category?> getCategory(int id) async {
    try {
      final db = await _dbProvider.database;
      final maps = await db.query(
        'category',
        where: 'id = ?',
        whereArgs: [id],
      );
      if (maps.isEmpty) return null;
      return Category.fromMap(maps.first);
    } catch (e) {
      throw Exception('CategoryDao.getCategory failed: $e');
    }
  }

  Future<List<Category>> getAllCategories() async {
    try {
      final db = await _dbProvider.database;
      final result = await db.query('category', orderBy: 'id ASC');
      return result.map((json) => Category.fromMap(json)).toList();
    } catch (e) {
      throw Exception('CategoryDao.getAllCategories failed: $e');
    }
  }
}

enum CategoryDeleteAction { archive, moveToUncategorized, moveToCategory }

class CategoryUsage {
  final int transactionCount;
  final int transactionTotalMinor;
  final int budgetCount;
  final int templateCount;
  final int subcategoryReferenceCount;
  final int childCategoryCount;

  const CategoryUsage({
    required this.transactionCount,
    required this.transactionTotalMinor,
    required this.budgetCount,
    required this.templateCount,
    required this.subcategoryReferenceCount,
    required this.childCategoryCount,
  });

  bool get isInUse =>
      transactionCount > 0 ||
      budgetCount > 0 ||
      templateCount > 0 ||
      subcategoryReferenceCount > 0;
}
