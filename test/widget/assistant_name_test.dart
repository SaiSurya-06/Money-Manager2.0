import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/core/ai/assistant_name.dart';
import 'package:money_manager/pages/more/widgets/assistant_name_dialog.dart';

void main() {
  test('the name is asked for once: a name and "Not now" both count as an answer', () async {
    for (final (answer, name) in [('  Maya ', 'Maya'), ('', null)]) {
      FlutterSecureStorage.setMockInitialValues({});
      final names = AssistantNameNotifier();
      expect(await names.neverAsked, isTrue);
      await names.save(answer);
      expect(names.state, name);
      expect(await names.neverAsked, isFalse, reason: 'the chat opened again in the same run');
      final later = AssistantNameNotifier();
      expect(await later.neverAsked, isFalse, reason: 'the app started again');
      expect(later.state, name);
    }
  });

  Future<List<String?>> open(WidgetTester tester, {String? current, bool first = false}) async {
    final answers = <String?>[];
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async => answers.add(await askAssistantName(context, current: current, first: first)),
          child: const Text('open'),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    return answers;
  }

  testWidgets('the first time asks for a name, or goes on without one', (tester) async {
    var answers = await open(tester, first: true);
    expect(find.text('What would you like to call me?'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Maya');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(answers, ['Maya']);

    answers = await open(tester, first: true);
    await tester.tap(find.text('Not now'));
    await tester.pumpAndSettle();
    expect(answers, ['']);
  });

  testWidgets('a name can be changed, and Cancel keeps it', (tester) async {
    var answers = await open(tester, current: 'Maya');
    expect(find.text('Maya'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(answers, [null]);

    answers = await open(tester, current: 'Maya');
    await tester.enterText(find.byType(TextField), '');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(answers, ['']);
  });
}
