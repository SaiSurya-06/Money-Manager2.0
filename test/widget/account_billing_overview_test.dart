import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/core/credit_cards/card_billing.dart';
import 'package:money_manager/models/account.dart';
import 'package:money_manager/models/transaction.dart';
import 'package:money_manager/pages/accounts/account_card.dart';
import 'package:money_manager/providers/card_billing_provider.dart';
import 'package:money_manager/theme/app_theme.dart';

void main() {
  final day = DateTime.utc(2026, 12, 2);
  Account card(
          {int outstanding = 9034401,
          int billed = 5546100,
          double? limit = 102000}) =>
      Account(
        id: 1,
        name: 'HSBC',
        type: 'Credit Card',
        balance: -outstanding / 100,
        openingBalanceMinor: -outstanding,
        limitAmount: limit,
        icon: 'credit_card',
        color: '#D4AF37',
        isShared: false,
        createdAt: day,
        billingConfiguration: BillingConfiguration(
          enabled: true,
          initialOutstanding: outstanding,
          initialBilled: billed,
          initialDue: billed > 0 ? DateTime.utc(2026, 12, 5) : null,
          rules: [BillingRule(day, 21, 5)],
        ).encode(),
      );

  const captureKey = ValueKey('rendered-account-tile');
  final capture = Platform.environment['CAPTURE_CC_BAR'];

  Future<void> mount(WidgetTester tester, Account account,
      {bool dark = false, double scale = 1, bool configured = true}) async {
    await tester.pumpWidget(ProviderScope(
      key: ValueKey(account),
      overrides: [
        if (configured)
          cardBillingProvider((account, day)).overrideWith(
            (_) async => CardBilling.calculate(account, [], day),
          ),
      ],
      child: MaterialApp(
        theme: dark ? AppTheme.dark : AppTheme.light,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: Scaffold(
          body: SingleChildScrollView(
            child: SizedBox(
                width: 320,
                child: RepaintBoundary(
                    key: captureKey,
                    child: AccountCard(
                      account: account,
                      currency: 'INR',
                      onTap: () {},
                      billingDay: configured ? day : null,
                    ))),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
  }

  Future<void> checkPaint(
    WidgetTester tester, {
    required double billed,
    required double unbilled,
    String? screenshot,
  }) async {
    final bar = find.byType(CreditLimitSegments);
    final boundaryFinder = find.byKey(captureKey);
    final rectangle =
        tester.getRect(bar).shift(-tester.getTopLeft(boundaryFinder));
    final boundary = tester.renderObject<RenderRepaintBoundary>(boundaryFinder);
    final colorScheme = Theme.of(tester.element(bar)).colorScheme;
    final material = tester.widget<Material>(
      find
          .descendant(
              of: find.byType(AccountCard), matching: find.byType(Material))
          .first,
    );
    final neutral = Color.alphaBlend(
        colorScheme.onSurface.withValues(alpha: .16), material.color!);
    final colors = [AppColors.expense, AppColors.gold, neutral];

    // Sample the painted center scanline, away from rounded edge antialiasing.
    const pixelRatio = 3.0;
    final counts = await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: pixelRatio);
      try {
        if (screenshot != null) {
          final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
          await File(screenshot).writeAsBytes(png.buffer.asUint8List());
        }
        final pixels = (await image.toByteData())!;
        final y = (rectangle.center.dy * pixelRatio).floor();
        final start = (rectangle.left * pixelRatio).ceil() + 3;
        final end = (rectangle.right * pixelRatio).floor() - 3;
        final counts = List<int>.filled(4, 0);
        for (var x = start; x < end; x++) {
          final offset = 4 * (y * image.width + x);
          final index = colors.indexWhere((color) {
            return (pixels.getUint8(offset) - (color.r * 255).round()).abs() <=
                    2 &&
                (pixels.getUint8(offset + 1) - (color.g * 255).round()).abs() <=
                    2 &&
                (pixels.getUint8(offset + 2) - (color.b * 255).round()).abs() <=
                    2;
          });
          counts[index < 0 ? 3 : index]++;
        }
        return counts;
      } finally {
        image.dispose();
      }
    });

    final width = rectangle.width * pixelRatio;
    final proportions = [billed, unbilled, 1 - billed - unbilled];
    for (var index = 0; index < proportions.length; index++) {
      expect(counts![index], closeTo(width * proportions[index], 7),
          reason:
              'Painted red, gold, neutral and boundary pixel counts: $counts');
    }
    expect(counts![3], lessThanOrEqualTo(4));
  }

  for (final dark in [false, true]) {
    testWidgets('HSBC amounts, accessible segments and 2× text, dark=$dark',
        (tester) async {
      if (capture != null) {
        await tester.runAsync(() async {
          await (FontLoader('Roboto')
                ..addFont(rootBundle.load('assets/fonts/NotoSans-Regular.ttf')))
              .load();
          final iconFont = Platform.environment['CC_BAR_ICON_FONT'];
          if (iconFont != null) {
            final bytes = await File(iconFont).readAsBytes();
            await (FontLoader('MaterialIcons')
                  ..addFont(Future.value(ByteData.sublistView(bytes))))
                .load();
          }
        });
      }
      final semantics = tester.ensureSemantics();
      await mount(tester, card(), dark: dark, scale: 2);
      expect(find.text('Remaining limit'), findsOneWidget);
      expect(find.text('₹11,655.99'), findsOneWidget);
      expect(find.text('Billed: ₹55,461.00 — Due December 5, 2026'),
          findsOneWidget);
      expect(find.text('Unbilled: ₹34,883.01'), findsOneWidget);
      expect(find.text('Total outstanding: ₹90,344.01'), findsOneWidget);
      expect(find.text('Utilized: 89% of ₹1,02,000.00'), findsOneWidget);
      expect(
          find.bySemanticsLabel(
            'Credit limit breakdown. Billed 54.37%, unbilled 34.20%, available credit 11.43%.',
          ),
          findsOneWidget);
      final bar = find.byType(CreditLimitSegments);
      final width = tester.getSize(bar).width;
      final segments = find.descendant(of: bar, matching: find.byType(Row));
      final row = tester.widget<Row>(segments);
      final (billed, unbilled) =
          (row.children[0] as SizedBox, row.children[1] as SizedBox);
      expect(billed.width! / width, closeTo(5546100 / 10200000, 1e-8));
      expect(unbilled.width! / width, closeTo(3488301 / 10200000, 1e-8));
      expect((width - billed.width! - unbilled.width!) / width,
          closeTo(1165599 / 10200000, 1e-8));
      semantics.dispose();
      await checkPaint(tester,
          billed: 5546100 / 10200000,
          unbilled: 3488301 / 10200000,
          screenshot: capture == null
              ? null
              : 'docs/credit-card/segments-$capture-${dark ? 'dark' : 'light'}.png');
      expect(tester.takeException(), isNull);
    });
  }

  for (final (outstanding, billed, red, gold) in [
    (5100000, 5100000, .5, 0.0),
    (5100000, 0, 0.0, .5),
    (0, 0, 0.0, 0.0),
    (10200000, 5100000, .5, .5),
    (12000000, 9000000, 9000000 / 10200000, 1 - 9000000 / 10200000),
    (-465599, 0, 0.0, 0.0),
  ]) {
    testWidgets('paint for outstanding $outstanding and billed $billed',
        (tester) async {
      await mount(tester, card(outstanding: outstanding, billed: billed));
      await checkPaint(tester, billed: red, unbilled: gold);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
      'the mounted tile repaints after a purchase, payment, refund and close',
      (tester) async {
    final baseline = card();
    final displayed = ValueNotifier((baseline, day));
    addTearDown(displayed.dispose);
    final records = StateProvider<List<Transaction>>((_) => []);
    final container = ProviderContainer(overrides: [
      cardBillingProvider.overrideWith((ref, input) async =>
          CardBilling.calculate(input.$1, ref.watch(records), input.$2)),
    ]);
    addTearDown(container.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: ValueListenableBuilder(
            valueListenable: displayed,
            builder: (context, input, _) => SizedBox(
              width: 320,
              child: RepaintBoundary(
                key: captureKey,
                child: AccountCard(
                    account: input.$1,
                    currency: 'INR',
                    onTap: () {},
                    billingDay: input.$2),
              ),
            ),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    await checkPaint(tester,
        billed: 5546100 / 10200000, unbilled: 3488301 / 10200000);

    final activityDay = DateTime.utc(2026, 12, 3);
    Transaction movement(int id, String type, int amount,
            {bool payment = false}) =>
        Transaction(
            id: id,
            title: type,
            amount: amount / 100,
            type: type,
            accountId: payment ? 2 : 1,
            transferToAccountId: payment ? 1 : null,
            categoryId: 1,
            date: activityDay,
            createdAt: activityDay,
            isPrivate: false);
    Future<void> update(List<Transaction> entries, int billed, int unbilled,
        DateTime date) async {
      container.read(records.notifier).state = entries;
      displayed.value =
          (baseline.copyWith(balance: -(billed + unbilled) / 100), date);
      await tester.pumpAndSettle();
      await checkPaint(tester,
          billed: billed / 10200000, unbilled: unbilled / 10200000);
    }

    final purchase = movement(1, 'expense', 100000);
    final payment = movement(2, 'transfer', 1000000, payment: true);
    final refund = movement(3, 'income', 101);
    await update([purchase], 5546100, 3588301, activityDay);
    await update([purchase, payment], 4546100, 3588301, activityDay);
    await update([purchase, payment, refund], 4545999, 3588301, activityDay);
    await update(
        [purchase, payment, refund], 8134300, 0, DateTime.utc(2026, 12, 21));
  });

  testWidgets('legacy card retains the original progress bar', (tester) async {
    await mount(tester, card().copyWith(billingConfiguration: null),
        configured: false);
    expect(find.text('Pending payment: ₹90,344.01'), findsOneWidget);
    expect(find.byType(AnimatedCreditProgressBar), findsOneWidget);
    expect(find.byType(CreditLimitSegments), findsNothing);
  });

  testWidgets('zero, credit and exceeded limits remain truthful',
      (tester) async {
    await mount(tester, card(outstanding: 0, billed: 0));
    expect(find.text('Total outstanding: ₹0.00'), findsOneWidget);
    expect(
        tester
            .widget<CreditLimitSegments>(find.byType(CreditLimitSegments))
            .available,
        1);
    await mount(tester, card(outstanding: -12345, billed: 0));
    expect(find.text('Credit balance: ₹123.45'), findsOneWidget);
    expect(find.text('₹1,02,000.00'), findsOneWidget);
    await mount(tester, card(outstanding: 12000000, billed: 11000000));
    expect(find.text('Total outstanding: ₹1,20,000.00'), findsOneWidget);
    expect(find.text('Utilized: 118% of ₹1,02,000.00'), findsOneWidget);
    expect(
        tester
            .widget<CreditLimitSegments>(find.byType(CreditLimitSegments))
            .available,
        0);
    expect(tester.takeException(), isNull);
  });

  for (final invalid in <double?>[
    null,
    0,
    -1,
    .001,
    double.infinity,
    double.nan
  ]) {
    testWidgets('invalid limit $invalid retains the split without a ratio',
        (tester) async {
      await mount(tester, card(limit: invalid));
      expect(find.text('Unavailable'), findsOneWidget);
      expect(find.text('Total outstanding: ₹90,344.01'), findsOneWidget);
      expect(find.byType(CreditLimitSegments), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }
}
