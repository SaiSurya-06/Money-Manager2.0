import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/pages/more/more_page.dart';
import 'package:money_manager/providers/auth_provider.dart';
import 'package:money_manager/widgets/common/animated_counter.dart';
import 'package:money_manager/widgets/common/picker_theme.dart';
import 'package:money_manager/widgets/common/toast_notification.dart';

import 'ledger_widget_support.dart';

/// Audit v2 No. 114: what a screen reader and a large-text user get.
void main() {
  testWidgets('a toast is announced with its kind and message', (tester) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => ToastNotification.show(context, 'Could not save', isError: true),
            child: const Text('go'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('go'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    final toast = find.bySemanticsLabel(RegExp('Error: Could not save'));
    expect(toast, findsOneWidget);
    expect(tester.getSemantics(toast).hasFlag(SemanticsFlag.isLiveRegion), isTrue);
    handle.dispose();
  });

  testWidgets('a counter is read as its final value, not every step of the animation', (tester) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: AnimatedCounter(value: 1234.5, prefix: '₹', style: TextStyle()),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 100)); // still animating

    expect(find.bySemanticsLabel('₹1234.50'), findsOneWidget);
    await tester.pumpAndSettle();
    handle.dispose();
  });

  testWidgets('More cards are buttons with a spoken name and description', (tester) async {
    final handle = tester.ensureSemantics();
    tester.view.physicalSize = const Size(800, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      overrides: [authProvider.overrideWith((ref) => TestAuth())],
      child: const MaterialApp(home: MorePage()),
    ));
    await tester.pump(const Duration(seconds: 2));

    final card = find.bySemanticsLabel(RegExp(r'^Budget Blueprint\.'));
    expect(card, findsOneWidget);
    expect(tester.getSemantics(card).hasFlag(SemanticsFlag.isButton), isTrue);
    handle.dispose();
  });

  testWidgets('the date picker is dark on dark and light on light, so its text is never white on white', (tester) async {
    for (final brightness in [Brightness.light, Brightness.dark]) {
      late ColorScheme scheme;
      // No theme animation: otherwise the second pass still sees the first theme.
      await tester.pumpWidget(MaterialApp(
        theme: ThemeData(brightness: brightness),
        themeAnimationDuration: Duration.zero,
        home: Builder(
          builder: (context) => pickerTheme(
            context,
            Builder(builder: (inner) {
              scheme = Theme.of(inner).colorScheme;
              return const SizedBox();
            }),
          ),
        ),
      ));
      await tester.pump();
      expect(scheme.brightness, brightness);
      // Text drawn in onSurface must contrast with the surface it sits on.
      expect(scheme.onSurface.computeLuminance() > 0.5, brightness == Brightness.dark);
      expect(scheme.surface.computeLuminance() > 0.5, brightness == Brightness.light);
    }
  });
}
