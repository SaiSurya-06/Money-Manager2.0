import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../utils/app_logger.dart';
import '../utils/currency_formatter.dart';
// All names, because Android reports older ones such as Asia/Calcutta.
import 'package:timezone/data/latest_all.dart' as tz;
import 'package:timezone/timezone.dart' as tz;

class NotificationService {
  static final NotificationService instance = NotificationService._internal();

  static const int duplicateCheckWindowMinutes = 10;

  FlutterLocalNotificationsPlugin _localNotificationsPlugin =
      FlutterLocalNotificationsPlugin();

  /// Replaces the platform plugin so tests can record what is scheduled.
  @visibleForTesting
  set plugin(FlutterLocalNotificationsPlugin value) => _localNotificationsPlugin = value;

  NotificationService._internal();

  static const _activity = MethodChannel('com.saisurya.moneymanager/activity');
  static const _storage = FlutterSecureStorage();
  static const _backupReminderId = 202;
  static const _backupZoneKey = 'weekly_backup_reminder_zone';

  /// Reads the device time zone name; replaced in tests.
  @visibleForTesting
  Future<String?> Function() zoneName = () => _activity.invokeMethod<String>('timeZone');

  /// Points the timezone package at the device zone, so reminders keep their
  /// local wall time across daylight saving and zone changes (#112).
  Future<void> _useDeviceZone() async {
    try {
      tz.setLocalLocation(zoneFor(await zoneName(), DateTime.now().timeZoneOffset));
    } catch (e) {
      AppLogger.w('Could not read the device time zone; reminders use UTC', error: e, tag: 'Notifications');
    }
  }

  /// The zone called [name], or when the database does not know the name, any
  /// zone with the device's current UTC [offset], so wall times stay close.
  @visibleForTesting
  static tz.Location zoneFor(String? name, Duration offset) {
    if (name != null) {
      try {
        return tz.getLocation(name);
      } catch (_) {}
    }
    for (final location in tz.timeZoneDatabase.locations.values) {
      if (tz.TZDateTime.now(location).timeZoneOffset == offset) return location;
    }
    return tz.UTC;
  }

  /// Notification ids that stay the same between runs, unlike the built-in string hash (#113).
  @visibleForTesting
  static int stableId(int base, String text) {
    var hash = 0x811c9dc5;
    for (final unit in text.codeUnits) {
      hash = ((hash ^ unit) * 0x01000193) & 0x0fffffff;
    }
    return base + hash;
  }

  Future<void>? _initialization;

  Future<void> initialize() => _initialization ??= _initialize().onError(
    (Object error, StackTrace stack) {
      _initialization = null;
      Error.throwWithStackTrace(error, stack);
    },
  );

  Future<void> _initialize() async {
    // 1. Initialize Timezones
    tz.initializeTimeZones();
    await _useDeviceZone();

    // 2. Configure Android Init Settings
    // A white-on-transparent drawable: Android draws the launcher icon as a white square here.
    const AndroidInitializationSettings initializationSettingsAndroid =
        AndroidInitializationSettings('@drawable/ic_stat_notification');

    const InitializationSettings initializationSettings = InitializationSettings(
      android: initializationSettingsAndroid,
    );

    // 3. Initialize the plugin
    await _localNotificationsPlugin.initialize(
      initializationSettings,
      onDidReceiveNotificationResponse: _onDidReceiveNotification,
    );

    // Create standard channels
    await _createNotificationChannels();
  }

  Future<void> _createNotificationChannels() async {
    const AndroidNotificationChannel alertsChannel = AndroidNotificationChannel(
      'budget_alerts', // id
      'Budget Alerts', // title
      description: 'Triggered when category budgets reach 80% or 100%',
      importance: Importance.high,
      playSound: true,
      enableVibration: true,
    );

    const AndroidNotificationChannel remindersChannel = AndroidNotificationChannel(
      'daily_reminders', // id
      'Daily Reminders', // title
      description: 'Scheduled daily logging reminders',
      importance: Importance.defaultImportance,
      playSound: true,
      enableVibration: true,
    );

    const AndroidNotificationChannel backupChannel = AndroidNotificationChannel(
      'weekly_backup_reminders', // id
      'Weekly Backup Reminders', // title
      description: 'Weekly reminders to backup database',
      importance: Importance.high,
      playSound: true,
      enableVibration: true,
    );

    const AndroidNotificationChannel monthEndChannel = AndroidNotificationChannel(
      'month_end_reminders', // id
      'Month End Reminders', // title
      description: 'Reminders to plan your monthly budget',
      importance: Importance.high,
      playSound: true,
      enableVibration: true,
    );

    final AndroidFlutterLocalNotificationsPlugin? androidImplementation =
        _localNotificationsPlugin.resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>();

    if (androidImplementation != null) {
      await androidImplementation.createNotificationChannel(alertsChannel);
      await androidImplementation.createNotificationChannel(remindersChannel);
      await androidImplementation.createNotificationChannel(backupChannel);
      await androidImplementation.createNotificationChannel(monthEndChannel);
    }
  }

  Future<bool> requestPermissions() async {
    final AndroidFlutterLocalNotificationsPlugin? androidImplementation =
        _localNotificationsPlugin.resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>();

    if (androidImplementation != null) {
      final bool? granted = await androidImplementation.requestNotificationsPermission();
      return granted ?? false;
    }
    return false;
  }

  static const _askedKey = 'notification_permission_asked';

  @visibleForTesting
  Future<bool> Function()? permissionRequest;

  /// Asks for the notification permission once per install. A refusal is
  /// remembered; Settings shows the blocked state instead of asking again (#42).
  Future<void> requestPermissionOnce() async {
    const storage = FlutterSecureStorage();
    try {
      if (await storage.read(key: _askedKey) != null) return;
      await storage.write(key: _askedKey, value: '1');
      await (permissionRequest ?? requestPermissions)();
    } catch (e) {
      AppLogger.w('Notification permission request failed', error: e, tag: 'Notifications');
    }
  }

  /// Applies a profile's reminder setting after sign-in. Budget and limit alerts are always on,
  /// so the permission is asked once per install whether or not the daily reminder is.
  Future<void> applyReminderSettings({
    required bool hasProfile,
    required bool reminderEnabled,
    required String reminderTime,
  }) async {
    await initialize();
    if (hasProfile) await requestPermissionOnce();
    final parts = reminderTime.split(':');
    if (hasProfile && reminderEnabled && parts.length == 2) {
      await scheduleDailyReminder(int.parse(parts[0]), int.parse(parts[1]));
    } else if (!reminderEnabled || !hasProfile) {
      await cancelDailyReminder();
    }
  }

  /// Whether Android currently lets this app post. Unknown counts as allowed.
  Future<bool> areAllowed() async {
    try {
      return await _localNotificationsPlugin
              .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
              ?.areNotificationsEnabled() ??
          true;
    } catch (e) {
      AppLogger.w('Could not read the notification permission', error: e, tag: 'Notifications');
      return true;
    }
  }

  /// Show an immediate notification for budget limit reached
  Future<void> showBudgetAlert(String categoryName, double percentageUsed) async {
    try {
      const AndroidNotificationDetails androidDetails = AndroidNotificationDetails(
        'budget_alerts',
        'Budget Alerts',
        channelDescription: 'Triggered when category budgets reach 80% or 100%',
        importance: Importance.max,
        priority: Priority.high,
        ticker: 'ticker',
        visibility: NotificationVisibility.private,
      );

      const NotificationDetails platformDetails = NotificationDetails(
        android: androidDetails,
      );

      final String message = percentageUsed >= 100.0
          ? '🚨 Budget for "$categoryName" has been fully exhausted! (100% Used)'
          : '⚠️ Budget for "$categoryName" is 80% used. Be mindful of your spending!';

      await _localNotificationsPlugin.show(
        stableId(0x10000000, categoryName),
        'Budget Warning',
        message,
        platformDetails,
      );
    } catch (e, stack) {
      AppLogger.e('showBudgetAlert failed', error: e, stackTrace: stack, tag: 'Notifications');
    }
  }

  /// Alert texts show amounts in the profile's currency, with its symbol.
  @visibleForTesting
  static String categoryLimitBody(String categoryName, double limitAmount) =>
      '🚨 You have exceeded your spending limit for "$categoryName"! (Limit: ${CurrencyFormatter.format(limitAmount, CurrencyFormatter.displayCurrency)})';

  @visibleForTesting
  static String duplicateBody(String title, double amount) =>
      '⚠️ A similar transaction for "$title" of ${CurrencyFormatter.format(amount, CurrencyFormatter.displayCurrency)} was logged within the last $duplicateCheckWindowMinutes minutes.';

  /// Show an immediate notification for category limit reached
  Future<void> showCategoryLimitAlert(String categoryName, double limitAmount) async {
    try {
      const AndroidNotificationDetails androidDetails = AndroidNotificationDetails(
        'budget_alerts',
        'Budget Alerts',
        channelDescription: 'Triggered when category budgets reach 80% or 100%',
        importance: Importance.max,
        priority: Priority.high,
        ticker: 'ticker',
        visibility: NotificationVisibility.private,
      );

      const NotificationDetails platformDetails = NotificationDetails(
        android: androidDetails,
      );

      await _localNotificationsPlugin.show(
        stableId(0x20000000, categoryName),
        'Category Limit Exceeded',
        categoryLimitBody(categoryName, limitAmount),
        platformDetails,
      );
    } catch (e, stack) {
      AppLogger.e('showCategoryLimitAlert failed', error: e, stackTrace: stack, tag: 'Notifications');
    }
  }

  /// Show an immediate notification for duplicate transaction detected
  Future<void> showDuplicateAlert(String title, double amount) async {
    try {
      const AndroidNotificationDetails androidDetails = AndroidNotificationDetails(
        'budget_alerts',
        'Budget Alerts',
        channelDescription: 'Triggered when category budgets reach 80% or 100%',
        importance: Importance.max,
        priority: Priority.high,
        ticker: 'ticker',
        visibility: NotificationVisibility.private,
      );

      const NotificationDetails platformDetails = NotificationDetails(
        android: androidDetails,
      );

      await _localNotificationsPlugin.show(
        stableId(0x30000000, title),
        'Duplicate Transaction Detected',
        duplicateBody(title, amount),
        platformDetails,
      );
    } catch (e, stack) {
      AppLogger.e('showDuplicateAlert failed', error: e, stackTrace: stack, tag: 'Notifications');
    }
  }

  /// Show a custom local alert notification
  Future<void> showCustomAlert(String title, String body) async {
    try {
      const AndroidNotificationDetails androidDetails = AndroidNotificationDetails(
        'budget_alerts',
        'Budget Alerts',
        channelDescription: 'Triggered when custom alerts are enabled',
        importance: Importance.max,
        priority: Priority.high,
        visibility: NotificationVisibility.private,
      );

      const NotificationDetails platformDetails = NotificationDetails(
        android: androidDetails,
      );

      await _localNotificationsPlugin.show(
        stableId(0x40000000, title),
        title,
        body,
        platformDetails,
      );
    } catch (e, stack) {
      AppLogger.e('showCustomAlert failed', error: e, stackTrace: stack, tag: 'Notifications');
    }
  }

  /// Show an immediate notification for security lockout cooldown
  Future<void> showLockoutAlert() async {
    try {
      const AndroidNotificationDetails androidDetails = AndroidNotificationDetails(
        'budget_alerts',
        'Budget Alerts',
        channelDescription: 'Triggered when security events occur',
        importance: Importance.max,
        priority: Priority.high,
      );

      const NotificationDetails platformDetails = NotificationDetails(
        android: androidDetails,
      );

      await _localNotificationsPlugin.show(
        999,
        'Security Lockout Active',
        '🚨 Money Manager has been locked for 30 minutes due to 5 failed PIN entry attempts.',
        platformDetails,
      );
    } catch (e, stack) {
      AppLogger.e('showLockoutAlert failed', error: e, stackTrace: stack, tag: 'Notifications');
    }
  }

  /// Schedule a daily reminder at a custom hour and minute
  /// Returns false, and logs why, when Android did not accept the schedule.
  Future<bool> scheduleDailyReminder(int hour, int minute) async {
    try {
      // Cancel existing reminder first to prevent duplicates
      await cancelDailyReminder();

      const AndroidNotificationDetails androidDetails = AndroidNotificationDetails(
        'daily_reminders',
        'Daily Reminders',
        channelDescription: 'Scheduled daily logging reminders',
        importance: Importance.defaultImportance,
        priority: Priority.defaultPriority,
      );

      const NotificationDetails platformDetails = NotificationDetails(
        android: androidDetails,
      );

      await _useDeviceZone();
      final tz.TZDateTime scheduledDate = nextDaily(tz.TZDateTime.now(tz.local), hour, minute);

      await _localNotificationsPlugin.zonedSchedule(
        101, // Unique ID for daily reminder
        '📝 Daily Expense Logger',
        "Don't forget to log today's transactions to stay on top of your budget!",
        scheduledDate,
        platformDetails,
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        uiLocalNotificationDateInterpretation:
            UILocalNotificationDateInterpretation.absoluteTime,
        matchDateTimeComponents: DateTimeComponents.time, // Matches time daily
      );
      return true;
    } catch (e, stack) {
      AppLogger.e('Could not schedule the daily reminder', error: e, stackTrace: stack, tag: 'Notifications');
      return false;
    }
  }

  /// The backup reminder fires every Sunday at 10:00 local time. It is only
  /// rescheduled when none is pending or the device zone changed, so opening
  /// the app never moves it (#87, #112).
  Future<void> scheduleWeeklyBackupReminder() async {
    try {
      await _useDeviceZone();
      final zone = tz.local.name;
      final pending = await _localNotificationsPlugin.pendingNotificationRequests();
      if (!backupNeedsScheduling(
        isPending: pending.any((p) => p.id == _backupReminderId),
        scheduledZone: await _storage.read(key: _backupZoneKey),
        zone: zone,
      )) {
        return;
      }
      // Also clears reminders that earlier versions kept moving day by day.
      await _localNotificationsPlugin.cancel(_backupReminderId);

      const AndroidNotificationDetails androidDetails = AndroidNotificationDetails(
        'weekly_backup_reminders',
        'Weekly Backup Reminders',
        channelDescription: 'Weekly reminders to backup database',
        importance: Importance.high,
        priority: Priority.high,
      );

      await _localNotificationsPlugin.zonedSchedule(
        _backupReminderId,
        '💾 Database Backup Reminder',
        "It's time to back up your database! Save a local backup now to secure your financial data.",
        nextWeekly(tz.TZDateTime.now(tz.local), DateTime.sunday, 10, 0),
        const NotificationDetails(android: androidDetails),
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        uiLocalNotificationDateInterpretation: UILocalNotificationDateInterpretation.absoluteTime,
        matchDateTimeComponents: DateTimeComponents.dayOfWeekAndTime,
      );
      await _storage.write(key: _backupZoneKey, value: zone);
    } catch (e, stack) {
      AppLogger.e('Could not schedule the weekly backup reminder', error: e, stackTrace: stack, tag: 'Notifications');
    }
  }

  static List<DateTime> monthEndReminderDates(DateTime now) {
    final dates = <DateTime>[];
    for (var offset = 0; dates.length < 12; offset++) {
      final date = DateTime(now.year, now.month + offset + 1, 0, 18);
      if (date.isAfter(now)) dates.add(date);
    }
    return dates;
  }

  Future<void> scheduleMonthEndBudgetReminder() async {
    try {
      const AndroidNotificationDetails androidDetails = AndroidNotificationDetails(
        'month_end_reminders',
        'Month End Reminders',
        channelDescription: 'Reminders to plan your monthly budget',
        importance: Importance.high,
        priority: Priority.high,
      );

      const NotificationDetails platformDetails = NotificationDetails(
        android: androidDetails,
      );

      await _useDeviceZone();
      // Remove the former repeating day-of-month alarm.
      await _localNotificationsPlugin.cancel(303);
      final dates = monthEndReminderDates(DateTime.now());
      for (var index = 0; index < dates.length; index++) {
        await _localNotificationsPlugin.zonedSchedule(
          3100 + index,
          '📅 Plan Your Budget',
          'The month is ending! Plan your budget splits and category limits now in the Money Map.',
          tz.TZDateTime.from(dates[index], tz.local),
          platformDetails,
          androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
          uiLocalNotificationDateInterpretation: UILocalNotificationDateInterpretation.absoluteTime,
        );
      }
    } catch (e, stack) {
      AppLogger.e('scheduleMonthEndBudgetReminder failed', error: e, stackTrace: stack, tag: 'Notifications');
    }
  }

  Future<void> showMonthlyReportAlert(String monthStr) async {
    try {
      const AndroidNotificationDetails androidDetails = AndroidNotificationDetails(
        'monthly_reports',
        'Monthly Financial Reports',
        channelDescription: 'Alerts when automated monthly financial and budget PDF reports are generated',
        importance: Importance.high,
        priority: Priority.high,
        playSound: true,
      );
      const NotificationDetails platformDetails = NotificationDetails(android: androidDetails);
      await _localNotificationsPlugin.show(
        404,
        '📄 Monthly Financial Reports Ready',
        'Your financial analysis and budget performance reports for $monthStr are ready.',
        platformDetails,
      );
    } catch (e, stack) {
      AppLogger.e('showMonthlyReportAlert failed', error: e, stackTrace: stack, tag: 'Notifications');
    }
  }

  /// Removes every scheduled and shown notification, used when erasing data.
  Future<void> cancelAll() => _localNotificationsPlugin.cancelAll();

  Future<void> cancelDailyReminder() async {
    try {
      await _localNotificationsPlugin.cancel(101);
    } catch (e, stack) {
      AppLogger.e('cancelDailyReminder failed', error: e, stackTrace: stack, tag: 'Notifications');
    }
  }

  /// A pending reminder made in the current zone is left alone; anything else
  /// (none pending, an older install, a zone change) is scheduled again.
  @visibleForTesting
  static bool backupNeedsScheduling({required bool isPending, required String? scheduledZone, required String zone}) =>
      !isPending || scheduledZone != zone;

  /// The next [hour]:[minute] after [now], in the zone of [now].
  @visibleForTesting
  static tz.TZDateTime nextDaily(tz.TZDateTime now, int hour, int minute) {
    final today = tz.TZDateTime(now.location, now.year, now.month, now.day, hour, minute);
    return today.isAfter(now) ? today : tz.TZDateTime(now.location, now.year, now.month, now.day + 1, hour, minute);
  }

  /// The next [weekday] ([DateTime.monday] to [DateTime.sunday]) at [hour]:[minute] after [now].
  @visibleForTesting
  static tz.TZDateTime nextWeekly(tz.TZDateTime now, int weekday, int hour, int minute) {
    final days = (weekday - now.weekday) % 7;
    final target = tz.TZDateTime(now.location, now.year, now.month, now.day + days, hour, minute);
    return target.isAfter(now) ? target : tz.TZDateTime(now.location, now.year, now.month, now.day + days + 7, hour, minute);
  }

  void _onDidReceiveNotification(NotificationResponse details) {
    // Handle notification click if needed
  }
}
