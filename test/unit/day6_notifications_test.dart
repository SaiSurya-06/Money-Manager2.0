import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/core/notifications/notification_service.dart';
import 'package:timezone/data/latest_all.dart' as tz;
import 'package:timezone/timezone.dart' as tz;

/// Day 6 (#87 #112 #113 #114). Delivery after a real zone change is checked on a device.
void main() {
  setUpAll(tz.initializeTimeZones);

  group('#87 weekly backup reminder', () {
    test('is left alone when pending in the current zone, however often the app opens', () {
      expect(NotificationService.backupNeedsScheduling(isPending: true, scheduledZone: 'Asia/Kolkata', zone: 'Asia/Kolkata'), isFalse);
    });

    test('is scheduled when none is pending, on an older install, or after a zone change', () {
      expect(NotificationService.backupNeedsScheduling(isPending: false, scheduledZone: 'Asia/Kolkata', zone: 'Asia/Kolkata'), isTrue);
      expect(NotificationService.backupNeedsScheduling(isPending: true, scheduledZone: null, zone: 'Asia/Kolkata'), isTrue);
      expect(NotificationService.backupNeedsScheduling(isPending: true, scheduledZone: 'Asia/Kolkata', zone: 'Europe/London'), isTrue);
    });

    test('always lands on the same weekday and time', () {
      final kolkata = tz.getLocation('Asia/Kolkata');
      for (var day = 1; day <= 14; day++) {
        final now = tz.TZDateTime(kolkata, 2026, 12, day, 13, 30);
        final next = NotificationService.nextWeekly(now, DateTime.sunday, 10, 0);
        expect(next.weekday, DateTime.sunday);
        expect((next.hour, next.minute), (10, 0));
        expect(next.isAfter(now), isTrue);
        expect(next.difference(now).inDays, lessThanOrEqualTo(7));
      }
    });

    test('on the day itself it waits until the time has passed', () {
      final kolkata = tz.getLocation('Asia/Kolkata');
      final sundayMorning = tz.TZDateTime(kolkata, 2026, 12, 20, 9, 0);
      expect(NotificationService.nextWeekly(sundayMorning, DateTime.sunday, 10, 0), tz.TZDateTime(kolkata, 2026, 12, 20, 10, 0));
      final sundayNoon = tz.TZDateTime(kolkata, 2026, 12, 20, 12, 0);
      expect(NotificationService.nextWeekly(sundayNoon, DateTime.sunday, 10, 0), tz.TZDateTime(kolkata, 2026, 12, 27, 10, 0));
    });
  });

  group('#112 local time', () {
    test('an older zone name from Android is still understood', () {
      final calcutta = NotificationService.zoneFor('Asia/Calcutta', const Duration(hours: 5, minutes: 30));
      expect(tz.TZDateTime.now(calcutta).timeZoneOffset, const Duration(hours: 5, minutes: 30));
    });

    test('an unknown zone name falls back to a zone with the same offset', () {
      final zone = NotificationService.zoneFor('Mars/Olympus', const Duration(hours: 5, minutes: 30));
      expect(tz.TZDateTime.now(zone).timeZoneOffset, const Duration(hours: 5, minutes: 30));
      expect(NotificationService.zoneFor(null, Duration.zero).name.isNotEmpty, isTrue);
    });

    test('a daily reminder keeps its wall time across a daylight saving change', () {
      final newYork = tz.getLocation('America/New_York');
      // The US clocks went forward on 8 March 2026.
      final before = NotificationService.nextDaily(tz.TZDateTime(newYork, 2026, 3, 6, 12, 0), 8, 0);
      final after = NotificationService.nextDaily(tz.TZDateTime(newYork, 2026, 3, 8, 12, 0), 8, 0);
      expect((before.day, before.hour, before.timeZoneOffset), (7, 8, const Duration(hours: -5)));
      expect((after.day, after.hour, after.timeZoneOffset), (9, 8, const Duration(hours: -4)));
    });

    test('the same wall time is a different instant in a different zone', () {
      final kolkata = NotificationService.nextDaily(tz.TZDateTime(tz.getLocation('Asia/Kolkata'), 2026, 12, 18, 7, 0), 8, 0);
      final london = NotificationService.nextDaily(tz.TZDateTime(tz.getLocation('Europe/London'), 2026, 12, 18, 7, 0), 8, 0);
      expect(kolkata.hour, 8);
      expect(london.hour, 8);
      expect(kolkata.isBefore(london), isTrue);
    });

    test('a day that has already passed moves to tomorrow', () {
      final kolkata = tz.getLocation('Asia/Kolkata');
      expect(NotificationService.nextDaily(tz.TZDateTime(kolkata, 2026, 12, 31, 20, 0), 8, 0), tz.TZDateTime(kolkata, 2027, 1, 1, 8, 0));
    });
  });

  group('#113 ids and privacy', () {
    test('ids are stable, differ by kind and stay inside 32 bits', () {
      expect(NotificationService.stableId(0x10000000, 'Food'), NotificationService.stableId(0x10000000, 'Food'));
      expect(NotificationService.stableId(0x10000000, 'Food'), isNot(NotificationService.stableId(0x20000000, 'Food')));
      expect(NotificationService.stableId(0x10000000, 'Food'), isNot(NotificationService.stableId(0x10000000, 'Fuel')));
      expect(NotificationService.stableId(0x40000000, 'Anything') < 0x7fffffff, isTrue);
    });

    test('financial alerts are private and errors go through the logger', () {
      final source = File('lib/core/notifications/notification_service.dart').readAsStringSync();
      expect('visibility: NotificationVisibility.private'.allMatches(source).length, 4);
      expect(source, isNot(contains('print(')));
      expect(source, isNot(contains('.hashCode')));
    });
  });

  test('#114 the widget only shows a spend stored today', () {
    final widget = (Directory('android/app/src/main/kotlin').listSync(recursive: true).whereType<File>().firstWhere((f) => f.path.endsWith('MoneyWidgetProvider.kt'))).readAsStringSync();
    final analytics = File('lib/providers/analytics_provider.dart').readAsStringSync();
    expect(analytics, contains("'today_spend_date'"));
    expect(widget, contains('today_spend_date'));
    expect(widget, contains('LocalDate.now()'));
  });
}
