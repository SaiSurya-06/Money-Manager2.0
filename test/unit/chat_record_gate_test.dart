import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/core/ai/entry_parser.dart';
import 'package:money_manager/models/account.dart';
import 'package:money_manager/pages/more/chatbot_page.dart';

/// The assistant chat sends only a bare record to Quick add (F1, MISS-02, OFF-05). Everything else is
/// answered, and a question or remark that also holds a record gets the Quick add hint after the answer.
void main() {
  final created = DateTime(2026, 1, 1);
  Account account(int id, String name, String type) => Account(
      id: id, name: name, type: type, balance: 0, icon: 'a', color: '000000', isShared: false, createdAt: created);
  final accounts = [account(1, 'UAT_HDFC', 'Bank'), account(2, 'Cash', 'Cash')];
  // As the chat page reads a message on the phone.
  bool? gate(String text) => chatBareRecord(text, EntryParser.parse(text, accounts)?.title);

  test('a bare record goes to Quick add', () {
    for (final t in [
      'spent 100 on pani puri',
      'spent 1500 on india vs pakistan tickets',
      'paid 800 for rcb vs csk match',
      'paid 500 over UPI',
      'got salary 50000',
      'moved 2000 from UAT_HDFC to cash',
      'chai 100 kharcha',
      'spent 1,500 on shoes', // a comma in an amount
      'spent 100 on tea on 5 nov, 2025', // a comma in a date
      // Read only in part: the day is asked in Quick add, and two amounts are two records.
      'paid 5000 rent last month',
      'spent 500 on lunch and 200 on tea',
    ]) {
      expect(gate(t), isTrue, reason: t);
    }
  });

  test('a question or remark that mentions a record is answered, with the hint after', () {
    for (final t in [
      'my salary is 50000 how much can i save',
      'i spent 5000 on swiggy this month is that too much',
      'paid 20000 rent today how much is left',
      'got a bonus of 30000 where should i keep it',
      'spent 3000 on food last month vs 2000 this month why',
      'I spent 5000 on food this month, help me cut down',
      'spent 20000 on shopping, am I overspending',
      'paid 3000 for gym, worth it',
      'i paid 12000 rent this month and it feels high',
      'i paid 12000 rent last month and it feels high', // read only in part, and longer than a record
      'suppose i spend 2000 less on food every month',
    ]) {
      expect(gate(t), isFalse, reason: t);
    }
  });

  test('an amount bound, or no record at all, is a plain question', () {
    for (final t in [
      'spent above 500 last month',
      'Swiggy spend over 300 in November',
      'paid more than 2000 this month',
      'UPI payments above 500',
      'How much did I spend this month?',
      'How to save more?',
      'Account balances',
    ]) {
      expect(gate(t), isNull, reason: t);
    }
  });

  test('a record the AI read goes through the same gate', () {
    expect(chatBareRecord('uber 230', 'Uber'), isTrue);
    expect(chatBareRecord('uber 230, is that a lot', 'Uber'), isFalse);
    expect(chatBareRecord('uber 230 how much did i spend on uber', 'Uber'), isFalse);
    expect(chatBareRecord('spent above 500 last month', 'Above last month'), isNull);
  });
}
