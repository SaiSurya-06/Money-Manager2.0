import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/widgets/common/inline_error_widget.dart';

void main() {
  testWidgets('one widget that fails leaves a short notice and the rest of the screen (#118)', (tester) async {
    // The test framework checks ErrorWidget.builder as soon as the body ends, before any
    // tearDown runs, so it is put back here.
    final original = ErrorWidget.builder;
    ErrorWidget.builder = InlineErrorWidget.builder;
    try {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              const Text('above'),
              Builder(builder: (_) => throw StateError('broken tile')),
              const Text('below'),
            ],
          ),
        ),
      ));
      expect(tester.takeException(), isA<StateError>());

      expect(find.text('above'), findsOneWidget);
      expect(find.text('below'), findsOneWidget);
      expect(find.byType(InlineErrorWidget), findsOneWidget);
      expect(tester.getSize(find.byType(InlineErrorWidget)).height, lessThan(80));
    } finally {
      ErrorWidget.builder = original;
    }
  });
}
