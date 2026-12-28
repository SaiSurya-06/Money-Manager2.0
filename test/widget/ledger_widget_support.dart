import 'package:money_manager/models/account.dart';
import 'package:money_manager/models/category.dart';
import 'package:money_manager/models/transaction.dart';
import 'package:money_manager/providers/accounts_provider.dart';
import 'package:money_manager/providers/auth_provider.dart';
import 'package:money_manager/providers/categories_provider.dart';
import 'package:money_manager/providers/transactions_provider.dart';

/// Disposable INR fixture shared by the Day 2 widget tests (#18, #48).
Account testBank() => Account(
      id: 1,
      name: 'UAT_Bank',
      type: 'Bank',
      balance: 10000,
      icon: 'account_balance',
      color: '#1E88E5',
      isShared: false,
      createdAt: DateTime(2026, 1, 1),
    );

const testFood = Category(
  id: 1,
  name: 'Food',
  icon: 'restaurant',
  color: '#E53935',
  isDefault: true,
);

Transaction testExpense(
  int id,
  String title, {
  DateTime? date,
  double amount = 250,
  int categoryId = 1,
  String recurrence = 'none',
  DateTime? recurrenceEndDate,
}) =>
    Transaction(
      id: id,
      accountId: 1,
      categoryId: categoryId,
      title: title,
      amount: amount,
      type: 'expense',
      date: date ?? DateTime.now(),
      recurrence: recurrence,
      recurrenceEndDate: recurrenceEndDate,
      isPrivate: false,
      createdAt: DateTime(2026, 1, 1),
    );

class TestAccounts extends AccountsNotifier {
  TestAccounts(List<Account> accounts) {
    state = AccountsState(accounts: accounts);
  }

  @override
  Future<void> loadAccounts() async {}
}

class TestCategories extends CategoriesNotifier {
  TestCategories(super.ref, List<Category> categories) {
    state = CategoriesState(categories: categories, isLoading: false);
  }

  @override
  Future<void> loadCategories() async {}

  /// What a reload after "add" or "rename" would publish.
  void setCategories(List<Category> categories) {
    state = CategoriesState(categories: categories, isLoading: false);
  }
}

class TestAuth extends AuthNotifier {
  @override
  Future<void> checkProfile() async {}
}

/// Keeps rows in memory. [deleteTransaction] raises isLoading first, the
/// reload that used to replace the list with a spinner (#18).
class TestTransactions extends TransactionsNotifier {
  /// [upcoming] are projected recurring rows (negative ids), shown but never recorded.
  TestTransactions(super.ref, List<Transaction> rows,
      {List<Transaction> upcoming = const []}) {
    state = TransactionsState(
        transactions: rows, projectedTransactions: [...rows, ...upcoming]);
  }

  /// Set to make the next add or update fail with the provider's own message.
  String? failWith;
  final added = <Map<String, Object?>>[];
  final updated = <Transaction>[];
  final deleted = <Transaction>[];
  final restored = <Transaction>[];

  @override
  Future<void> loadTransactions({bool postDue = false}) async {}

  @override
  Future<void> loadPresets() async {}

  @override
  Future<List<Transaction>> getSplitsForParent(int parentId) async => const [];

  @override
  Future<int?> addTransactionAndReturnId({
    required int accountId,
    required int categoryId,
    required String title,
    required double amount,
    required String type,
    required DateTime date,
    String? note,
    required String recurrence,
    DateTime? recurrenceEndDate,
    required bool isPrivate,
    String tags = '',
    int? transferToAccountId,
    int? subcategoryId,
    bool isBudgetIncluded = true,
    List<Map<String, dynamic>>? splits,
  }) async {
    if (failWith != null) {
      state = state.copyWith(errorMessage: failWith);
      return null;
    }
    added.add({'title': title, 'amount': amount, 'categoryId': categoryId});
    return 99;
  }

  @override
  Future<bool> updateTransaction(Transaction newTx, Transaction oldTx,
      {List<Map<String, dynamic>>? splits}) async {
    if (failWith != null) {
      state = state.copyWith(errorMessage: failWith);
      return false;
    }
    updated.add(newTx);
    return true;
  }

  @override
  Future<bool> deleteTransaction(Transaction tx) async {
    state = state.copyWith(isLoading: true);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    final rest = state.transactions.where((t) => t.id != tx.id).toList();
    deleted.add(tx);
    state = state.copyWith(
        transactions: rest, projectedTransactions: rest, isLoading: false);
    return true;
  }

  @override
  Future<bool> restoreTransaction(Transaction tx) async {
    final all = [...state.transactions, tx];
    restored.add(tx);
    state = state.copyWith(transactions: all, projectedTransactions: all);
    return true;
  }
}
