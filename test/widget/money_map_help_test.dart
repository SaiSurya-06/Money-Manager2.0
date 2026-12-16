import 'package:money_manager/core/utils/currency_formatter.dart';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/core/theme/app_theme.dart';
import 'package:money_manager/pages/budgets/widgets/budget_guide.dart';
import 'package:money_manager/pages/budgets/widgets/financial_info.dart';

void main() {
  // These assertions are written in rupees (#44).
  setUp(() => CurrencyFormatter.displayCurrency = 'INR');
  final captureDirectory = Platform.environment['MONEY_MAP_CAPTURE_DIR'];
  final boundaryKey = GlobalKey();

  Future<void> capture(WidgetTester tester, String name) async {
    if (captureDirectory == null) return;
    await tester.runAsync(() async {
      final boundary = boundaryKey.currentContext!.findRenderObject()!
          as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 2);
      try {
        final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!;
        await File('$captureDirectory/$name.png').writeAsBytes(
          bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
        );
      } finally {
        image.dispose();
      }
    });
  }

  setUpAll(() async {
    final fonts = Platform.environment['MONEY_MAP_CAPTURE_FONTS'];
    if (fonts == null || captureDirectory == null) return;
    final font = await File('$fonts/Roboto-Regular.ttf').readAsBytes();
    for (final family in ['Ahem', 'Roboto', 'Inter']) {
      await (FontLoader(family)
            ..addFont(Future.value(ByteData.sublistView(font))))
          .load();
    }
    await (FontLoader('MaterialIcons')
          ..addFont(File('$fonts/MaterialIcons-Regular.otf')
              .readAsBytes()
              .then(ByteData.sublistView)))
        .load();
  });

  Future<void> open(
    WidgetTester tester, {
    required bool dark,
    required double scale,
    bool guide = false,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(scale > 1 ? 320 : 390, 740);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(RepaintBoundary(
      key: boundaryKey,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: dark ? AppTheme.darkTheme : AppTheme.lightTheme,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: Scaffold(
          appBar: AppBar(title: const Text('Money Map')),
          body: Padding(
            padding: const EdgeInsets.all(16),
            child: guide
                ? Builder(
                    builder: (context) => TextButton(
                      onPressed: () => showBudgetGuide(context),
                      child: const Text('Budget Guide'),
                    ),
                  )
                : const FinancialValue(FinancialMetric.today, '₹354.84'),
          ),
        ),
      ),
    ));
  }

  testWidgets('Budget guide advances, goes back, and can be reopened',
      (tester) async {
    await open(tester, dark: true, scale: 1, guide: true);
    await tester.tap(find.text('Budget Guide'));
    await tester.pumpAndSettle();
    expect(find.text('Step 1 of 7'), findsOneWidget);
    for (var index = 0; index < 2; index++) {
      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();
    }
    expect(find.text('Step 3 of 7'), findsOneWidget);
    expect(find.text('₹11,000 for spending'), findsOneWidget);
    await capture(tester, 'budget-guide');
    await tester.tap(find.text('Back'));
    await tester.pumpAndSettle();
    expect(find.text('Step 2 of 7'), findsOneWidget);
    for (var index = 0; index < 5; index++) {
      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.text('Get Started'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    await tester.tap(find.text('Budget Guide'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Skip guide'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
  });

  for (final (dark, scale) in [(true, 1.0), (false, 2.0)]) {
    testWidgets('Metric explanation opens and closes at text scale $scale',
        (tester) async {
      await open(tester, dark: dark, scale: scale);
      final action = find.byTooltip('About available to spend today');
      expect(tester.getSize(action).width, greaterThanOrEqualTo(48));
      expect(tester.getSize(action).height, greaterThanOrEqualTo(48));
      await tester.tap(action);
      await tester.pumpAndSettle();
      expect(find.text(FinancialMetric.today.description), findsOneWidget);
      expect(tester.takeException(), isNull);
      if (dark) await capture(tester, 'financial-info');
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
    });
  }
}
