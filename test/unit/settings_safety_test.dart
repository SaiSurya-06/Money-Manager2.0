import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/core/database/daos/user_profile_dao.dart';
import 'package:money_manager/core/database/database.dart';
import 'package:money_manager/core/notifications/notification_service.dart';
import 'package:money_manager/core/services/data_eraser.dart';
import 'package:money_manager/models/user_profile.dart';
import 'package:money_manager/pages/settings/settings_page.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Counts the reminder clean-up calls; nothing reaches Android.
class _ReminderPlugin extends Fake implements FlutterLocalNotificationsPlugin {
  var cancelAllCalls = 0;
  var failCancelAll = false;

  @override
  Future<void> cancelAll() async {
    cancelAllCalls++;
    if (failCancelAll) throw StateError('Android refused');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('settings_safety_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => dir.path,
    );
    FlutterSecureStorage.setMockInitialValues({'user_pin_salt_1_x': 'salt', 'partner': 'token'});
  });

  tearDown(() async {
    DataEraser.runMobileSteps = null;
    await AppDatabase.instance.close();
    await dir.delete(recursive: true);
  });

  Future<void> addProfile() async => UserProfileDao().insertProfile(
        UserProfile(
          name: 'Test', preferredCurrency: 'INR', pinHash: 'x',
          biometricEnabled: false, themePreference: 'dark',
          reminderEnabled: false, reminderTime: '20:00',
        ),
        saveCredentials: (_) async {},
      );

  test('erasing leaves no profile, credential or app file, only foreign files (#41)', () async {
    await addProfile();
    for (final name in ['partner_sync_state.json', 'language.txt', 'pre_restore_backup.db', 'keep.txt']) {
      File('${dir.path}/$name').writeAsStringSync('x');
    }
    File('${dir.path}/reports/monthly/profile-1/a.pdf').createSync(recursive: true);
    Directory('${dir.path}/restore_abc').createSync();

    await DataEraser.eraseAll();

    expect(dir.listSync().map((e) => e.uri.pathSegments.where((s) => s.isNotEmpty).last), ['keep.txt']);
    expect(await const FlutterSecureStorage().readAll(), isEmpty);
    expect(await UserProfileDao().getAllProfiles(), isEmpty, reason: 'a fresh start follows');
  });

  group('the phone-only erase steps (#41)', () {
    const widget = MethodChannel('home_widget');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    late Directory cache;
    late Directory support;
    late _ReminderPlugin reminders;
    late List<String> widgetCalls;

    setUp(() {
      cache = Directory('${dir.path}/cache')..createSync();
      support = Directory('${dir.path}/support')..createSync();
      File('${cache.path}/export.csv').writeAsStringSync('x');
      File('${support.path}/error_log.txt').writeAsStringSync('x');
      File('${dir.path}/keep.txt').writeAsStringSync('x');
      widgetCalls = [];
      reminders = _ReminderPlugin();
      NotificationService.instance.plugin = reminders;
      DataEraser.runMobileSteps = true;
      messenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (call) async => switch (call.method) {
          'getTemporaryDirectory' => cache.path,
          'getApplicationSupportDirectory' => support.path,
          _ => dir.path,
        },
      );
      messenger.setMockMethodCallHandler(widget, (call) async {
        final args = call.arguments as Map<Object?, Object?>;
        widgetCalls.add(call.method == 'saveWidgetData' ? '${args['id']}=${args['data']}' : call.method);
        return true;
      });
    });

    tearDown(() {
      messenger.setMockMethodCallHandler(widget, null);
      // The settings page tests below use the real service object.
      NotificationService.instance.plugin = FlutterLocalNotificationsPlugin();
    });

    test('clears cache and support files, cancels reminders and blanks the widget', () async {
      await DataEraser.eraseAll();

      expect(cache.listSync(), isEmpty);
      expect(support.listSync(), isEmpty);
      expect(reminders.cancelAllCalls, 1);
      expect(widgetCalls, [
        'net_worth=••••••',
        'today_spend=••••••',
        'today_income=••••••',
        'updateWidget',
      ]);
      expect(File('${dir.path}/keep.txt').existsSync(), isTrue, reason: 'foreign files stay');
    });

    test('a failed step does not stop the others, and the failure is reported', () async {
      reminders.failCancelAll = true;

      await expectLater(
        DataEraser.eraseAll(),
        throwsA(isA<StateError>().having((e) => e.message, 'message', contains('reminders'))),
      );

      expect(cache.listSync(), isEmpty);
      expect(support.listSync(), isEmpty);
      expect(widgetCalls, contains('updateWidget'));
    });
  });

  Future<void> pumpSettings(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 3200);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.runAsync(addProfile);
    await tester.pumpWidget(const ProviderScope(child: MaterialApp(home: SettingsPage())));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await tester.pump();
    await tester.pump();
  }

  Future<void> open(WidgetTester tester, String label) async {
    await tester.ensureVisible(find.text(label));
    await tester.pump();
    await tester.tap(find.text(label));
    await tester.pump(); // starts the route animation
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('dismissing the wipe dialog does nothing (#85)', (tester) async {
    await pumpSettings(tester);
    await open(tester, 'Wipe & Uninstall App Data');
    expect(find.text('Back Up & Wipe'), findsOneWidget);

    await tester.tapAt(const Offset(5, 5));
    await tester.pump(); // starts the dismiss animation
    await tester.pump(const Duration(seconds: 1));

    expect(find.text('Back Up & Wipe'), findsNothing);
    expect(find.text('Verify security PIN'), findsNothing);
  });

  testWidgets('restore asks first, and cancel overwrites nothing (#12)', (tester) async {
    await pumpSettings(tester);
    await open(tester, 'Restore Database');
    await tester.tap(find.text('Browse File').first);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Replace your data?'), findsOneWidget);

    await tester.tap(find.text('Cancel'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    expect(find.text('Replace your data?'), findsNothing);
    expect(find.text('Restore Options'), findsOneWidget);
  });
}
