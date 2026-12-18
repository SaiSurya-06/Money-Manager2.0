import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/widgets/common/privacy_cover.dart';

void main() {
  testWidgets('balances are covered whenever the app is not in front (#15)', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: PrivacyCover(child: Scaffold(body: Text('Net worth 1,23,456.00'))),
    ));
    const cover = ValueKey('privacy-cover');
    expect(find.byKey(cover), findsNothing);

    for (final state in [AppLifecycleState.inactive, AppLifecycleState.paused, AppLifecycleState.hidden]) {
      tester.binding.handleAppLifecycleStateChanged(state);
      await tester.pump();
      expect(find.byKey(cover), findsOneWidget, reason: '$state');
    }

    for (final state in [AppLifecycleState.hidden, AppLifecycleState.inactive]) {
      tester.binding.handleAppLifecycleStateChanged(state);
      await tester.pump();
      expect(find.byKey(cover), findsOneWidget, reason: 'still covered while $state');
    }
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(find.byKey(cover), findsNothing);
    expect(find.text('Net worth 1,23,456.00'), findsOneWidget);
  });
}
