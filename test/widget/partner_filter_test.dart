import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/models/account.dart';
import 'package:money_manager/pages/partners/partner_detail_page.dart';
import 'package:money_manager/pages/partners/partners_page.dart';
import 'package:money_manager/providers/partner_sync_provider.dart';

class _Partner extends PartnerSyncNotifier {
  _Partner(super.ref);
  void show(List<PartnerTransaction> rows) => state = state.copyWith(
      isConnected: true, lastSyncTime: DateTime.now(), partnerName: 'UAT_Partner', partnerCurrency: 'INR', partnerAccounts: [_bank], partnerTransactions: rows);
}

final _bank = Account(name: 'UAT_Bank', type: 'Bank', balance: 0, icon: 'x', color: '#1565C0', isShared: true, createdAt: DateTime(2026));

void main() {
  final now = DateTime.now();
  PartnerTransaction row(String title, {String type = 'expense', String account = 'UAT_Bank', String category = 'UAT_Food', DateTime? date}) =>
      PartnerTransaction(
          title: title, amount: 100, type: type, date: date ?? now, recurrence: 'none', accountName: account,
          categoryName: category, categoryIcon: 'category', categoryColor: '757575');
  final rows = [
    row('UAT_Lunch'),
    row('UAT_Salary', type: 'income', category: 'UAT_Pay'),
    row('UAT_Old', date: DateTime(now.year, now.month - 1, 10)),
    row('UAT_Cab', account: 'UAT_Card', category: 'UAT_Travel'),
  ];

  Future<_Partner> open(WidgetTester tester, Widget page) async {
    tester.view.physicalSize = const Size(900, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    late _Partner partner;
    await tester.pumpWidget(ProviderScope(
      overrides: [partnerSyncProvider.overrideWith((ref) => partner = _Partner(ref))],
      child: MaterialApp(home: page),
    ));
    await tester.pump(const Duration(seconds: 1)); // the saved state, of which there is none, is read first
    partner.show(rows);
    await tester.pump(const Duration(seconds: 1));
    return partner;
  }

  Finder button() => find.byWidgetPredicate((w) => w is IconButton && (w.tooltip ?? '').startsWith('Filters'));
  Future<void> choose(WidgetTester tester, List<String> labels) async {
    await tester.tap(button());
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    for (final label in labels) {
      await tester.tap(find.text(label).last);
      await tester.pump(const Duration(seconds: 1));
    }
  }

  void expectShown(List<String> titles) {
    for (final r in rows) {
      expect(find.text(r.title), titles.contains(r.title) ? findsOneWidget : findsNothing, reason: r.title);
    }
  }

  testWidgets('the ledger is narrowed by type, date, account and category, and cleared again', (tester) async {
    final partner = await open(tester, const PartnersPage());
    await tester.tap(find.text('Ledger'));
    await tester.pump(const Duration(seconds: 1));
    expectShown(['UAT_Lunch', 'UAT_Salary', 'UAT_Old', 'UAT_Cab']);

    await choose(tester, ['Expense', 'This month', 'Show 2 transactions']);
    expectShown(['UAT_Lunch', 'UAT_Cab']);
    expect(find.byTooltip('Filters, 2 on'), findsOneWidget);

    await choose(tester, ['UAT_Card', 'Show 1 transaction']);
    expectShown(['UAT_Cab']);

    // The card is no longer shared: its filter goes, the other two stay.
    partner.show([for (final r in rows) if (r.accountName != 'UAT_Card') r]);
    await tester.pump(const Duration(seconds: 1));
    expectShown(['UAT_Lunch']);
    partner.show(rows);
    await tester.pump(const Duration(seconds: 1));

    await choose(tester, ['Clear all']);
    expectShown(['UAT_Lunch', 'UAT_Salary', 'UAT_Old', 'UAT_Cab']);
    expect(find.byTooltip('Filters'), findsOneWidget);
  });

  testWidgets('one account of the partner has the same filter, without the choice of accounts', (tester) async {
    await open(tester, PartnerDetailPage(account: _bank));
    expectShown(['UAT_Lunch', 'UAT_Salary', 'UAT_Old']);
    await choose(tester, []);
    expect(find.text('Accounts'), findsNothing);
    await tester.tap(find.text('Income'));
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('Show 1 transaction'));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expectShown(['UAT_Salary']);
  });
}
