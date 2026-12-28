import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/pages/more/widgets/chat_text.dart';

/// How the chat reads a saved answer and its own list of chats. Invented INR data only.
void main() {
  group('a saved answer', () {
    test('is split into its words and the small lines after them', () {
      final full = splitAnswer('You spent **₹500**.\n\nTry less.\n\nConfidence: High (92%) · based on 6 full months'
          '\nmodel-b answered, as model-a was busy.\nmodel-b · 2.1 s · tries 1 · data 900 chars');
      expect(full.body, 'You spent **₹500**.\n\nTry less.');
      expect(full.notes.split('\n'), hasLength(3));
      expect(full.notes, startsWith('Confidence: High (92%)'));

      expect(splitAnswer('The AI was busy.\nmodel-a · 2.1 s · tries 2 · data 2 chars'),
          (body: 'The AI was busy.', notes: 'model-a · 2.1 s · tries 2 · data 2 chars'));
      expect(splitAnswer('Just words'), (body: 'Just words', notes: ''));
      expect(splitAnswer('Confidence: is what you need').notes, isEmpty, reason: 'the words of an answer');
    });

    test('is laid out as paragraphs, bullets and numbered lines', () {
      expect(answerBlocks('First line\nsecond line\n\nIdeas:\n- **Food**: ₹500\n  each week\n* Rent\n2) Save\nDone'), [
        (marker: null, text: 'First line\nsecond line'),
        (marker: null, text: 'Ideas:'),
        (marker: '•', text: '**Food**: ₹500 each week'),
        (marker: '•', text: 'Rent'),
        (marker: '2)', text: 'Save'),
        (marker: null, text: 'Done'),
      ]);
    });

    test('keeps a negative amount, a bold start, a decimal and a year as words', () {
      for (final line in ['-500 is left', '**Yes**, you can', '12.50 was the fee', '2026. was a good year']) {
        expect(answerBlocks(line), [(marker: null, text: line)]);
      }
      expect(answerBlocks('  \n '), isEmpty);
    });
  });

  test('the figures of the month become label and value', () {
    expect(figureLines("- **Net Worth**: **₹1,31,750.00**\n- **Saved this month**: 85.9% of income\n\n💡 **Highlights**:\n"
        "- **Largest expense**: 'UAT_Rent' (₹20,000.00)."), [
      (label: 'Net Worth', value: '₹1,31,750.00'),
      (label: 'Saved this month', value: '85.9% of income'),
      (label: 'Largest expense', value: "'UAT_Rent' (₹20,000.00)."),
    ]);
  });

  test('chats are grouped by calendar day', () {
    final now = DateTime(2027, 1, 1, 0, 30);
    expect(chatGroup(DateTime(2027, 1, 1), now), 'Today');
    expect(chatGroup(DateTime(2027, 1, 2), now), 'Today', reason: 'a clock that was set back');
    expect(chatGroup(DateTime(2026, 12, 31, 23, 59), now), 'Yesterday');
    expect(chatGroup(DateTime(2026, 12, 30), now), 'Previous 7 days');
    expect(chatGroup(DateTime(2026, 12, 25), now), 'Previous 7 days');
    expect(chatGroup(DateTime(2026, 12, 24, 23), now), 'Older');
  });

  test('a chat goes on for twelve hours', () {
    final now = DateTime(2026, 12, 27, 9);
    expect(resumesChat(DateTime(2026, 12, 26, 21, 1), now), isTrue);
    expect(resumesChat(DateTime(2026, 12, 26, 21), now), isFalse);
  });

  test('the greeting follows the time of day', () {
    expect([for (final h in [4, 5, 11, 12, 16, 17, 23]) greetingAt(DateTime(2026, 12, 27, h)).substring(5)],
        ['evening', 'morning', 'morning', 'afternoon', 'afternoon', 'evening', 'evening']);
  });
}
