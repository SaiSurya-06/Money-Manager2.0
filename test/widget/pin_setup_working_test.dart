import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/pages/auth/pin_setup_page.dart';
import 'package:money_manager/providers/auth_provider.dart';

/// Audit v2 No. 100: one tap on Create Profile gives one result.
class _SlowAuth extends AuthNotifier {
  _SlowAuth(this.gate) : super() {
    state = AuthState(status: AuthStatus.pinSetupRequired);
  }

  final Completer<bool> gate;
  int calls = 0;

  @override
  Future<void> checkProfile() async {}

  @override
  Future<bool> setupPin(String name, String currency, String pin) {
    calls++;
    return gate.future;
  }
}

void main() {
  testWidgets('Create Profile is off while the profile is being made (#100)', (tester) async {
    tester.view.physicalSize = const Size(1200, 3200);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final gate = Completer<bool>();
    late _SlowAuth auth;
    await tester.pumpWidget(ProviderScope(
      overrides: [authProvider.overrideWith((ref) => auth = _SlowAuth(gate))],
      child: const MaterialApp(home: PinSetupPage()),
    ));

    final fields = find.byType(TextFormField);
    await tester.enterText(fields.at(0), 'Test');
    await tester.enterText(fields.at(1), '5827');
    await tester.enterText(fields.at(2), '5827');
    await tester.ensureVisible(find.text('Create Profile'));
    await tester.tap(find.text('Create Profile'));
    await tester.pump();

    final button = find.byType(ElevatedButton);
    expect(tester.widget<ElevatedButton>(button).onPressed, isNull);
    expect(find.text('Create Profile'), findsNothing);
    await tester.tap(button, warnIfMissed: false);
    await tester.pump();
    expect(auth.calls, 1, reason: 'the second tap reached nothing');

    gate.complete(false);
    await tester.pump();
    expect(tester.widget<ElevatedButton>(button).onPressed, isNotNull);
    expect(find.text('Create Profile'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
  });
}
