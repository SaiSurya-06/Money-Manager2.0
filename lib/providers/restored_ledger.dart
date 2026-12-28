import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'accounts_provider.dart';
import 'analytics_provider.dart';
import 'auth_provider.dart';
import 'budgets_provider.dart';
import 'categories_provider.dart';
import 'debts_provider.dart';
import 'diagnostic_provider.dart';
import 'money_intelligence_provider.dart';
import 'money_map_view_model.dart';
import 'planning_state_provider.dart';
import 'savings_goals_provider.dart';
import 'transaction_templates_provider.dart';
import 'transactions_provider.dart';

/// Screens built from the ledger rather than reading it: planning, Money Map and the
/// assistant. They keep their own copy, so erase and restore must reset them (audit v2 No. 35).
final List<ProviderOrFamily> ledgerDerivedProviders = [
  planningStateProvider, moneyMapViewModelProvider, moneyIntelligenceProvider,
  analyticsProvider, diagnosticProvider,
];

/// Shows a restored ledger on every screen. The profile is read again, so the PIN is asked.
void reloadRestoredLedger(ProviderContainer container) {
  container.read(accountsProvider.notifier).loadAccounts();
  container.read(transactionsProvider.notifier).loadTransactions(postDue: true);
  container.read(authProvider.notifier).checkProfile();
  container.read(categoriesProvider.notifier).loadCategories();
  container.read(budgetsProvider.notifier).loadBudgetsForCurrentMonth();
  container.read(debtsProvider.notifier).loadDebts();
  container.read(savingsGoalsProvider.notifier).loadGoals();
  container.read(transactionTemplatesProvider.notifier).loadTemplates();
  for (final provider in ledgerDerivedProviders) {
    container.invalidate(provider);
  }
}
