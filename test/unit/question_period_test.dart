import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/core/agent/planner.dart';

/// The days a question covers: a wrong first or last day is a wrong total. A period that is named but not read is
/// 'unread', so no total is given for it; 'null' is one the plan itself holds, or none at all.
void main() {
  test('a range is read to the day, also across a year end', () {
    for (final MapEntry(key: today, value: questions) in <DateTime, Map<String, String>>{
      DateTime(2026, 12, 24): {
        'petrol since october': '2026-10-01 2027-01-01', 'food from october to december': '2026-10-01 2027-01-01',
        'october to november groceries': '2026-10-01 2026-12-01',
        'between october and november': '2026-10-01 2026-12-01', 'compare october and november': 'unread',
        'food in october': 'null', 'last 3 months on cabs': '2026-09-01 2026-12-01',
        'past two months': '2026-10-01 2026-12-01', 'november to january': '2025-11-01 2026-02-01',
        'since march 2025': '2025-03-01 2027-01-01', 'november 2025 to january 2026': '2025-11-01 2026-02-01',
        'may i spend this month': 'null', 'this month': 'null',
        'petrol from october to december 2025': '2025-10-01 2026-01-01', 'jan to march 2025': '2025-01-01 2025-04-01',
        'october 2025 to january': '2025-10-01 2026-02-01', 'october to december last year': '2025-10-01 2026-01-01',
        'this month till now': '2026-12-01 2027-01-01', 'this year till now': '2026-01-01 2027-01-01',
        'till now this month': '2026-12-01 2027-01-01', 'since last month': '2026-11-01 2027-01-01',
        'since last year': '2025-01-01 2027-01-01', 'from last month to this month': '2026-11-01 2027-01-01',
        'from last month till now': '2026-11-01 2027-01-01', 'in october and november': '2026-10-01 2026-12-01',
        'in october and december': 'unread', 'october, november and december': '2026-10-01 2027-01-01',
        'did i spend more in october and november': 'unread', 'from may till now': '2026-05-01 2027-01-01',
        'october onwards': '2026-10-01 2027-01-01', 'after october': '2026-11-01 2027-01-01',
        'since oct 15': '2026-10-15 2027-01-01', 'since 15th october': '2026-10-15 2027-01-01',
        'after 15 october': '2026-10-16 2027-01-01', 'on 15 october': '2026-10-15 2026-10-16',
        'oct 15 2025': '2025-10-15 2025-10-16', '15 nov to 10 dec': '2026-11-15 2026-12-11',
        'since october last year': '2025-10-01 2027-01-01', 'in october last year': 'null',
        'petrol spending from october': '2026-10-01 2027-01-01', 'last week of november': '2026-11-24 2026-12-01',
        'first week of october last year': '2025-10-01 2025-10-08',
        'last week of last month': '2026-11-24 2026-12-01', 'since last week': '2026-12-14 2026-12-25',
        'last week': '2026-12-14 2026-12-21', 'this week vs last week': '2026-12-14 2026-12-25',
        'did i spend more than 2000 last week': '2026-12-14 2026-12-21',
        'more on swiggy than last week': '2026-12-14 2026-12-25', 'since monday': '2026-12-21 2026-12-25',
        'since yesterday': '2026-12-23 2026-12-25', 'last 10 days': '2026-12-15 2026-12-25',
        'before october': 'unread', 'till october': 'unread', 'since the 5th': 'unread', 'last few months': 'unread',
        'last quarter': 'unread', 'how much on petrol till now': 'null', 'in october 2000 rupees petrol': 'null',
        'petrol in october 5 times': 'null', 'how much in may i spent': 'null',
        'from last month': '2026-11-01 2027-01-01',
      },
      DateTime(2026, 11, 10): {
        'from october to december': '2026-10-01 2026-12-01', 'since december': '2025-12-01 2026-12-01',
        'december to january': '2025-12-01 2026-02-01',
      },
      DateTime(2027, 2, 10): {
        'from january to march': '2027-01-01 2027-03-01', 'since november': '2026-11-01 2027-03-01',
      },
      DateTime(2027, 1, 3): {
        'since october': '2026-10-01 2027-02-01', 'october to december': '2026-10-01 2027-01-01',
        'november to january': '2026-11-01 2027-02-01', 'last week': '2026-12-21 2026-12-28',
        'since last month': '2026-12-01 2027-02-01', 'last 2 months': '2026-11-01 2027-01-01',
        'this year till now': '2027-01-01 2027-02-01', 'last week of last month': '2026-12-25 2027-01-01',
        'last week of december': '2026-12-25 2027-01-01', 'this week vs last week': '2026-12-21 2027-01-04',
      },
    }.entries) {
      questions.forEach((question, days) {
        final s = RulePlanner.span(question, today);
        final read = s == null
            ? (RulePlanner.unreadPeriod(question) ? 'unread' : 'null')
            : '${s.from.toIso8601String().substring(0, 10)} ${s.until.toIso8601String().substring(0, 10)}';
        expect(read, days, reason: '$question, asked on $today');
      });
    }
  });
}
