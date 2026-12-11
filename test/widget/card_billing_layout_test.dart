import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/core/credit_cards/card_billing.dart';
import 'package:money_manager/models/account.dart';
import 'package:money_manager/pages/accounts/account_billing_card.dart';
import 'package:money_manager/providers/card_billing_provider.dart';
import 'package:money_manager/theme/app_theme.dart';

void main() {
  final today = DateTime.utc(2026, 12, 11);
  final account = Account(
    id: 1,
    name: 'Travel credit card',
    type: 'Credit Card',
    balance: -16000,
    openingBalanceMinor: -1600000,
    icon: 'credit_card',
    color: '#D4AF37',
    isShared: false,
    createdAt: DateTime.utc(2026, 11, 30),
    limitAmount: 100000,
    billingConfiguration: BillingConfiguration(
      enabled: true,
      initialOutstanding: 1600000,
      initialBilled: 600000,
      initialDue: DateTime.utc(2026, 12, 5),
      rules: [BillingRule(DateTime.utc(2026, 11, 30), 15, 5)],
    ).encode(),
  );

  for (final (dark, width, scale) in [
    (true, 390.0, 1.0),
    (false, 320.0, 2.0)
  ]) {
    testWidgets('statement fits at width $width and text scale $scale',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      final capture = Platform.environment['CAPTURE_CARD_BILLING'] == '1';
      tester.view.physicalSize =
          Size(width, capture ? (dark ? 610 : 1140) : 920);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      if (capture) {
        await tester.runAsync(() async {
          final font = FontLoader('Roboto')
            ..addFont(rootBundle.load('assets/fonts/NotoSans-Regular.ttf'));
          await font.load();
          final path = Platform.environment['CARD_BILLING_ICON_FONT'];
          if (path != null) {
            final bytes = await File(path).readAsBytes();
            await (FontLoader('MaterialIcons')
                  ..addFont(Future.value(ByteData.sublistView(bytes))))
                .load();
          }
        });
      }
      final boundary = GlobalKey();
      await tester.pumpWidget(ProviderScope(
        overrides: [
          cardBillingProvider((account, today)).overrideWith(
            (_) async => CardBilling.calculate(account, [], today),
          ),
        ],
        child: MaterialApp(
          theme: dark ? AppTheme.dark : AppTheme.light,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: RepaintBoundary(
            key: boundary,
            child: Scaffold(
              appBar: AppBar(title: Text(account.name)),
              body: SingleChildScrollView(
                child: AccountBillingCard(
                    account: account,
                    date: today,
                    currency: 'INR',
                    configure: () {}),
              ),
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.text('Overdue'), findsOneWidget);
      expect(find.text('Billed amount due'), findsOneWidget);
      expect(find.text('Unbilled amount'), findsOneWidget);
      expect(tester.takeException(), isNull);
      if (capture) {
        await tester.runAsync(() async {
          final render = boundary.currentContext!.findRenderObject()!
              as RenderRepaintBoundary;
          final frame = await render.toImage(pixelRatio: 2);
          final bytes =
              (await frame.toByteData(format: ui.ImageByteFormat.png))!;
          final file = File(
              'docs/credit-card/${dark ? 'detail-dark' : 'detail-light-large-text'}.png');
          await file.writeAsBytes(bytes.buffer.asUint8List());
          frame.dispose();
        });
      }
      final info = find.byTooltip('About billed amount due');
      await tester.ensureVisible(info);
      await tester.tap(info);
      await tester.pumpAndSettle();
      expect(
          find.text(
              'The remaining unpaid amount from generated credit card statements.'),
          findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('unconfigured card retains a configuration action',
      (tester) async {
    var tapped = false;
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        home: Scaffold(
          body: AccountBillingCard(
            account: account.copyWith(billingConfiguration: null),
            date: today,
            currency: 'INR',
            configure: () => tapped = true,
          ),
        ),
      ),
    ));
    expect(find.text('Billed amount due'), findsNothing);
    await tester.tap(find.text('Configure Billing Cycle'));
    expect(tapped, isTrue);
  });
}
