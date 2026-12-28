import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/widgets/common/premium_error_widget.dart';

void main() {
  testWidgets('PremiumErrorWidget Golden UI Test', (WidgetTester tester) async {
    // Set a fixed screen size/viewport for deterministic screenshot comparison
    tester.view.physicalSize = const Size(1080, 1920);
    tester.view.devicePixelRatio = 2.0;
    // Registered before anything can fail, so a failing check cannot leak the window size.
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final errorDetails = FlutterErrorDetails(
      exception: Exception('Database migration failed: SQLite error 1 (no such table: transaction_log)'),
      stack: StackTrace.fromString('#0 goldenTest'),
      library: 'core/database',
      context: ErrorDescription('while upgrading database schema from version 7 to 8'),
    );

    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        home: PremiumErrorWidget(details: errorDetails),
      ),
    );

    await tester.pumpAndSettle();

    // Verify UI components are loaded
    expect(find.byType(PremiumErrorWidget), findsOneWidget);
    expect(find.text('Oops! Something went wrong'), findsOneWidget);

    // Glyph rasterisation differs per OS, so the reference image is Linux-only.
    if (Platform.isLinux) {
      await expectLater(
        find.byType(PremiumErrorWidget),
        matchesGoldenFile('goldens/premium_error_widget.png'),
      );
    }
  });
}
