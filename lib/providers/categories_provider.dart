import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/database/daos/category_dao.dart';
import '../models/category.dart';
import 'analytics_provider.dart';
import 'transactions_provider.dart';

class CategoriesState {
  final List<Category> categories;
  final bool isLoading;
  final String? errorMessage;

  CategoriesState({
    required this.categories,
    this.isLoading = false,
    this.errorMessage,
  });

  /// Categories offered when recording something new. Archived categories and
  /// protected system categories (Transfer, Uncategorized) stay out of the
  /// way but remain in [categories] so history keeps resolving their names.
  List<Category> get selectableCategories => categories
      .where((c) => !c.isArchived && c.type != 'transfer' &&
          !(c.isSystem && c.name == 'Uncategorized') &&
          !((c.isSystem || c.isDefault) && c.name == 'Total Budget'))
      .toList();

  CategoriesState copyWith({
    List<Category>? categories,
    bool? isLoading,
    String? errorMessage,
  }) {
    return CategoriesState(
      categories: categories ?? this.categories,
      isLoading: isLoading ?? this.isLoading,
      errorMessage: errorMessage,
    );
  }
}

class CategoriesNotifier extends StateNotifier<CategoriesState> {
  final CategoryDao _categoryDao = CategoryDao();
  final Ref _ref;

  CategoriesNotifier(this._ref) : super(CategoriesState(categories: [], isLoading: true)) {
    loadCategories();
  }

  Future<void> loadCategories() async {
    try {
      state = state.copyWith(isLoading: true);
      final list = await _categoryDao.getAllCategories();
      state = CategoriesState(categories: list, isLoading: false);
    } catch (e) {
      state = state.copyWith(isLoading: false, errorMessage: 'Failed to load categories: $e');
    }
  }

  Future<int?> addCategory(Category category) async {
    try {
      final id = await _categoryDao.insertCategory(category);
      await loadCategories();
      return id;
    } catch (e) {
      state = state.copyWith(errorMessage: 'Failed to add category: $e');
      return null;
    }
  }

  Future<bool> updateCategory(Category category) async {
    try {
      await _categoryDao.updateCategory(category);
      await loadCategories();
      // The Dashboard pie keeps the names and colours it read last (AN-08); only when it is open.
      if (mounted && _ref.exists(analyticsProvider)) _ref.read(analyticsProvider.notifier).refreshAnalytics();
      return true;
    } catch (e) {
      state = state.copyWith(errorMessage: 'Failed to update category: $e');
      return false;
    }
  }

  Future<CategoryUsage> getUsage(int id) => _categoryDao.getUsage(id);

  /// Removes [id] using an explicit [action]; never picks a category on the
  /// user's behalf. Returns false (and sets [CategoriesState.errorMessage])
  /// when the operation fails; the database is left untouched in that case.
  Future<bool> deleteCategory(
    int id, {
    CategoryDeleteAction action = CategoryDeleteAction.archive,
    int? targetId,
  }) async {
    try {
      final rows = await _categoryDao.deleteCategory(id, action: action, targetId: targetId);
      if (rows > 0) {
        await loadCategories();
        _ref.read(transactionsProvider.notifier).loadTransactions();
        return true;
      }
      state = state.copyWith(errorMessage: 'Failed to delete category.');
      return false;
    } catch (e) {
      state = state.copyWith(errorMessage: _friendly(e));
      return false;
    }
  }

  Future<bool> restoreCategory(int id) async {
    try {
      await _categoryDao.restoreCategory(id);
      await loadCategories();
      return true;
    } catch (e) {
      state = state.copyWith(errorMessage: _friendly(e));
      return false;
    }
  }

  String _friendly(Object e) =>
      e is StateError ? e.message : (e is ArgumentError ? '${e.message}' : 'Category change failed: $e');
}

final categoriesProvider = StateNotifierProvider<CategoriesNotifier, CategoriesState>((ref) {
  return CategoriesNotifier(ref);
});
