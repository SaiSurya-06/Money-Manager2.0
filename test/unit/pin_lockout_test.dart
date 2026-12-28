import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/core/database/daos/user_profile_dao.dart';
import 'package:money_manager/core/database/database.dart';
import 'package:money_manager/models/user_profile.dart';
import 'package:money_manager/providers/auth_provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Audit v2 No. 14, 16, 48, 50. The PIN for every profile here is 1234.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(sqfliteFfiInit);
  late Database db;

  setUp(() async {
    db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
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

  Future<int> addProfile({bool biometric = false, String currency = 'INR'}) =>
      UserProfileDao().insertProfile(
        UserProfile(
          name: 'Test', preferredCurrency: currency,
          pinHash: sha256.convert(utf8.encode('1234')).toString(),
          biometricEnabled: biometric, themePreference: 'dark',
          reminderEnabled: false, reminderTime: '20:00',
        ),
        saveCredentials: (_) async {},
      );

  Future<AuthNotifier> open(DateTime Function() clock,
      {Future<bool> Function()? biometric}) async {
    final auth = AuthNotifier(clock: clock, biometricPrompt: biometric);
    addTearDown(auth.dispose);
    await auth.checkProfile();
    return auth;
  }

  Future<void> failFive(AuthNotifier auth) async {
    for (var i = 0; i < 5; i++) {
      expect(await auth.verifyPin('0000'), isFalse);
    }
  }

  test('the delay grows with every round of five wrong PINs and is capped', () {
    expect(AuthNotifier.lockoutFor(4), Duration.zero);
    expect(AuthNotifier.lockoutFor(5), const Duration(minutes: 30));
    expect(AuthNotifier.lockoutFor(6), Duration.zero);
    expect(AuthNotifier.lockoutFor(10), const Duration(hours: 1));
    expect(AuthNotifier.lockoutFor(15), const Duration(hours: 2));
    expect(AuthNotifier.lockoutFor(500), const Duration(hours: 24));
  });

  test('moving the clock forward does not end a lock made in this session (#16)', () async {
    await addProfile();
    var now = DateTime(2026, 1, 1, 12);
    final auth = await open(() => now);

    await failFive(auth);
    expect(auth.state.lockedUntil, now.add(const Duration(minutes: 30)));

    now = now.add(const Duration(hours: 3));
    expect(await auth.verifyPin('1234'), isFalse, reason: 'the right PIN is refused while locked');
    expect(auth.state.status, AuthStatus.unauthenticated);
    expect(auth.state.lockedUntil, isNotNull);
  });

  test('the failure count outlives the lock, so the next round waits longer (#16)', () async {
    await addProfile();
    var now = DateTime(2026, 1, 1, 12);
    await failFive(await open(() => now));

    now = now.add(const Duration(minutes: 31));
    final restarted = await open(() => now);
    expect(restarted.state.wrongAttempts, 5);
    expect(restarted.state.lockedUntil, isNull, reason: 'the first lock has run out');

    await failFive(restarted);
    expect(restarted.state.lockedUntil, now.add(const Duration(hours: 1)));
  });

  test('wrong PINs on one profile lock every profile on the device (#16)', () async {
    await addProfile();
    await addProfile();
    final now = DateTime(2026, 1, 1, 12);
    final auth = await open(() => now);
    expect(auth.state.profile, isNull);

    auth.selectProfile(auth.state.profiles.first);
    await failFive(auth);
    auth.selectProfile(auth.state.profiles.last);
    expect(auth.state.lockedUntil, isNotNull, reason: 'switching profile does not reset the lock');

    expect(await auth.verifyPin('1234'), isFalse);
    expect(auth.state.status, AuthStatus.unauthenticated);
  });

  test('a biometric unlock clears earlier wrong PINs (#16)', () async {
    await addProfile(biometric: true);
    final now = DateTime(2026, 1, 1, 12);
    final auth = await open(() => now, biometric: () async => true);
    for (var i = 0; i < 3; i++) {
      expect(await auth.verifyPin('0000'), isFalse);
    }
    expect(auth.state.wrongAttempts, 3);

    expect(await auth.authenticateBiometrically(), isTrue);
    expect(auth.state.wrongAttempts, 0);

    final restarted = await open(() => now);
    expect(restarted.state.wrongAttempts, 0, reason: 'the stored count is gone too');
  });

  test('leaving the set-up screen for an extra profile locks like any screen (#14)', () async {
    await addProfile();
    final auth = await open(DateTime.now);
    expect(await auth.verifyPin('1234'), isTrue);
    expect(await auth.startCreateProfile('1234'), isTrue);
    expect(auth.state.status, AuthStatus.pinSetupRequired);

    final start = DateTime(2026, 1, 1, 12);
    auth.appBackgrounded(now: start);
    auth.appResumed(now: start.add(AuthNotifier.lockAfter - const Duration(seconds: 1)));
    expect(auth.state.status, AuthStatus.pinSetupRequired, reason: 'a quick switch does not lock');

    auth.appBackgrounded(now: start);
    auth.appResumed(now: start.add(AuthNotifier.lockAfter));
    expect(auth.state.status, AuthStatus.unauthenticated);
  });

  test('first-run set-up on an empty device is not locked away (#14)', () async {
    final auth = await open(DateTime.now);
    expect(auth.state.status, AuthStatus.pinSetupRequired);

    final start = DateTime(2026, 1, 1, 12);
    auth.appBackgrounded(now: start);
    auth.appResumed(now: start.add(const Duration(hours: 2)));
    expect(auth.state.status, AuthStatus.pinSetupRequired);
  });

  test('profiles share one ledger currency (#48)', () async {
    await addProfile(currency: 'INR');
    await addProfile(currency: 'USD');
    final auth = await open(DateTime.now);

    expect(auth.state.profiles.map((p) => p.preferredCurrency), ['INR', 'INR']);
    expect((await UserProfileDao().getAllProfiles()).map((p) => p.preferredCurrency), ['INR', 'INR']);

    final second = auth.state.profiles.last;
    expect(await auth.updateProfile(second.copyWith(preferredCurrency: 'EUR')), isTrue);
    expect((await UserProfileDao().getAllProfiles()).map((p) => p.preferredCurrency), ['EUR', 'EUR']);
    expect(auth.state.profiles.map((p) => p.preferredCurrency), ['EUR', 'EUR']);
  });

  test('an extra profile takes the ledger currency whatever the form says (#48)', () async {
    await addProfile(currency: 'INR');
    final auth = await open(DateTime.now);
    expect(await auth.verifyPin('1234'), isTrue);
    expect(await auth.startCreateProfile('1234'), isTrue);

    expect(await auth.setupPin('Second', 'USD', '5827'), isTrue);

    expect(auth.state.profile!.preferredCurrency, 'INR');
    expect((await UserProfileDao().getAllProfiles()).map((p) => p.preferredCurrency), ['INR', 'INR']);
  });

  test('updateProfile reports whether the change was stored (#50)', () async {
    final id = await addProfile();
    final auth = await open(DateTime.now);
    final profile = auth.state.profile!;

    expect(await auth.updateProfile(profile.copyWith(name: 'Renamed')), isTrue);
    expect(auth.state.profile!.name, 'Renamed');

    await db.execute('''
      CREATE TRIGGER reject_update BEFORE UPDATE ON user_profile
      BEGIN SELECT RAISE(ABORT, 'simulated write failure'); END
    ''');
    expect(await auth.updateProfile(profile.copyWith(name: 'Again')), isFalse);
    expect(auth.state.errorMessage, 'Could not save your changes.');
    expect(auth.state.profile!.name, 'Renamed');
    expect((await UserProfileDao().getProfileById(id))!.name, 'Renamed');
    await db.execute('DROP TRIGGER reject_update');

    expect(await auth.updateProfile(profile.copyWith(id: 999)), isFalse, reason: 'no such profile');
  });
}
