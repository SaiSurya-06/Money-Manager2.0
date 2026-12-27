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
        'from last month': '2026-11-01 2027-01-01', 'petrol between 1 and 15 december': '2026-12-01 2026-12-16',
        'petrol 1-15 december': '2026-12-01 2026-12-16', 'petrol december 1 to 15': '2026-12-01 2026-12-16',
        'november 1st to 15th': '2026-11-01 2026-11-16', 'from 1 to 10 november': '2026-11-01 2026-11-11',
        '5 and 6 december': '2026-12-05 2026-12-07', '5 and 9 december': 'unread',
        'last month 1 to 10': '2026-11-01 2026-11-11', 'oct 15 to nov 10': '2026-10-15 2026-11-11',
        'petrol last to last month': '2026-10-01 2026-11-01', 'last to last week': '2026-12-07 2026-12-14',
        'day before yesterday': '2026-12-22 2026-12-23', '3 days ago': '2026-12-21 2026-12-22',
        '2 months ago': '2026-10-01 2026-11-01', 'a month ago': '2026-11-01 2026-12-01',
        'second week of november': '2026-11-08 2026-11-15', 'november first week': '2026-11-01 2026-11-08',
        'first half of november': '2026-11-01 2026-11-16', 'second half of november': '2026-11-16 2026-12-01',
        'first 10 days of november': '2026-11-01 2026-11-11', 'last month first week': '2026-11-01 2026-11-08',
        'in november last week': '2026-11-24 2026-12-01', 'today and yesterday': '2026-12-23 2026-12-25',
        'today vs yesterday': 'unread', 'saturday and sunday': 'unread', 'monday to friday': 'unread',
        'on 5/12': 'unread', 'on 05-12-2026': 'unread', '2026-11-05': 'unread', 'past year': 'unread',
        'past month': 'unread', 'this financial year': 'unread', 'petrol tonight': 'unread',
        'petrol 2025': '2025-01-01 2026-01-01', '2 days back': '2026-12-22 2026-12-23',
        '2 months back': '2026-10-01 2026-11-01', '2 days before': '2026-12-22 2026-12-23',
        'first two weeks of november': 'unread', 'first few days of november': 'unread', 'end of november': 'unread',
        'early november': 'unread', 'last month end': 'unread', 'last 2 weeks of november': 'unread',
        'first and second week of november': 'unread', 'first week of october and november': 'unread',
        'december 1st week and 2nd week': 'unread', 'same month last year': 'unread', 'this time last year': 'unread',
        'from october to last month': 'unread', 'last week tuesday': 'unread', 'on mondays this month': 'unread',
        'every monday': 'unread', 'on 5 this month': 'unread', 'this month vs last 3 months': '2026-09-01 2026-12-01',
        'how much a month on tea': 'null', 'which month was the highest': 'null', 'monthly tea spending': 'null',
        'this week': 'null', 'on monday': 'null', 'at 7 eleven this month': 'null', '5 star last month': 'null',
        'half fry this month': 'null', 'may i spend this week': 'null', 'last petrol': 'null',
        'last december': 'null', 'since last december': 'unread', 'today': 'null',
        'last 7 days': '2026-12-18 2026-12-25', 'petrol in 2025': 'null', 'and the previous month?': 'unread',
        'and the month before?': 'unread', 'and before that?': 'unread', 'previous month': 'null',
        'current month': 'null', 'second week': 'unread', 'mid november': 'unread',
        'evening snacks this month': 'null', 'spent more than 2025 on petrol': 'null',
      },
      DateTime(2026, 11, 10): {
        'from october to december': '2026-10-01 2026-12-01', 'since december': '2025-12-01 2026-12-01',
        'december to january': '2025-12-01 2026-02-01',
      },
      DateTime(2027, 2, 10): {
        'from january to march': '2027-01-01 2027-03-01', 'since november': '2026-11-01 2027-03-01',
      },
      DateTime(2027, 1, 3): {
        'last to last month': '2026-11-01 2026-12-01', '2 months ago': '2026-11-01 2026-12-01',
        'last to last week': '2026-12-14 2026-12-21', 'day before yesterday': '2027-01-01 2027-01-02',
        'since october': '2026-10-01 2027-02-01', 'october to december': '2026-10-01 2027-01-01',
        'november to january': '2026-11-01 2027-02-01', 'last week': '2026-12-21 2026-12-28',
        'since last month': '2026-12-01 2027-02-01', 'last 2 months': '2026-11-01 2027-01-01',
        'this year till now': '2027-01-01 2027-02-01', 'last week of last month': '2026-12-25 2027-01-01',
        'last week of december': '2026-12-25 2027-01-01', 'this week vs last week': '2026-12-21 2027-01-04',
      },
    }.entries) {
      questions.forEach((question, days) {
        final s = RulePlanner.span(question, today);
        final read = RulePlanner.unreadPeriod(question)
            ? 'unread'
            : s == null
                ? 'null'
                : '${s.from.toIso8601String().substring(0, 10)} ${s.until.toIso8601String().substring(0, 10)}';
        expect(read, days, reason: '$question, asked on $today');
      });
    }
  });
}
