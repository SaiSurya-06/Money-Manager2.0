import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/credit_cards/card_billing.dart';
import '../models/account.dart';
import '../models/transaction.dart';
import 'accounts_provider.dart';
import 'transactions_provider.dart';

final currentAccountProvider = Provider.autoDispose.family<Account?, int?>(
  (ref, id) => ref.watch(accountsProvider.select((state) {
    for (final account in state.accounts) {
      if (account.id == id) return account;
    }
    return null;
  })),
);

CardBillingSummary _calculate((Account, List<Transaction>, DateTime) input) =>
    CardBilling.calculate(input.$1, input.$2, input.$3);

final cardBillingProvider = FutureProvider.autoDispose
    .family<CardBillingSummary, (Account, DateTime)>((ref, input) {
  final records =
      ref.watch(transactionsProvider.select((state) => state.transactions));
  return compute(_calculate, (input.$1, records, input.$2));
});

bool isCardBillingEnabled(Account account) {
  final configuration = account.billingConfiguration;
  if (account.type != 'Credit Card' || configuration == null) return false;
  try {
    return BillingConfiguration.decode(configuration).enabled;
  } catch (_) {
    return false;
  }
}

// One local-day refresh for consumers, shared by the overview and details.
final billingTodayProvider = Provider.autoDispose<DateTime>((ref) {
  final now = DateTime.now();
  final midnight = DateTime(now.year, now.month, now.day + 1);
  final timer = Timer(midnight.difference(now), ref.invalidateSelf);
  final listener = AppLifecycleListener(onResume: ref.invalidateSelf);
  ref.onDispose(timer.cancel);
  ref.onDispose(listener.dispose);
  return billingDate(now);
});
