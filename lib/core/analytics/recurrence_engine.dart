import 'dart:math' as math;

import '../../models/transaction.dart';

class RecurrenceEngine {
  /// Which way to move a non-working day: Saturday back, Sunday forward,
  /// 1 January forward, 25 December back. 0 means it is a working day.
  static int _step(DateTime d) {
    if (d.weekday == DateTime.saturday) return -1;
    if (d.weekday == DateTime.sunday) return 1;
    if (d.month == 1 && d.day == 1) return 1;
    if (d.month == 12 && d.day == 25) return -1;
    return 0;
  }

  /// Adjusts a date to avoid weekends and key holidays (New Year's and
  /// Christmas), always moving one way until a working day is reached (#100).
  static DateTime adjustForWeekendsAndHolidays(DateTime date) {
    final step = _step(date);
    var adjusted = date;
    while (step != 0 && _step(adjusted) != 0) {
      adjusted = _calendarDay(adjusted, step);
    }
    return adjusted;
  }

  static DateTime _calendarDay(DateTime date, int offset) =>
      DateTime(date.year, date.month, date.day + offset);

  static DateTime _anchoredMonth(DateTime anchor, int months) {
    final last = DateTime(anchor.year, anchor.month + months + 1, 0);
    return DateTime(last.year, last.month, math.min(anchor.day, last.day));
  }

  /// One entry per adjusted ledger date, anchored to the original calendar day.
  static Iterable<DateTime> datesThrough(Transaction template, DateTime through) sync* {
    final anchor = _calendarDay(template.date, 0);
    final limit = _calendarDay(through, 0);
    final end = template.recurrenceEndDate;
    final lastDate = end != null && _calendarDay(end, 0).isBefore(limit)
        ? _calendarDay(end, 0)
        : limit;
    final seen = <DateTime>{};
    for (int occurrence = 1; ; occurrence++) {
      final scheduled = switch (template.recurrence) {
        'daily' => _calendarDay(anchor, occurrence),
        'weekly' => _calendarDay(anchor, occurrence * 7),
        'monthly' => _anchoredMonth(anchor, occurrence),
        'yearly' => _anchoredMonth(anchor, occurrence * 12),
        _ => null,
      };
      // A weekend or holiday can move an occurrence back by up to two days.
      if (scheduled == null || scheduled.isAfter(_calendarDay(lastDate, 2))) break;
      // A daily rule posts on every calendar day; only the longer cycles avoid non-working days.
      final adjusted = template.recurrence == 'daily'
          ? scheduled
          : adjustForWeekendsAndHolidays(scheduled);
      if (adjusted.isAfter(anchor) && !adjusted.isAfter(lastDate) && seen.add(adjusted)) {
        yield adjusted;
      }
    }
  }

  static List<Transaction> projectFutureInstances(
    List<Transaction> baseTxs, {
    DateTime? now,
  }) {
    final today = _calendarDay(now ?? DateTime.now(), 0);
    final limit = _anchoredMonth(today, 12);
    final projected = [...baseTxs];
    var virtualId = -1;

    for (final template in baseTxs) {
      // datesThrough gives nothing for a row that does not repeat; skipping it saves the date work.
      if (template.parentId != null || template.recurrence == 'none') continue;
      for (final date in datesThrough(template, limit)) {
        if (!date.isAfter(today)) continue;
        projected.add(template.copyWith(
          id: virtualId--,
          title: '${template.title} (Projected)',
          date: date,
          recurrence: 'none',
          recurrenceEndDate: null,
        ));
      }
    }

    projected.sort((a, b) => b.date.compareTo(a.date));
    return projected;
  }
}
