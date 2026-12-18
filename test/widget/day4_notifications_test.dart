import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/core/notifications/notification_service.dart';
import 'package:money_manager/widgets/common/notifications_blocked_notice.dart';

/// Day 4 (#42 #43). Delivery itself is checked on a device; these cover the logic.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('#42 permission', () {
    final service = NotificationService.instance;
    var asked = 0;

    setUp(() {
      asked = 0;
      FlutterSecureStorage.setMockInitialValues({});
    });
    tearDown(() => service.permissionRequest = null);

    test('is asked once, and not again after it was granted', () async {
      service.permissionRequest = () async {
        asked++;
        return true;
      };
      await service.requestPermissionOnce();
      await service.requestPermissionOnce();
      expect(asked, 1);
    });

    test('is not asked again after a refusal', () async {
      service.permissionRequest = () async {
        asked++;
        return false;
      };
      await service.requestPermissionOnce();
      await service.requestPermissionOnce();
      expect(asked, 1);
    });

    Future<void> show(WidgetTester tester, Future<bool> Function() check) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: NotificationsBlockedNotice(check: check)),
      ));
      await tester.pump();
    }

    testWidgets('Settings says when notifications are blocked', (tester) async {
      await show(tester, () async => false);
      expect(find.textContaining('Notifications are blocked'), findsOneWidget);
    });

    testWidgets('Settings says nothing when they are allowed', (tester) async {
      await show(tester, () async => true);
      expect(find.textContaining('Notifications are blocked'), findsNothing);
    });

    testWidgets('the state is read again on return to the app', (tester) async {
      var allowed = false;
      await show(tester, () async => allowed);
      allowed = true;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pump();
      expect(find.textContaining('Notifications are blocked'), findsNothing);
    });
  });

  test('#43 shrinker rules for the stored schedules and the icon are present', () {
    final rules = File('android/app/proguard-rules.pro').readAsStringSync();
    for (final rule in [
      '-keepattributes Signature',
      '-keep,allowobfuscation,allowshrinking class * extends com.google.gson.reflect.TypeToken',
      '-keep class com.dexterous.** { *; }',
    ]) {
      expect(rules, contains(rule));
    }
    final keep = File('android/app/src/main/res/raw/keep.xml').readAsStringSync();
    expect(keep, contains('@mipmap/ic_launcher'));
    // The status bar icon must be a drawable Android can tint, not the launcher mipmap (white square).
    expect(keep, contains('@drawable/ic_stat_notification'));
    expect(File('android/app/src/main/res/drawable/ic_stat_notification.xml').existsSync(), isTrue);
  });
}
