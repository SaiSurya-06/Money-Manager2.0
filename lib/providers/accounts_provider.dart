import '../core/finance/net_worth.dart';
import 'debts_provider.dart';
import 'savings_goals_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/database/daos/account_dao.dart';
import '../core/utils/app_logger.dart';
import '../models/account.dart';

class AccountsState {
  final List<Account> accounts;
  final bool isLoading;
  final String? errorMessage;
  final bool showArchivedOnly;
  final List<int> activeAccountOrder;

  AccountsState({
    required this.accounts,
    this.isLoading = false,
    this.errorMessage,
    this.showArchivedOnly = false,
    this.activeAccountOrder = const [],
  });

  List<Account> get activeAccounts =>
      accounts.where((a) => !a.isArchived).toList();
  List<Account> get archivedAccounts =>
      accounts.where((a) => a.isArchived).toList();

  List<Account> get orderedActiveAccounts {
    final active = activeAccounts;
    final byId = {for (final account in active) account.id: account};
    final ranked = activeAccountOrder.toSet();
    return [
      for (final id in activeAccountOrder)
        if (byId[id] != null) byId[id]!,
      ...active.where((account) => !ranked.contains(account.id)),
    ];
  }

  AccountsState copyWith({
    List<Account>? accounts,
    bool? isLoading,
    String? errorMessage,
    bool? showArchivedOnly,
    List<int>? activeAccountOrder,
  }) {
    return AccountsState(
      accounts: accounts ?? this.accounts,
      isLoading: isLoading ?? this.isLoading,
      errorMessage: errorMessage,
      showArchivedOnly: showArchivedOnly ?? this.showArchivedOnly,
      activeAccountOrder: activeAccountOrder ?? this.activeAccountOrder,
    );
  }
}

class AccountsNotifier extends StateNotifier<AccountsState> {
  final AccountDao _accountDao = AccountDao();

  AccountsNotifier() : super(AccountsState(accounts: [], isLoading: true)) {
    loadAccounts();
  }

  bool _loadedOnce = false;

  /// What the user sees for a failure: our own StateError/ArgumentError text as written,
  /// anything else a plain sentence, with the detail kept in the log (Audit v2 #82).
  String _plain(String action, Object error) {
    if (error is StateError) return error.message;
    if (error is ArgumentError) return '${error.message}';
    AppLogger.w(action, error: error, tag: 'AccountsProvider');
    return '$action. Please try again.';
  }

  Future<void> loadAccounts() async {
    try {
      // The list shows a spinner only until it has rows; a refresh keeps them and the scroll position (#91).
      if (!_loadedOnce) state = state.copyWith(isLoading: true);
      final accounts = await _accountDao.getAllAccounts(includeArchived: true);
      final activeAccountOrder = await _accountDao.getActiveAccountOrder();
      if (!mounted) return;
      state = state.copyWith(
        accounts: accounts,
        activeAccountOrder: activeAccountOrder,
        isLoading: false,
        errorMessage: null,
      );
      _loadedOnce = true;
    } catch (e) {
      if (!mounted) return;
      state = state.copyWith(
          isLoading: false, errorMessage: _plain('Could not load the accounts', e));
    }
  }

  Future<void> saveActiveAccountOrder(List<int> ids) async {
    await _accountDao.saveActiveAccountOrder(ids);
    if (mounted) state = state.copyWith(activeAccountOrder: List.of(ids));
  }

  void toggleArchivedFilter(bool showArchivedOnly) {
    state = state.copyWith(showArchivedOnly: showArchivedOnly);
  }

  Future<int?> addAccount(
    String name,
    String type,
    double balance,
    String icon,
    String color,
    bool isShared, [
    double? limitAmount,
    int? billingCycleStartDay,
    int? statementDueDay,
    double? minimumDue,
    String? billingConfiguration,
  ]) async {
    try {
      final newAccount = Account(
        name: name,
        type: type,
        balance: balance,
        icon: icon,
        color: color,
        isShared: isShared,
        createdAt: DateTime.now(),
        limitAmount: limitAmount,
        billingCycleStartDay: billingCycleStartDay,
        statementDueDay: statementDueDay,
        minimumDue: minimumDue,
        billingConfiguration: billingConfiguration,
      );
      final id = await _accountDao.insertAccount(newAccount);
      await loadAccounts();
      return id;
    } catch (e) {
      state = state.copyWith(errorMessage: _plain('Could not add the account', e));
      return null;
    }
  }

  Future<bool> updateAccount(
    Account account, {
    bool updateBalance = false,
    Account? billingPrevious,
  }) async {
    try {
      final count = await _accountDao.updateAccount(account,
          updateBalance: updateBalance, billingPrevious: billingPrevious);
      if (count == 0) return false;
      await loadAccounts();
      return true;
    } catch (e) {
      state = state.copyWith(errorMessage: _plain('Could not update the account', e));
      return false;
    }
  }

  Future<int> getTransactionCount(int accountId) async {
    return await _accountDao.getTransactionCountForAccount(accountId);
  }

  /// Archives the account.
  Future<bool> archiveAccount(int id) async {
    try {
      await _accountDao.archiveAccount(id);
      await loadAccounts();
      return true;
    } catch (e) {
      state = state.copyWith(errorMessage: _plain('Could not archive the account', e));
      return false;
    }
  }

  /// Restores an archived account.
  Future<bool> restoreAccount(int id) async {
    try {
      await _accountDao.restoreAccount(id);
      await loadAccounts();
      return true;
    } catch (e) {
      state = state.copyWith(errorMessage: _plain('Could not restore the account', e));
      return false;
    }
  }

  /// Safe deletion: will fail with informative message if transactions exist.
  Future<bool> deleteAccount(int id) async {
    try {
      final txCount = await _accountDao.getTransactionCountForAccount(id);
      if (txCount > 0) {
        state = state.copyWith(
          errorMessage:
              'Cannot delete account with $txCount existing transactions. Please archive it instead.',
        );
        return false;
      }
      await _accountDao.deleteAccount(id);
      await loadAccounts();
      return true;
    } catch (e) {
      state = state.copyWith(errorMessage: _plain('Could not delete the account', e));
      return false;
    }
  }
}

final accountsProvider =
    StateNotifierProvider<AccountsNotifier, AccountsState>((ref) {
  return AccountsNotifier();
});

/// What the cards hold in total: negative while something is owed.
final activeCardBalanceMinorProvider = Provider<int>((ref) =>
    NetWorth(ref.watch(accountsProvider.select((state) => state.accounts)), const [], const []).cardsMinor);

/// Current net worth in minor units. Historical chart scope is independent.
final activeNetWorthMinorProvider = Provider<int>((ref) {
  return NetWorth(
    ref.watch(accountsProvider.select((state) => state.accounts)),
    ref.watch(debtsProvider.select((state) => state.debts)),
    ref.watch(savingsGoalsProvider.select((state) => state.goals)),
  ).minor;
});
