import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/core/database/daos/user_profile_dao.dart';
import 'package:money_manager/core/database/database.dart';
import 'package:money_manager/models/user_profile.dart';
import 'package:money_manager/pages/auth/login_page.dart';
import 'package:money_manager/pages/auth/pin_setup_page.dart';
import 'package:money_manager/providers/auth_provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(sqfliteFfiInit);
  late Database db;

  setUp(() async {
    db = await databaseFactoryFfiNoIsolate.openDatabase(inMemoryDatabasePath);
    AppDatabase.setMockDatabase(db);
    FlutterSecureStorage.setMockInitialValues({});
    await db.execute('''
      CREATE TABLE user_profile (
        id INTEGER PRIMARY KEY, name TEXT NOT NULL, preferred_currency TEXT NOT NULL,
        pin_hash TEXT NOT NULL, biometric_enabled INTEGER NOT NULL,
        theme_preference TEXT NOT NULL, reminder_enabled INTEGER NOT NULL,
        reminder_time TEXT NOT NULL
      )
    ''');
  });

  tearDown(() async => AppDatabase.instance.close());

  Future<int> addProfile({bool biometric = false}) => UserProfileDao().insertProfile(
        UserProfile(
          name: 'Test', preferredCurrency: 'INR',
          pinHash: sha256.convert(utf8.encode('1234')).toString(),
          biometricEnabled: biometric, themePreference: 'dark',
          reminderEnabled: false, reminderTime: '20:00',
        ),
        saveCredentials: (_) async {},
      );

  Future<AuthNotifier> notifier() async {
    final auth = AuthNotifier();
    addTearDown(auth.dispose);
    await auth.checkProfile();
    return auth;
  }

  test('a locked app cannot create a profile (#1)', () async {
    await addProfile();
    final auth = await notifier();

    expect(await auth.startCreateProfile('1234'), isFalse);
    expect(await auth.setupPin('Intruder', 'INR', '5827'), isFalse);
    expect(auth.state.status, AuthStatus.unauthenticated);
    expect(await UserProfileDao().getAllProfiles(), hasLength(1));
  });

  test('adding a profile needs the current PIN, and leaving it stays locked (#1)', () async {
    await addProfile();
    final auth = await notifier();
    await auth.verifyPin('1234');

    expect(await auth.startCreateProfile('9999'), isFalse);
    expect(auth.state.status, AuthStatus.authenticated);
    expect(await auth.startCreateProfile('1234'), isTrue);
    expect(auth.state.status, AuthStatus.pinSetupRequired);
    auth.logout();
    expect(auth.state.status, AuthStatus.unauthenticated);
  });

  test('returning after the grace period locks, a short switch does not (#14)', () async {
    await addProfile();
    final auth = await notifier();
    await auth.verifyPin('1234');
    final start = DateTime(2026, 1, 1, 12);

    auth.appBackgrounded(now: start);
    auth.appResumed(now: start.add(AuthNotifier.lockAfter - const Duration(seconds: 1)));
    expect(auth.state.status, AuthStatus.authenticated);

    auth.appBackgrounded(now: start);
    auth.appResumed(now: start.add(AuthNotifier.lockAfter));
    expect(auth.state.status, AuthStatus.unauthenticated);

    await auth.verifyPin('1234');
    auth.appBackgrounded(now: start);
    auth.appResumed(now: start.subtract(const Duration(hours: 1)));
    expect(auth.state.status, AuthStatus.unauthenticated);
  });

  test('a PIN lockout also blocks biometrics (#14)', () async {
    await addProfile(biometric: true);
    await const FlutterSecureStorage().write(
      key: 'user_pin_lockout',
      value: jsonEncode({
        'failures': 5,
        'until': DateTime.now().add(const Duration(minutes: 10)).millisecondsSinceEpoch,
        'lockMs': const Duration(minutes: 30).inMilliseconds,
      }),
    );
    final auth = await notifier();

    expect(await auth.authenticateBiometrically(), isFalse);
    expect(auth.state.errorMessage, 'Too many failed attempts. Try again later.');
    expect(auth.state.status, AuthStatus.unauthenticated);
  });

  test('net worth reveal ends with the session (#104)', () async {
    await addProfile();
    final auth = await notifier();
    auth.revealNetWorth();
    expect(auth.state.netWorthRevealed, isFalse);

    await auth.verifyPin('1234');
    auth.revealNetWorth();
    expect(auth.state.netWorthRevealed, isTrue);
    auth.logout();
    await auth.verifyPin('1234');
    expect(auth.state.netWorthRevealed, isFalse);
  });

  test('trivial PINs are weak, ordinary ones are not (#45)', () {
    for (final pin in ['0000', '1234', '4321', '1212', '-123', '12a4', '123']) {
      expect(AuthNotifier.isWeakPin(pin), isTrue, reason: pin);
    }
    for (final pin in ['5827', '1002', '9041']) {
      expect(AuthNotifier.isWeakPin(pin), isFalse, reason: pin);
    }
  });

  Future<void> pumpPage(WidgetTester tester, Widget page) async {
    tester.view.physicalSize = const Size(1200, 2600);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(child: MaterialApp(home: page)));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
    await tester.pump();
  }

  testWidgets('the locked profile picker offers no way to add a profile (#1)', (tester) async {
    await tester.runAsync(() async {
      await addProfile();
      await addProfile();
    });
    await pumpPage(tester, const LoginPage());

    expect(find.text('Who is using Money Manager?'), findsOneWidget);
    expect(find.text('Add Profile'), findsNothing);
    expect(find.text('All profiles open the same accounts and transactions.'), findsOneWidget); // #13
  });

  testWidgets('the PIN show/hide button has a label and its label follows the state (#114)', (tester) async {
    await tester.runAsync(addProfile);
    await pumpPage(tester, const LoginPage());

    expect(find.byTooltip('Show PIN'), findsOneWidget);
    await tester.tap(find.byTooltip('Show PIN'));
    await tester.pump();
    expect(find.byTooltip('Hide PIN'), findsOneWidget);
  });

  testWidgets('PIN setup shows why a trivial PIN is refused (#45)', (tester) async {
    await pumpPage(tester, const PinSetupPage());

    final fields = find.byType(TextFormField);
    await tester.enterText(fields.at(0), 'Test');
    await tester.enterText(fields.at(1), '1234');
    await tester.enterText(fields.at(2), '1234');
    await tester.ensureVisible(find.text('Create Profile'));
    await tester.tap(find.text('Create Profile'));
    await tester.pump();

    expect(find.text('Too easy to guess. Avoid repeats and sequences.'), findsOneWidget);
  });
}
