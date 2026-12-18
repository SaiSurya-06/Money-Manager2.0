import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/core/database/daos/budget_dao.dart';
import 'package:money_manager/core/notifications/notification_service.dart';
import 'package:money_manager/providers/transactions_provider.dart';

import 'real_ledger_support.dart';

/// Records what the app asks Android to show; nothing reaches a device.
class _Plugin extends Fake implements FlutterLocalNotificationsPlugin {
  final shown = <({String? title, String? body})>[];

  @override
  Future<void> show(int id, String? title, String? body, NotificationDetails? notificationDetails,
      {String? payload}) async {
    shown.add((title: title, body: body));
  }
}

/// Audit v2 No. 72, end to end: saving a split expense through the real provider checks the
/// category limit and the budget of each part's category, not the hidden parent's.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late RealLedger ledger;
  late _Plugin plugin;

  setUp(() async {
    ledger = await RealLedger.open();
    plugin = _Plugin();
    NotificationService.instance.plugin = plugin;
  });

  tearDown(() async {
    // The provider reloads accounts in the background after a save; let it finish before closing.
    await Future<void>.delayed(const Duration(milliseconds: 150));
    await ledger.dispose();
  });

  Future<int> category(String name, {double? limit}) => ledger.db.insert('category', {
        'name': name, 'icon': 'x', 'color': '000000', 'type': 'expense',
        if (limit != null) ...{'spending_limit': limit, 'spending_limit_minor': (limit * 100).round()},
      });

  test('a split expense alerts for the categories its parts went to', () async {
    final bank = await ledger.account('Bank');
    final parent = await category('Hidden split parent');
    final food = await category('Alert Food', limit: 50);
    final fuel = await category('Alert Fuel');
    await BudgetDao.upsert(ledger.db, categoryId: fuel, month: '2026-12', limitMinor: 10000);

    final container = ProviderContainer();
    addTearDown(container.dispose);
    final transactions = container.read(transactionsProvider.notifier);
    for (var i = 0; i < 200 && container.read(transactionsProvider).isLoading; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 30));
    }
    expect(container.read(transactionsProvider).isLoading, isFalse);

    // Rs 175 split into Food 90 (over its Rs 50 limit) and Fuel 85 (85% of its Rs 100 budget).
    final id = await transactions.addTransactionAndReturnId(
      accountId: bank, categoryId: parent, title: 'Trip', amount: 175, type: 'expense',
      date: DateTime(2026, 12, 10), recurrence: 'none', isPrivate: false,
      splits: [
        {'categoryId': food, 'amount': 90.0},
        {'categoryId': fuel, 'amount': 85.0},
      ],
    );
    expect(id, isNotNull);

    expect(plugin.shown, hasLength(2));
    final limitAlert = plugin.shown.singleWhere((n) => n.title == 'Category Limit Exceeded');
    expect(limitAlert.body, contains('Alert Food'));
    final budgetAlert = plugin.shown.singleWhere((n) => n.title == 'Budget Warning');
    expect(budgetAlert.body, allOf(contains('Alert Fuel'), contains('80%')));
    expect(plugin.shown.any((n) => n.body!.contains('Hidden split parent')), isFalse);
  });
}
