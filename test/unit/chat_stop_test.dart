import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/pages/more/chatbot_page.dart';

/// F13: while the AI is asked, the chat says for how long, and Stop gives the phone's answer at once.
void main() {
  test('Stop ends the wait at once, and the late reply or failure is dropped', () async {
    final work = Completer<String>();
    final stop = Completer<void>();
    final waited = chatUnlessStopped(work.future, stop.future);
    stop.complete();
    await expectLater(waited, throwsA(isA<ChatStopped>()));
    work.completeError(StateError('UAT late failure')); // handled: the test zone would fail on it
    await Future<void>.delayed(Duration.zero);
  });

  test('a reply before Stop is returned, and its failure is passed on', () async {
    final stop = Completer<void>();
    expect(await chatUnlessStopped(Future.value('UAT_answer'), stop.future), 'UAT_answer');
    stop.complete(); // too late: nothing happens
    await expectLater(chatUnlessStopped<String>(Future.error(const FormatException('UAT')), Completer<void>().future),
        throwsA(isA<FormatException>()));
  });

  test('the waiting line names the service and the whole seconds waited', () {
    expect(chatAskingLine('Claude', const Duration(milliseconds: 400)), 'Asking Claude…');
    expect(chatAskingLine('Claude', const Duration(seconds: 6, milliseconds: 700)), 'Asking Claude… 6 s');
  });
}
