import 'package:intl/intl.dart';

class DateHelpers {
  static String formatDate(DateTime date) {
    return DateFormat('MMM dd, yyyy').format(date);
  }

  static String formatMonthYear(DateTime date) {
    return DateFormat('MMMM yyyy').format(date);
  }

  static String toMonthString(DateTime date) {
    return DateFormat('yyyy-MM').format(date);
  }

  /// First day of [monthStr] ('yyyy-MM') and of the next month, as stored dates
  /// ('yyyy-MM-dd'). A range lets SQLite use the date index; strftime cannot.
  static List<String> monthRange(String monthStr) {
    final start = parseMonthString(monthStr);
    String text(DateTime d) => '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-01';
    return [text(start), text(DateTime(start.year, start.month + 1))];
  }

  static DateTime parseMonthString(String monthStr) {
    final parts = monthStr.split('-');
    final year = int.parse(parts[0]);
    final month = int.parse(parts[1]);
    return DateTime(year, month);
  }

  /// True when the calendar day of [date] is [start]'s day, [end]'s day or between
  /// them. Times of day are ignored, so a picked last day is always included.
  static bool isWithinDays(DateTime date, DateTime start, DateTime end) {
    final day = DateTime(date.year, date.month, date.day);
    return !day.isBefore(DateTime(start.year, start.month, start.day)) &&
        !day.isAfter(DateTime(end.year, end.month, end.day));
  }

  static String formatTime(String hhMm) {
    final parts = hhMm.split(':');
    final hour = int.parse(parts[0]);
    final minute = int.parse(parts[1]);
    final tempDate = DateTime(2026, 1, 1, hour, minute);
    return DateFormat('h:mm a').format(tempDate);
  }
}
