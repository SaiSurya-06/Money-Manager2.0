import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/core/ai/assistant_address.dart';

void main() {
  test('a name is one short line', () {
    expect(AssistantAddress.clean('  Maya \n Rao\t'), 'Maya Rao');
    expect(AssistantAddress.clean(' \n '), '');
    // The joiners inside a Telugu name and an emoji stay.
    expect(AssistantAddress.clean('రాజ్\u200Cకుమార్'), 'రాజ్\u200Cకుమార్');
    expect(AssistantAddress.clean('👩\u200D💻'), '👩\u200D💻');
  });

  test('the name is left out where it only calls the assistant', () {
    const question = 'how much did I spend on food this month?';
    for (final called in ['Maya, $question', 'hey maya $question', 'Hi, Maya! $question', 'Maya $question', 'MAYA: $question',
        'good morning maya, $question', 'how much did I spend on food this month, Maya?',
        'how much did I spend on food this month Maya?']) {
      expect(AssistantAddress.withoutName(called, 'Maya'), question, reason: called);
    }
    expect(AssistantAddress.withoutName('May, how much on fuel this month?', 'May'), 'how much on fuel this month?');
    expect(AssistantAddress.withoutName('Hey May, fuel total', 'May'), 'fuel total');
    expect(AssistantAddress.withoutName('how much on fuel this month May?', 'May'), 'how much on fuel this month?');
    expect(AssistantAddress.withoutName('Maya, food and fuel this month?', 'Maya'), 'food and fuel this month?');
    expect(AssistantAddress.withoutName('మాయ, how much on fuel?', 'మాయ'), 'how much on fuel?');
    expect(AssistantAddress.withoutName('Hey C.A. (home), how much on fuel?', 'C.A. (home)'), 'how much on fuel?');
  });

  test('the name stays where it is about somebody or something', () {
    for (final (text, name) in [
      ('how much did I pay Maya?', 'Maya'), ('paid Maya 500', 'Maya'), ('Mayank, how much on food?', 'Maya'),
      ('how much on food in May?', 'May'), ('food last month', 'Food'), ('Maya', 'Maya'), ('hey Maya!', 'Maya'),
      ('May I spend 500 on shoes?', 'May'), ('How much on fuel in April, May?', 'May'), ('May, June and July spending', 'May'),
      ('ok May expenses?', 'May'), ('how much did I spend last year May?', 'May'), ('Rent is how much this month?', 'Rent'),
      ('Maya has to pay me back 500', 'Maya'), ('Will my money last this month?', 'Will'),
    ]) {
      expect(AssistantAddress.withoutName(text, name), text);
    }
    expect(AssistantAddress.withoutName('Maya, how much?', null), 'Maya, how much?');
  });

  test('a call or a question about the name needs no records', () {
    for (final text in ['Maya', 'hi maya!', "what's your name?", 'What is your name', 'who are you?']) {
      expect(AssistantAddress.onlyCalls(text, 'Maya'), isTrue, reason: text);
    }
    for (final text in ['thanks Maya', 'hi', 'who are you paying my rent to?', 'how much did I pay Maya?']) {
      expect(AssistantAddress.onlyCalls(text, 'Maya'), isFalse, reason: text);
    }
    expect(AssistantAddress.onlyCalls('Maya', null), isFalse);
    expect(AssistantAddress.onlyCalls('hey May', 'May'), isTrue);
    expect(AssistantAddress.onlyCalls('May?', 'May'), isFalse, reason: 'a follow-up about the month');
    expect(AssistantAddress.intro(null), "I'm your finance advisor");
    expect(AssistantAddress.intro('Maya'), "I'm Maya, your finance advisor");
  });
}
