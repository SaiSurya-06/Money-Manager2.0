import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/core/notifications/notification_service.dart';
import 'package:money_manager/core/utils/currency_formatter.dart';
import 'package:timezone/data/latest_all.dart' as tz;
import 'package:timezone/timezone.dart' as tz;

/// Records what the app asks Android to schedule or show; nothing reaches a device.
class _Plugin extends Fake implements FlutterLocalNotificationsPlugin {
  final scheduled = <_Scheduled>[];
  final shown = <_Shown>[];
  final cancelled = <int>[];
  var pending = <PendingNotificationRequest>[];
  var failScheduling = false;

  @override
  Future<bool?> initialize(
    InitializationSettings initializationSettings, {
    DidReceiveNotificationResponseCallback? onDidReceiveNotificationResponse,
    DidReceiveBackgroundNotificationResponseCallback? onDidReceiveBackgroundNotificationResponse,
  }) async => true;

  // No Android implementation exists on the test host; everything else unexpected still throws.
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      invocation.memberName == #resolvePlatformSpecificImplementation ? null : super.noSuchMethod(invocation);

  @override
  Future<void> zonedSchedule(
    int id,
    String? title,
    String? body,
    tz.TZDateTime scheduledDate,
    NotificationDetails notificationDetails, {
    required UILocalNotificationDateInterpretation uiLocalNotificationDateInterpretation,
    bool androidAllowWhileIdle = false,
    AndroidScheduleMode? androidScheduleMode,
    String? payload,
    DateTimeComponents? matchDateTimeComponents,
  }) async {
    if (failScheduling) throw StateError('Android refused the schedule');
    scheduled.add(_Scheduled(id, title, scheduledDate, matchDateTimeComponents));
  }

  @override
  Future<void> show(int id, String? title, String? body, NotificationDetails? notificationDetails,
      {String? payload}) async {
    shown.add(_Shown(id, title, body, notificationDetails?.android?.visibility));
  }

  @override
  Future<void> cancel(int id, {String? tag}) async => cancelled.add(id);

  @override
  Future<List<PendingNotificationRequest>> pendingNotificationRequests() async => pending;
}

class _Scheduled {
  _Scheduled(this.id, this.title, this.at, this.match);
  final int id;
  final String? title;
  final tz.TZDateTime at;
  final DateTimeComponents? match;
}

class _Shown {
  _Shown(this.id, this.title, this.body, this.visibility);
  final int id;
  final String? title;
  final String? body;
  final NotificationVisibility? visibility;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final service = NotificationService.instance;
  late _Plugin plugin;
  var zone = 'Asia/Kolkata';

  setUpAll(tz.initializeTimeZones);

  setUp(() {
    plugin = _Plugin();
    service.plugin = plugin;
    zone = 'Asia/Kolkata';
    service.zoneName = () async => zone;
    FlutterSecureStorage.setMockInitialValues({});
    CurrencyFormatter.displayCurrency = 'INR';
  });

  tearDown(() {
    service.permissionRequest = null;
    CurrencyFormatter.displayCurrency = 'USD';
  });

  group('daily reminder', () {
    test('is scheduled once a day at the chosen local time, after clearing the old one', () async {
      expect(await service.scheduleDailyReminder(8, 30), isTrue);

      expect(plugin.cancelled, [101]);
      final reminder = plugin.scheduled.single;
      expect(reminder.id, 101);
      expect(reminder.match, DateTimeComponents.time);
      expect(reminder.at.location.name, 'Asia/Kolkata');
      expect((reminder.at.hour, reminder.at.minute), (8, 30));
      expect(reminder.at.isAfter(tz.TZDateTime.now(tz.local)), isTrue);
    });

    test('reports failure, instead of pretending, when Android refuses the schedule', () async {
      plugin.failScheduling = true;
      expect(await service.scheduleDailyReminder(8, 30), isFalse);
      expect(plugin.scheduled, isEmpty);
    });
  });

  group('weekly backup reminder', () {
    test('is set for Sunday 10:00 local time, and left alone while it is pending in the same zone', () async {
      await service.scheduleWeeklyBackupReminder();
      final reminder = plugin.scheduled.single;
      expect(reminder.id, 202);
      expect(reminder.match, DateTimeComponents.dayOfWeekAndTime);
      expect((reminder.at.weekday, reminder.at.hour, reminder.at.minute), (DateTime.sunday, 10, 0));

      plugin.pending = [const PendingNotificationRequest(202, 'Backup', null, null)];
      await service.scheduleWeeklyBackupReminder();
      expect(plugin.scheduled, hasLength(1), reason: 'opening the app again must not move it');
    });

    test('is scheduled again when the device time zone changes', () async {
      await service.scheduleWeeklyBackupReminder();
      plugin.pending = [const PendingNotificationRequest(202, 'Backup', null, null)];
      zone = 'Europe/London';
      await service.scheduleWeeklyBackupReminder();

      expect(plugin.scheduled, hasLength(2));
      expect(plugin.scheduled.last.at.location.name, 'Europe/London');
    });
  });

  test('month-end reminders cover the next twelve month ends, all in the future, a month apart', () async {
    await service.scheduleMonthEndBudgetReminder();

    expect(plugin.cancelled, contains(303), reason: 'the old repeating alarm is removed');
    expect(plugin.scheduled.map((s) => s.id), [for (var i = 0; i < 12; i++) 3100 + i]);
    final now = tz.TZDateTime.now(tz.local);
    for (final reminder in plugin.scheduled) {
      expect(reminder.at.isAfter(now), isTrue);
    }
    for (var i = 1; i < plugin.scheduled.length; i++) {
      final gap = plugin.scheduled[i].at.difference(plugin.scheduled[i - 1].at).inDays;
      expect(gap, inInclusiveRange(27, 32));
    }
  });

  group('permission and reminder setting after sign-in', () {
    var asked = 0;
    setUp(() {
      asked = 0;
      service.permissionRequest = () async {
        asked++;
        return true;
      };
    });

    test('a profile with the daily reminder off is still asked for permission, once', () async {
      await service.applyReminderSettings(hasProfile: true, reminderEnabled: false, reminderTime: '20:00');
      await service.applyReminderSettings(hasProfile: true, reminderEnabled: false, reminderTime: '20:00');

      expect(asked, 1);
      expect(plugin.scheduled, isEmpty);
      expect(plugin.cancelled, [101, 101]);
    });

    test('a profile with the daily reminder on is asked once and gets its reminder', () async {
      await service.applyReminderSettings(hasProfile: true, reminderEnabled: true, reminderTime: '07:15');

      expect(asked, 1);
      expect((plugin.scheduled.single.at.hour, plugin.scheduled.single.at.minute), (7, 15));
    });

    test('nothing is asked before a profile exists', () async {
      await service.applyReminderSettings(hasProfile: false, reminderEnabled: false, reminderTime: '');
      expect(asked, 0);
    });
  });

  group('alerts', () {
    test('show amounts with the currency symbol', () async {
      await service.showCategoryLimitAlert('Food', 1500);
      await service.showDuplicateAlert('Coffee', 250);

      expect(plugin.shown[0].body, contains('₹1,500'));
      expect(plugin.shown[1].body, contains('₹250'));
    });

    test('are private on the lock screen', () async {
      await service.showBudgetAlert('Food', 100);
      await service.showCategoryLimitAlert('Food', 1500);
      await service.showDuplicateAlert('Coffee', 250);
      await service.showCustomAlert('Custom', 'Body');

      expect(plugin.shown, hasLength(4));
      expect(plugin.shown.map((s) => s.visibility), everyElement(NotificationVisibility.private));
    });
  });
}
