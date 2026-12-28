import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/core/backup/backup_service.dart';
import 'package:money_manager/core/backup/drive_backup.dart';
import 'package:money_manager/core/database/daos/user_profile_dao.dart';
import 'package:money_manager/core/database/database.dart';
import 'package:money_manager/models/user_profile.dart';
import 'package:money_manager/pages/settings/settings_page.dart';
import 'package:money_manager/providers/auth_provider.dart';
import 'package:money_manager/providers/money_intelligence_provider.dart';
import 'package:money_manager/providers/money_map_view_model.dart';
import 'package:money_manager/providers/planning_state_provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Audit v2 No. 10, 15, 26, 35, 50 through the real Settings page. The PIN is 1234.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late ProviderContainer container;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('settings_actions_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => dir.path,
    );
    FlutterSecureStorage.setMockInitialValues({});
    container = ProviderContainer();
  });

  tearDown(() async {
    container.dispose();
    await AppDatabase.instance.close();
    await dir.delete(recursive: true);
  });

  Future<void> pumpSettings(WidgetTester tester, {bool signIn = false}) async {
    tester.view.physicalSize = const Size(1200, 3600);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await UserProfileDao().insertProfile(
        UserProfile(
          name: 'Test', preferredCurrency: 'INR',
          pinHash: sha256.convert(utf8.encode('1234')).toString(),
          biometricEnabled: false, themePreference: 'dark',
          reminderEnabled: false, reminderTime: '20:00',
        ),
        saveCredentials: (_) async {},
      );
      final auth = container.read(authProvider.notifier);
      await auth.checkProfile();
      if (signIn) expect(await auth.verifyPin('1234'), isTrue);
    });
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: SettingsPage()),
    ));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await tester.pump();
    await tester.pump();
  }

  Future<void> settle(WidgetTester tester, [int millis = 600]) async {
    await tester.runAsync(() => Future<void>.delayed(Duration(milliseconds: millis)));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  /// Waits (real time for the database and isolates, fake time for the screen) until [done];
  /// PIN checks and restores take a variable time, so a fixed pause is not enough.
  Future<void> waitFor(WidgetTester tester, bool Function() done, {int seconds = 30}) async {
    for (var i = 0; i < seconds * 10 && !done(); i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  bool shown(String text) => find.textContaining(text).evaluate().isNotEmpty;

  /// Every message on screen that mentions the restore, so a failure says what the app said.
  String restoreMessages(WidgetTester tester) => tester
      .widgetList<Text>(find.byType(Text))
      .map((t) => t.data ?? '')
      .where((s) => s.contains('estore') || s.contains('could not'))
      .join(' | ');

  Future<void> tapText(WidgetTester tester, String label, {bool first = false}) async {
    final finder = first ? find.text(label).first : find.text(label);
    await tester.ensureVisible(finder);
    await tester.pump();
    await tester.tap(finder);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  Future<String> storedCurrency(WidgetTester tester) async =>
      (await tester.runAsync(() async => (await UserProfileDao().getAllProfiles()).single.preferredCurrency))!;

  testWidgets('the picker closes, then the confirmation changes the currency (#10)', (tester) async {
    await pumpSettings(tester);

    await tapText(tester, 'INR', first: true);
    expect(find.text('Select Currency'), findsOneWidget);
    await tester.tap(find.text('USD'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    expect(find.text('Select Currency'), findsNothing, reason: 'the picker is gone');
    expect(find.text('Change currency?'), findsOneWidget, reason: 'the question is still on screen');
    expect(await storedCurrency(tester), 'INR', reason: 'nothing changes before the answer');

    await tester.tap(find.text('Change label'));
    await tester.pump();
    await waitFor(tester, () => shown('Currency updated to USD.'));

    expect(find.text('Currency updated to USD.'), findsOneWidget);
    expect(await storedCurrency(tester), 'USD');
  });

  testWidgets('declining the question leaves the currency alone (#10)', (tester) async {
    await pumpSettings(tester);
    await tapText(tester, 'INR', first: true);
    await tester.tap(find.text('USD'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    await tester.tap(find.text('Cancel'));
    await tester.pump();
    await settle(tester);

    expect(await storedCurrency(tester), 'INR');
  });

  testWidgets('a failed save is reported, not announced as done (#50)', (tester) async {
    await pumpSettings(tester);
    await tester.runAsync(() async => (await AppDatabase.instance.database).execute('''
      CREATE TRIGGER reject_update BEFORE UPDATE ON user_profile
      BEGIN SELECT RAISE(ABORT, 'simulated write failure'); END
    '''));

    await tapText(tester, 'INR', first: true);
    await tester.tap(find.text('USD'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('Change label'));
    await tester.pump();
    await waitFor(tester, () => shown('Could not change the currency'));

    expect(find.text('Could not change the currency. Please try again.'), findsOneWidget);
    expect(find.text('Currency updated to USD.'), findsNothing);
    expect(await storedCurrency(tester), 'INR');
  });

  testWidgets('a local-only copy is not shown as a cloud backup (#26)', (tester) async {
    BackupService.instance.enableSimulatedMode();
    addTearDown(BackupService.instance.signOut);
    await pumpSettings(tester);
    await tester.ensureVisible(find.text('Local copy only'));

    expect(find.text('Local copy only'), findsOneWidget);
    expect(find.text('Copies stay on this device. This is not a cloud backup.'), findsOneWidget);
    expect(find.byIcon(Icons.cloud_done_outlined), findsNothing);
    expect(find.byIcon(Icons.phone_android), findsOneWidget);
  });

  testWidgets('the Drive tile says when the last backup was, and when Google must be asked again', (tester) async {
    await pumpSettings(tester);
    await settle(tester, 300);
    final status = DriveBackup.instance.status;
    addTearDown(() => status.value = const DriveBackupStatus());
    expect(find.textContaining('Connect once.'), findsOneWidget);
    expect(find.byIcon(Icons.cloud_done_outlined), findsNothing);

    status.value = DriveBackupStatus(
        connected: true, email: 'uat@example.com', lastBackup: DateTime(2026, 12, 28, 17, 10));
    await tester.pump();
    expect(find.textContaining('Daily backup is on.'), findsOneWidget);
    expect(find.textContaining('Google account: uat@example.com'), findsOneWidget);
    expect(find.textContaining('Last backup: 28 Dec 2026, 5:10 PM'), findsOneWidget);
    expect(find.byIcon(Icons.cloud_done_outlined), findsOneWidget);

    status.value = const DriveBackupStatus(connected: true, failed: true);
    await tester.pump();
    expect(find.byIcon(Icons.cloud_done_outlined), findsNothing);
    expect(find.byIcon(Icons.warning_amber_outlined), findsOneWidget);

    status.value = const DriveBackupStatus(connected: true, failed: true, signInNeeded: true);
    await tester.pump();
    expect(find.textContaining('Backup has stopped. Tap to sign in to Google again.'), findsOneWidget);
    expect(find.byIcon(Icons.cloud_done_outlined), findsNothing);
  });

  testWidgets('the owner can keep the widget figure hidden (#15)', (tester) async {
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('home_widget'),
      (call) async {
        calls.add(call);
        return call.method == 'getWidgetData' ? false : true;
      },
    );
    addTearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('home_widget'), null));
    await pumpSettings(tester);

    await tapText(tester, 'Hide figures on home screen widget');
    await settle(tester, 100);

    final saved = calls.singleWhere((c) => c.method == 'saveWidgetData');
    expect(saved.arguments, {'id': 'widget_hide_figures', 'data': true});
    expect(calls.map((c) => c.method), contains('updateWidget'));
    final tile = find.ancestor(
        of: find.text('Hide figures on home screen widget'), matching: find.byType(SwitchListTile));
    expect(tester.widget<SwitchListTile>(tile).value, isTrue);
  });

  testWidgets('a restore resets planning, Money Map and the assistant (#35)', (tester) async {
    await pumpSettings(tester, signIn: true);
    final backup = File('${dir.path}/picked.db');
    await tester.runAsync(() => BackupService.instance.createSqliteSnapshot(backup));
    FilePicker.platform = _Picker(backup.path);
    final planning = container.read(planningStateProvider.notifier);
    final moneyMap = container.read(moneyMapViewModelProvider.notifier);
    final assistant = container.read(moneyIntelligenceProvider.notifier);
    await settle(tester, 300);

    await tapText(tester, 'Restore Database');
    await tester.tap(find.text('Browse File').first);
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('Replace'));
    await tester.pump();
    await waitFor(tester, () => shown('Restored successfully') || shown('Restore failed') || shown('could not be completed'));

    expect(find.textContaining('Restored successfully'), findsOneWidget, reason: restoreMessages(tester));
    expect(identical(container.read(planningStateProvider.notifier), planning), isFalse);
    expect(identical(container.read(moneyMapViewModelProvider.notifier), moneyMap), isFalse);
    expect(identical(container.read(moneyIntelligenceProvider.notifier), assistant), isFalse);
    await settle(tester, 500);
  });

  testWidgets('the backup sheet scrolls, so every format stays reachable on a short screen (#8, #38)', (tester) async {
    await pumpSettings(tester);
    await tapText(tester, 'Backup Database');
    await tester.pump(const Duration(seconds: 1));

    // Found on a Pixel_34: the CSV note made the sheet 87 px taller than the screen.
    expect(tester.takeException(), isNull, reason: 'the sheet must not overflow');
    await tester.dragUntilVisible(
        find.textContaining('Split purchases are saved as one row'), find.byType(SingleChildScrollView).last, const Offset(0, -100));
    expect(find.textContaining('Split purchases are saved as one row'), findsOneWidget);
  });

  testWidgets('a restore that fails says so in plain words (#82)', (tester) async {
    await pumpSettings(tester, signIn: true);
    final broken = File('${dir.path}/picked.db');
    await tester.runAsync(() => broken.writeAsString('this is not a database, SQLiteException(11): synthetic')); // real I/O
    FilePicker.platform = _Picker(broken.path);
    await settle(tester, 300);

    await tapText(tester, 'Restore Database');
    await tester.tap(find.text('Browse File').first);
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('Replace'));
    await tester.pump();
    await waitFor(tester, () => shown('Restored successfully') || shown('Restore failed') || shown('could not be completed'));

    // Either plain message is acceptable; what matters is that nothing technical reaches the screen.
    expect(shown('Restore failed') || shown('could not be completed'), isTrue, reason: restoreMessages(tester));
    expect(find.textContaining(RegExp('Exception|Error:|Instance of')), findsNothing);
    expect(find.textContaining('Restored successfully'), findsNothing);
    await settle(tester, 500);
  });

  testWidgets('a CSV restore asks before it creates the accounts it needs', (tester) async {
    await pumpSettings(tester, signIn: true);
    final csv = File('${dir.path}/picked.csv');
    await tester.runAsync(() => csv.writeAsString(
        'Date,Title,Amount,Type,Category,Account\n2026-01-02,Tea,20,expense,Food,UAT_New')); // real I/O
    FilePicker.platform = _Picker(csv.path);
    await settle(tester, 300);

    await tapText(tester, 'Restore Database');
    await tester.pump(const Duration(seconds: 1));
    await tester.ensureVisible(find.text('Browse File').last);
    await tester.pump();
    await tester.tap(find.text('Browse File').last);
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('Replace'));
    await tester.pump();
    await waitFor(tester, () => shown('Create 1 account?') || shown('Restore failed'));
    expect(find.textContaining('UAT_New'), findsOneWidget, reason: restoreMessages(tester));
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('Create and restore'));
    await tester.pump();
    await waitFor(tester, () => shown('Restored successfully') || shown('Restore failed') || shown('could not be completed'));

    expect(find.textContaining('Restored successfully'), findsOneWidget, reason: restoreMessages(tester));
    await settle(tester, 500);
  });

  testWidgets('erasing everything resets planning, Money Map and the assistant (#35)', (tester) async {
    await pumpSettings(tester, signIn: true);
    final planning = container.read(planningStateProvider.notifier);
    final moneyMap = container.read(moneyMapViewModelProvider.notifier);
    final assistant = container.read(moneyIntelligenceProvider.notifier);
    await settle(tester, 300);

    await tapText(tester, 'Delete Database');
    await tester.tap(find.text('Proceed'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    for (final digit in ['1', '2', '3', '4']) {
      await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text(digit)));
      await tester.pump();
    }
    await waitFor(tester, () => !identical(container.read(planningStateProvider.notifier), planning));

    expect(identical(container.read(planningStateProvider.notifier), planning), isFalse);
    expect(identical(container.read(moneyMapViewModelProvider.notifier), moneyMap), isFalse);
    expect(identical(container.read(moneyIntelligenceProvider.notifier), assistant), isFalse);
    await settle(tester, 500);
  });
}

class _Picker extends FilePicker {
  _Picker(this.path);
  final String path;

  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    void Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = true,
    int compressionQuality = 30,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
  }) async =>
      FilePickerResult([PlatformFile(path: path, name: 'picked.db', size: 1)]);

  @override
  Future<bool?> clearTemporaryFiles() async => true;
}
