import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sqflite/sqflite.dart' show ConflictAlgorithm, DatabaseExecutor;
import '../core/database/category_rules.dart';
import '../core/database/database.dart';
import '../core/database/daos/weekly_checkin_dao.dart';
import '../core/utils/app_logger.dart';
import '../core/utils/date_helpers.dart';
import 'budgets_provider.dart';
import 'categories_provider.dart';
import '../core/database/daos/budget_dao.dart';
import '../models/category.dart';
import '../core/utils/money.dart';

/// True for a category the plan may carry a limit for: the user's own spending
/// categories, not income, person, transfer, protected or archived ones and
/// not Credit Card Payment (#33).
bool isPlannableCategory(Category c) =>
    !c.isArchived &&
    !c.isSystem &&
    c.type != 'income' &&
    c.type != 'person' &&
    c.type != 'transfer' &&
    c.name != CategoryRules.cardPaymentName;

class PlanningState {
  final int currentStep; // 0: income, 1: strategy, 2: group slider percentages, 3: category drill-down, 4: summary & confirm
  final double salary;
  final double otherIncome;
  final String strategy; // '50/30/20', 'zero_based', 'envelope', 'custom', 'ai'
  
  // Percentages (Needs, Wants, Savings, Investments, Emergency)
  final double needsPct;
  final double wantsPct;
  final double savingsPct;
  final double investmentsPct;
  final double emergencyPct;

  // Category Budgets: Category Name -> budget amount
  final Map<String, double> categoryBudgets;
  
  // Custom Category Groups: Category Name -> Group Name ('Needs', 'Wants', 'Savings', 'Investments')
  final Map<String, String> customCategoryGroups;

  /// Plan row name -> id of the category it belongs to. The id is what a saved
  /// limit belongs to, so a category renamed elsewhere keeps its one row (#28).
  final Map<String, int> categoryIds;

  /// Renames chosen in the plan screens, applied only when the plan is saved (#33).
  final Map<int, String> pendingRenames;
  
  final List<WeeklyCheckin> checkins;
  final bool isCompleted; // whether month plan exists
  final bool isLoading;
  /// A save is running. The screens stay mounted, unlike while loading (#29).
  final bool isSaving;
  /// Why loading failed; replaces the screen with a Retry.
  final String? errorMessage;
  /// Why the last save or check-in failed; shown inline with the entries kept (#29).
  final String? saveError;
  final String selectedMonth;

  PlanningState({
    this.currentStep = 0,
    this.salary = 0.0,
    this.otherIncome = 0.0,
    this.strategy = '50/30/20',
    this.needsPct = 50.0,
    this.wantsPct = 30.0,
    this.savingsPct = 20.0,
    this.investmentsPct = 0.0,
    this.emergencyPct = 0.0,
    this.categoryBudgets = const {},
    this.customCategoryGroups = const {},
    this.categoryIds = const {},
    this.pendingRenames = const {},
    this.checkins = const [],
    this.isCompleted = false,
    this.isLoading = false,
    this.isSaving = false,
    this.errorMessage,
    this.saveError,
    required this.selectedMonth,
  });

  /// Compared in hundredths of a percent: decimal shares can sum to
  /// 99.99999999999999 (#55). N equal shares, each the nearest hundredth to
  /// 1/N (three of 33.33%), are complete too: no hundredth split can do better (#30).
  bool get splitIsComplete {
    final shares = [needsPct, wantsPct, savingsPct, investmentsPct, emergencyPct]
        .map((pct) => (pct * 100).round())
        .where((share) => share != 0)
        .toList();
    final total = shares.fold(0, (sum, share) => sum + share);
    if (total == 10000) return true;
    return shares.length > 1 &&
        shares.every((share) => share == shares.first) &&
        shares.first == (10000 / shares.length).round();
  }

  PlanningState copyWith({
    int? currentStep,
    double? salary,
    double? otherIncome,
    String? strategy,
    double? needsPct,
    double? wantsPct,
    double? savingsPct,
    double? investmentsPct,
    double? emergencyPct,
    Map<String, double>? categoryBudgets,
    Map<String, String>? customCategoryGroups,
    Map<String, int>? categoryIds,
    Map<int, String>? pendingRenames,
    List<WeeklyCheckin>? checkins,
    bool? isCompleted,
    bool? isLoading,
    bool? isSaving,
    String? errorMessage,
    String? saveError,
    String? selectedMonth,
  }) {
    return PlanningState(
      currentStep: currentStep ?? this.currentStep,
      salary: salary ?? this.salary,
      otherIncome: otherIncome ?? this.otherIncome,
      strategy: strategy ?? this.strategy,
      needsPct: needsPct ?? this.needsPct,
      wantsPct: wantsPct ?? this.wantsPct,
      savingsPct: savingsPct ?? this.savingsPct,
      investmentsPct: investmentsPct ?? this.investmentsPct,
      emergencyPct: emergencyPct ?? this.emergencyPct,
      categoryBudgets: categoryBudgets ?? this.categoryBudgets,
      customCategoryGroups: customCategoryGroups ?? this.customCategoryGroups,
      categoryIds: categoryIds ?? this.categoryIds,
      pendingRenames: pendingRenames ?? this.pendingRenames,
      checkins: checkins ?? this.checkins,
      isCompleted: isCompleted ?? this.isCompleted,
      isLoading: isLoading ?? this.isLoading,
      isSaving: isSaving ?? this.isSaving,
      errorMessage: errorMessage,
      saveError: saveError,
      selectedMonth: selectedMonth ?? this.selectedMonth,
    );
  }
}

class PlanningStateNotifier extends StateNotifier<PlanningState> {
  final Ref _ref;
  final WeeklyCheckinDao _checkinDao = WeeklyCheckinDao();

  PlanningStateNotifier(this._ref)
      : super(PlanningState(
          selectedMonth: DateHelpers.toMonthString(_ref.read(budgetsClockProvider)()),
        )) {
    loadPlanningMeta();
    loadWeeklyCheckins();
    // A category renamed in Categories keeps its row here (#28).
    _ref.listen(categoriesProvider.select((s) => s.categories), (_, categories) {
      if (mounted) _followRenames(categories);
    });
  }

  /// Re-keys plan rows whose category was renamed elsewhere, by category id.
  void _followRenames(List<Category> categories) {
    final names = {for (final c in categories) if (c.id != null) c.id!: c.name};
    final budgets = Map<String, double>.from(state.categoryBudgets);
    final groups = Map<String, String>.from(state.customCategoryGroups);
    final ids = Map<String, int>.from(state.categoryIds);
    var changed = false;
    for (final entry in state.categoryIds.entries.toList()) {
      final current = names[entry.value];
      // A rename staged here is deliberately ahead of the stored name.
      if (current == null || current == entry.key || state.pendingRenames.containsKey(entry.value)) {
        continue;
      }
      ids.remove(entry.key);
      ids[current] = entry.value;
      final amount = budgets.remove(entry.key);
      if (amount != null) budgets[current] = amount;
      final group = groups.remove(entry.key);
      if (group != null) groups[current] = group;
      changed = true;
    }
    if (changed) {
      state = state.copyWith(categoryBudgets: budgets, customCategoryGroups: groups, categoryIds: ids);
    }
  }

  /// The id of the stored category called [name], if there is one.
  int? _storedCategoryId(String name) {
    final lower = name.toLowerCase();
    final matches = _ref
        .read(categoriesProvider)
        .categories
        .where((c) => c.id != null && c.name.toLowerCase() == lower)
        .toList()
      ..sort((a, b) => (a.isArchived ? 1 : 0) - (b.isArchived ? 1 : 0));
    return matches.isEmpty ? null : matches.first.id;
  }

  Map<String, int> _bound(String name) {
    final id = state.categoryIds[name] ?? _storedCategoryId(name);
    return id == null ? state.categoryIds : {...state.categoryIds, name: id};
  }

  Future<void> changeMonth(String month) async {
    if (state.selectedMonth == month) return;
    state = PlanningState(selectedMonth: month, isLoading: true);
    await loadPlanningMeta();
    await loadWeeklyCheckins();
  }

  int _planLoadGeneration = 0;

  /// Categories taken out of the plan since it was loaded; their budgets are
  /// deleted when the plan is saved (#58).
  final Set<String> _removed = {};
  final Set<int> _removedIds = {};

  Future<void> loadPlanningMeta() async {
    final generation = ++_planLoadGeneration;
    final month = state.selectedMonth;
    _removed.clear();
    _removedIds.clear();
    try {
      state = state.copyWith(isLoading: true);
      final db = await AppDatabase.instance.database;
      final results = await db.query(
        'planning_meta',
        where: 'month = ?',
        whereArgs: [month],
      );

      final budgets = await BudgetDao().getBudgetsForMonth(month);
      if (!mounted || generation != _planLoadGeneration) return;
      if (results.isNotEmpty) {
        final row = results.first;
        
        // Also load planned category budgets for this month
        // Read from the database: categoriesProvider may not have loaded yet (#23).
        final categories = (await db.query('category')).map(Category.fromMap).toList();
        if (!mounted || generation != _planLoadGeneration) return;

        final Map<String, double> categoryBudgets = {};
        final Map<String, String> customCategoryGroups = {};
        final Map<String, int> categoryIds = {};
        for (var b in budgets) {
          final cat = categories.firstWhere((c) => c.id == b.categoryId, orElse: () => const Category(id: -99, name: 'Unknown', icon: '', color: '', isDefault: false));
          if (cat.id != -99) {
            categoryBudgets[cat.name] = b.limitAmount;
            categoryIds[cat.name] = cat.id!;
            if (b.groupName != null) {
              customCategoryGroups[cat.name] = b.groupName!;
            }
          }
        }

        state = state.copyWith(
          salary: row['estimated_income_minor'] is int && row['estimated_income_minor'] != 0
              ? (row['estimated_income_minor'] as int) / 100
              : (row['estimated_income'] as num).toDouble(),
          otherIncome: 0,
          strategy: row['strategy'] as String,
          needsPct: (row['needs_pct'] as num).toDouble(),
          wantsPct: (row['wants_pct'] as num).toDouble(),
          savingsPct: (row['savings_pct'] as num).toDouble(),
          investmentsPct: (row['investments_pct'] as num).toDouble(),
          emergencyPct: (row['emergency_pct'] as num).toDouble(),
          categoryBudgets: categoryBudgets,
          customCategoryGroups: customCategoryGroups,
          categoryIds: categoryIds,
          pendingRenames: const {},
          isCompleted: row['is_completed'] == 1,
          isLoading: false,
        );
      } else {
        // Fallback: Check if budgets exist in existing budget table for this month, if so mark isCompleted
        if (budgets.isNotEmpty) {
          state = state.copyWith(isCompleted: true, isLoading: false);
        } else {
          state = state.copyWith(isCompleted: false, isLoading: false);
        }
      }
    } catch (e) {
      if (mounted && generation == _planLoadGeneration) {
        state = state.copyWith(isLoading: false, errorMessage: 'Failed to load planning data: $e');
      }
    }
  }

  Future<void> loadWeeklyCheckins() async {
    try {
      final list = await _checkinDao.getAllCheckins();
      state = state.copyWith(checkins: list);
    } catch (_) {}
  }

  void updateSalary(double amount) => state = state.copyWith(salary: amount);
  void updateOtherIncome(double amount) => state = state.copyWith(otherIncome: amount);
  
  void selectStrategy(String strategy) {
    double n = 50.0, w = 30.0, s = 20.0, inv = 0.0, em = 0.0;
    if (strategy == '50/30/20') {
      n = 50.0; w = 30.0; s = 20.0; inv = 0.0; em = 0.0;
    } else if (strategy == 'zero_based') {
      n = 60.0; w = 20.0; s = 10.0; inv = 10.0; em = 0.0;
    } else if (strategy == 'envelope') {
      n = 45.0; w = 25.0; s = 15.0; inv = 10.0; em = 5.0;
    }
    state = state.copyWith(
      strategy: strategy,
      needsPct: n,
      wantsPct: w,
      savingsPct: s,
      investmentsPct: inv,
      emergencyPct: em,
    );
  }

  void updatePercentages({
    double? needs,
    double? wants,
    double? savings,
    double? investments,
    double? emergency,
  }) {
    state = state.copyWith(
      needsPct: needs ?? state.needsPct,
      wantsPct: wants ?? state.wantsPct,
      savingsPct: savings ?? state.savingsPct,
      investmentsPct: investments ?? state.investmentsPct,
      emergencyPct: emergency ?? state.emergencyPct,
    );
  }

  void updateCategoryBudget(String name, double amount) {
    final Map<String, double> updated = Map.from(state.categoryBudgets);
    updated[name] = amount;
    _removed.remove(name);
    final ids = _bound(name);
    final id = ids[name];
    if (id != null) _removedIds.remove(id);
    state = state.copyWith(categoryBudgets: updated, categoryIds: ids);
  }

  void removeCategoryBudget(String name) {
    final Map<String, double> updated = Map.from(state.categoryBudgets);
    updated.remove(name);
    final id = _bound(name)[name];
    if (id != null) {
      _removedIds.add(id);
    } else {
      _removed.add(name);
    }
    final Map<String, String> updatedGroups = Map.from(state.customCategoryGroups);
    updatedGroups.remove(name);
    final ids = Map<String, int>.from(state.categoryIds)..remove(name);
    state = state.copyWith(
        categoryBudgets: updated, customCategoryGroups: updatedGroups, categoryIds: ids);
  }

  /// Stages the rename: nothing is written to the categories until the plan is
  /// saved, so cancelling leaves them as they were (#33).
  void renameCategoryBudget(String oldName, String newName) {
    final Map<String, double> updated = Map.from(state.categoryBudgets);
    if (updated.containsKey(oldName)) {
      final val = updated.remove(oldName)!;
      updated[newName] = val;
    }
    final Map<String, String> updatedGroups = Map.from(state.customCategoryGroups);
    if (updatedGroups.containsKey(oldName)) {
      final grp = updatedGroups.remove(oldName)!;
      updatedGroups[newName] = grp;
    }
    final ids = Map<String, int>.from(_bound(oldName));
    final id = ids.remove(oldName);
    final renames = Map<int, String>.from(state.pendingRenames);
    if (id != null) {
      ids[newName] = id;
      renames[id] = newName;
    }
    state = state.copyWith(
        categoryBudgets: updated,
        customCategoryGroups: updatedGroups,
        categoryIds: ids,
        pendingRenames: renames);
  }

  void setCustomCategoryGroup(String name, String groupName) {
    final Map<String, String> updatedGroups = Map.from(state.customCategoryGroups);
    updatedGroups[name] = groupName;
    state = state.copyWith(customCategoryGroups: updatedGroups);
  }

  void setStep(int step) => state = state.copyWith(currentStep: step);

  Future<int?> _categoryIdByName(DatabaseExecutor db, String name) async {
    final rows = await db.query('category',
        columns: ['id'],
        where: 'LOWER(name) = ?',
        whereArgs: [name.toLowerCase()],
        orderBy: 'is_archived ASC, id ASC',
        limit: 1);
    return rows.isEmpty ? null : rows.first['id'] as int;
  }

  /// The category a plan row belongs to: its bound id while that still exists,
  /// otherwise the category of that name, otherwise a new one.
  Future<int> _categoryIdFor(DatabaseExecutor txn, PlanningState plan, String name) async {
    final bound = plan.categoryIds[name];
    if (bound != null &&
        (await txn.query('category', columns: ['id'], where: 'id = ?', whereArgs: [bound]))
            .isNotEmpty) {
      return bound;
    }
    return await _categoryIdByName(txn, name) ??
        await txn.insert(
            'category',
            Category(
              name: name,
              icon: 'account_balance_wallet',
              color: '607D8B',
              isDefault: false,
              type: 'expense',
            ).toMap()
              ..remove('id'));
  }

  /// Stores the whole plan in one transaction: meta, renamed and new
  /// categories, every limit, and the deletion of removed limits. False means
  /// nothing was stored; the entered values stay in [state] with [PlanningState.saveError].
  Future<bool> commitPlanToDatabase() async {
    final plan = state;
    final month = plan.selectedMonth;
    try {
      state = state.copyWith(isSaving: true);
      final db = await AppDatabase.instance.database;
      await db.transaction((txn) async {
        await txn.insert(
          'planning_meta',
          {
            'month': month,
            'estimated_income': plan.salary + plan.otherIncome,
            'estimated_income_minor': Money.fromMajorUnits(plan.salary).minorUnits +
                Money.fromMajorUnits(plan.otherIncome).minorUnits,
            'strategy': plan.strategy,
            'needs_pct': plan.needsPct,
            'wants_pct': plan.wantsPct,
            'savings_pct': plan.savingsPct,
            'investments_pct': plan.investmentsPct,
            'emergency_pct': plan.emergencyPct,
            'is_completed': 1,
            'updated_at': DateTime.now().toIso8601String(),
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );

        for (final rename in plan.pendingRenames.entries) {
          final taken = await txn.query('category',
              columns: ['id'],
              where: 'LOWER(name) = ? AND id != ?',
              whereArgs: [rename.value.toLowerCase(), rename.key],
              limit: 1);
          if (taken.isNotEmpty) {
            throw StateError('Another category is already called "${rename.value}".');
          }
          final changed = await txn.update('category', {'name': rename.value},
              where: 'id = ? AND is_system = 0', whereArgs: [rename.key]);
          if (changed == 0) {
            throw StateError('"${rename.value}" cannot be renamed.');
          }
        }

        final removedIds = {..._removedIds};
        for (final name in _removed) {
          final id = await _categoryIdByName(txn, name);
          if (id != null) removedIds.add(id);
        }
        for (final id in removedIds) {
          await txn.delete('budget',
              where: 'category_id = ? AND month = ?', whereArgs: [id, month]);
        }

        for (final entry in plan.categoryBudgets.entries) {
          final id = await _categoryIdFor(txn, plan, entry.key);
          await BudgetDao.upsert(txn,
              categoryId: id,
              month: month,
              limitMinor: Money.fromMajorUnits(entry.value).minorUnits,
              recurrence: 'monthly',
              groupName: plan.customCategoryGroups[entry.key] ??
                  _classifyToGroup(entry.key));
        }
      });
    } catch (e, stack) {
      AppLogger.e('Saving the plan failed', error: e, stackTrace: stack, tag: 'Planning');
      state = state.copyWith(
          isSaving: false,
          saveError: e is StateError
              ? e.message
              : 'The plan could not be saved. Nothing was changed; your entries are still here.');
      return false;
    }

    _removed.clear();
    _removedIds.clear();
    state = state.copyWith(
        isCompleted: true, isSaving: false, currentStep: 0, pendingRenames: const {});
    await _ref.read(categoriesProvider.notifier).loadCategories();
    await _ref.read(budgetsProvider.notifier).loadBudgetsForCurrentMonth();
    return true;
  }

  String _classifyToGroup(String categoryName) {
    final name = categoryName.toLowerCase();
    if (name.contains('rent') || name.contains('bill') || name.contains('utility') || name.contains('utilities') || name.contains('electricity') || name.contains('internet') || name.contains('water') || name.contains('insurance')) {
      return 'Needs';
    }
    if (name.contains('food') || name.contains('shopping') || name.contains('entertainment') || name.contains('dining') || name.contains('movie') || name.contains('travel')) {
      return 'Wants';
    }
    if (name.contains('saving') || name.contains('emergency')) {
      return 'Savings';
    }
    if (name.contains('invest') || name.contains('stock') || name.contains('mutual')) {
      return 'Investments';
    }
    return 'Wants';
  }

  /// False when the check-in was not stored; the entries stay with the user (#29).
  Future<bool> submitWeeklyCheckin(String mood, String? tags, String? notes) async {
    try {
      state = state.copyWith(isSaving: true);
      
      // Calculate current Sunday date
      final now = DateTime.now();
      final sunday = now.add(Duration(days: 7 - now.weekday));
      final sundayStr = sunday.toIso8601String().substring(0, 10);

      final checkin = WeeklyCheckin(
        weekEndDate: sundayStr,
        mood: mood,
        reasonTags: tags,
        notes: notes,
        createdAt: DateTime.now(),
      );

      await _checkinDao.insertCheckin(checkin);
      await loadWeeklyCheckins();
      state = state.copyWith(isSaving: false);
      return true;
    } catch (e, stack) {
      AppLogger.e('Saving the check-in failed', error: e, stackTrace: stack, tag: 'Planning');
      state = state.copyWith(
          isSaving: false, saveError: 'The check-in could not be saved. Please try again.');
      return false;
    }
  }

  /// Removes this month's plan and every budget of the month, so planning
  /// again starts clean. False means nothing was removed (#32).
  Future<bool> resetPlanForMonth() async {
    final month = state.selectedMonth;
    try {
      final db = await AppDatabase.instance.database;
      await db.transaction((txn) async {
        await txn.delete('budget', where: 'month = ?', whereArgs: [month]);
        await txn.delete('planning_meta', where: 'month = ?', whereArgs: [month]);
      });
    } catch (e, stack) {
      AppLogger.e('Resetting the plan failed', error: e, stackTrace: stack, tag: 'Planning');
      state = state.copyWith(saveError: 'The plan could not be reset. Nothing was changed.');
      return false;
    }
    resetPlan();
    await _ref.read(budgetsProvider.notifier).loadBudgetsForCurrentMonth();
    return true;
  }

  void resetPlan() {
    _removed.clear();
    _removedIds.clear();
    state = state.copyWith(
      isCompleted: false,
      currentStep: 0,
      salary: 0.0,
      otherIncome: 0.0,
      strategy: '50/30/20',
      needsPct: 50.0,
      wantsPct: 30.0,
      savingsPct: 20.0,
      investmentsPct: 0.0,
      emergencyPct: 0.0,
      categoryBudgets: {},
      customCategoryGroups: {},
      categoryIds: {},
      pendingRenames: {},
    );
  }
}

final planningStateProvider = StateNotifierProvider<PlanningStateNotifier, PlanningState>((ref) {
  return PlanningStateNotifier(ref);
});
