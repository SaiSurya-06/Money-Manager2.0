import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:pointycastle/digests/sha256.dart';
import 'package:pointycastle/key_derivators/api.dart';
import 'package:pointycastle/key_derivators/pbkdf2.dart';
import 'package:pointycastle/macs/hmac.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:local_auth/local_auth.dart';
import '../core/database/daos/user_profile_dao.dart';
import '../core/database/database.dart';
import '../models/user_profile.dart';
import '../core/notifications/notification_service.dart';
import '../core/constants/app_constants.dart';
import '../core/utils/app_logger.dart';
import '../core/utils/currency_formatter.dart';

const _pinHashPrefix = 'pbkdf2-sha256-v1:';

String _derivePinHash((String, String) input) {
  // The format version fixes these parameters for already enrolled PINs.
  final derivator = PBKDF2KeyDerivator(HMac(SHA256Digest(), 64))
    ..init(Pbkdf2Parameters(base64Url.decode(input.$2), 100000, 32));
  return '$_pinHashPrefix${base64Url.encode(derivator.process(Uint8List.fromList(utf8.encode(input.$1))))}';
}

bool _matchesHash(String actual, String expected) {
  if (actual.length != expected.length) return false;
  var difference = 0;
  for (var i = 0; i < actual.length; i++) {
    difference |= actual.codeUnitAt(i) ^ expected.codeUnitAt(i);
  }
  return difference == 0;
}

enum AuthStatus {
  undetermined,
  pinSetupRequired,
  unauthenticated,
  authenticated,
}

class AuthState {
  final AuthStatus status;
  final UserProfile? profile;
  final List<UserProfile> profiles;
  final String? errorMessage;
  final bool isBiometricAvailable;
  final int wrongAttempts;
  final DateTime? lockedUntil;
  final bool netWorthRevealed;

  AuthState({
    required this.status,
    this.profile,
    this.profiles = const [],
    this.errorMessage,
    this.isBiometricAvailable = false,
    this.wrongAttempts = 0,
    this.lockedUntil,
    this.netWorthRevealed = false,
  });

  AuthState copyWith({
    AuthStatus? status,
    UserProfile? profile,
    List<UserProfile>? profiles,
    String? errorMessage,
    bool? isBiometricAvailable,
    int? wrongAttempts,
    DateTime? lockedUntil,
    bool? netWorthRevealed,
    bool clearLockedUntil = false,
    bool clearProfile = false,
    bool clearErrorMessage = false,
  }) {
    return AuthState(
      status: status ?? this.status,
      profile: clearProfile ? null : (profile ?? this.profile),
      profiles: profiles ?? this.profiles,
      errorMessage: clearErrorMessage ? null : (errorMessage ?? this.errorMessage),
      isBiometricAvailable: isBiometricAvailable ?? this.isBiometricAvailable,
      wrongAttempts: wrongAttempts ?? this.wrongAttempts,
      lockedUntil: clearLockedUntil ? null : (lockedUntil ?? this.lockedUntil),
      netWorthRevealed: netWorthRevealed ?? this.netWorthRevealed,
    );
  }
}

class AuthNotifier extends StateNotifier<AuthState> {
  final UserProfileDao _profileDao = UserProfileDao();
  final LocalAuthentication _localAuth = LocalAuthentication();
  final FlutterSecureStorage _secureStorage = const FlutterSecureStorage();

  Future<void>? _profileCheck;
  bool _verifyingPin = false;
  bool _settingUpPin = false;
  DateTime? _backgroundedAt;

  final DateTime Function() _wallClock;
  final Future<bool> Function()? _biometricPrompt;
  // The stopwatch keeps running if the user moves the clock, so a lock made in
  // this session cannot be shortened that way.
  final Stopwatch _monotonic = Stopwatch()..start();
  Duration? _lockEndsAt;
  int? _lockUntilMs;

  static const _lockoutKey = 'user_pin_lockout';

  /// Five wrong PINs start a lock. The failure count is kept on the device until a
  /// correct PIN or biometric unlock, so each further round locks for longer.
  static Duration lockoutFor(int failures) {
    if (failures < 5 || failures % 5 != 0) return Duration.zero;
    final minutes = 30 * (1 << (failures ~/ 5 - 1).clamp(0, 6).toInt());
    return Duration(minutes: minutes > 1440 ? 1440 : minutes);
  }

  static String describeDuration(Duration d) => d.inHours >= 1 && d.inMinutes % 60 == 0
      ? '${d.inHours} hour${d.inHours == 1 ? '' : 's'}'
      : '${d.inMinutes} minutes';

  /// Grace period so file pickers, share sheets and quick app switches do not lock.
  static const lockAfter = Duration(seconds: 60);

  static const pickerLockAfter = Duration(minutes: 5);
  int _openPickers = 0;

  /// Keeps the session longer while a system file picker is in front.
  Future<T> whilePickerOpen<T>(Future<T> Function() work) async {
    _openPickers++;
    try {
      return await work();
    } finally {
      _openPickers--;
    }
  }

  /// Rejects non-digit, repeated, sequential and paired PINs at setup only.
  static bool isWeakPin(String pin) {
    if (!RegExp(r'^\d{4}$').hasMatch(pin)) return true;
    final d = pin.codeUnits;
    final steps = {d[1] - d[0], d[2] - d[1], d[3] - d[2]};
    if (steps.length == 1 && steps.first.abs() <= 1) return true;
    return pin.substring(0, 2) == pin.substring(2);
  }

  /// [clock] and [biometricPrompt] exist so tests can drive time and the system prompt.
  AuthNotifier({DateTime Function()? clock, Future<bool> Function()? biometricPrompt})
      : _wallClock = clock ?? DateTime.now,
        _biometricPrompt = biometricPrompt,
        super(AuthState(status: AuthStatus.undetermined)) {
    checkProfile();
  }

  Future<void> _scheduleReminderIfEnabled(UserProfile? profile) async {
    if (profile != null && profile.reminderEnabled) {
      try {
        final timeParts = profile.reminderTime.split(':');
        if (timeParts.length == 2) {
          final hour = int.parse(timeParts[0]);
          final minute = int.parse(timeParts[1]);
          await NotificationService.instance.initialize();
          await NotificationService.instance.requestPermissionOnce();
          await NotificationService.instance.scheduleDailyReminder(hour, minute);
        }
      } catch (e) {
        AppLogger.w('Failed to schedule daily reminder', error: e, tag: 'AuthProvider');
      }
    } else {
      try {
        await NotificationService.instance.initialize();
        await NotificationService.instance.cancelDailyReminder();
      } catch (e) {
        AppLogger.w('Failed to cancel daily reminder', error: e, tag: 'AuthProvider');
      }
    }
  }

  Future<void> checkProfile() =>
      _profileCheck ??= _loadProfiles().whenComplete(() {
        _profileCheck = null;
      });

  Future<void> _loadProfiles() async {
    try {
      final profileLoad = _profileDao.getAllProfiles();
      final biometricsCheck = _checkBiometricsAvailability();
      var profiles = await profileLoad;
      final isBioAvailable = await biometricsCheck;
      if (!mounted) return;
      
      if (profiles.isEmpty) {
        state = AuthState(
          status: AuthStatus.pinSetupRequired,
          profiles: [],
          isBiometricAvailable: isBioAvailable,
        );
      } else {
        profiles = await _withLedgerCurrency(profiles);
        if (!mounted) return;
        final selectedId = state.profile?.id;
        final selected = profiles.where((profile) => profile.id == selectedId);
        final activeProfile =
            selected.isNotEmpty ? selected.first : (profiles.length == 1 ? profiles.first : null);
        var throttle = (attempts: 0, until: null as DateTime?);
        try {
          throttle = await _readThrottle();
        } catch (e) {
          AppLogger.w('Could not load PIN lockout state', error: e, tag: 'AuthProvider');
        }
        state = AuthState(
          status: AuthStatus.unauthenticated,
          profile: activeProfile,
          wrongAttempts: throttle.attempts,
          lockedUntil: throttle.until,
          profiles: profiles,
          isBiometricAvailable: isBioAvailable,
        );
        if (activeProfile != null) {
          unawaited(_scheduleReminderIfEnabled(activeProfile));
        }
      }
    } catch (e, stack) {
      AppLogger.e('Database error checking profile', error: e, stackTrace: stack, tag: 'AuthProvider');
      if (mounted) {
        state = state.copyWith(
            errorMessage: e is NewerDatabaseException
                ? 'Your data was saved by a newer version of Money Manager. Install the latest version.'
                : 'Could not load your profile.');
      }
    }
  }

  Future<bool> _checkBiometricsAvailability() async {
    try {
      final bool canAuthenticateWithBiometrics = await _localAuth.canCheckBiometrics;
      final bool canAuthenticate = canAuthenticateWithBiometrics || await _localAuth.isDeviceSupported();
      return canAuthenticate;
    } catch (e) {
      AppLogger.w('Biometrics check error', error: e, tag: 'AuthProvider');
      return false;
    }
  }

  /// Every profile opens the same ledger, so they share one currency (audit v2 No. 48).
  /// Older installs may hold different ones; the first profile's choice becomes the ledger's.
  Future<List<UserProfile>> _withLedgerCurrency(List<UserProfile> profiles) async {
    final currency = profiles.first.preferredCurrency;
    if (profiles.every((profile) => profile.preferredCurrency == currency)) return profiles;
    try {
      await _profileDao.setLedgerCurrency(currency);
    } catch (e) {
      AppLogger.w('Could not unify the ledger currency', error: e, tag: 'AuthProvider');
    }
    return [for (final profile in profiles) profile.copyWith(preferredCurrency: currency)];
  }

  // The lockout belongs to the device, so choosing another profile does not reset it.
  void selectProfile(UserProfile profile) {
    state = state.copyWith(
      profile: profile,
      status: AuthStatus.unauthenticated,
      netWorthRevealed: false,
    );
    _scheduleReminderIfEnabled(profile);
  }

  void showSelector() {
    state = state.copyWith(
      profile: null,
      clearProfile: true,
      status: AuthStatus.unauthenticated,
      netWorthRevealed: false,
    );
  }

  /// Adding a PIN needs an open session and the current PIN again.
  Future<bool> startCreateProfile(String currentPin) async {
    if (state.status != AuthStatus.authenticated) return false;
    if (!await verifyPin(currentPin, authenticateSession: false)) return false;
    state = state.copyWith(
      status: AuthStatus.pinSetupRequired,
      clearProfile: true,
      netWorthRevealed: false,
    );
    return true;
  }

  void revealNetWorth() {
    if (state.status == AuthStatus.authenticated) {
      state = state.copyWith(netWorthRevealed: true);
    }
  }

  void appBackgrounded({DateTime? now}) => _backgroundedAt ??= now ?? DateTime.now();

  void appResumed({DateTime? now}) {
    final since = _backgroundedAt;
    _backgroundedAt = null;
    // The set-up screen for an extra profile is as private as any other screen.
    final addingProfile = state.status == AuthStatus.pinSetupRequired && state.profiles.isNotEmpty;
    if (since == null || (state.status != AuthStatus.authenticated && !addingProfile)) return;
    final away = (now ?? DateTime.now()).difference(since);
    // A negative gap means the clock moved back, so lock.
    final limit = _openPickers > 0 ? pickerLockAfter : lockAfter;
    if (away.isNegative || away >= limit) logout();
  }

  String _generateSalt() {
    final rnd = Random.secure();
    final bytes = List<int>.generate(16, (_) => rnd.nextInt(256));
    return base64Url.encode(bytes);
  }

  Future<bool> setupPin(String name, String currency, String pin) async {
    if (_settingUpPin || state.status != AuthStatus.pinSetupRequired) return false;
    if (isWeakPin(pin)) {
      state = state.copyWith(errorMessage: 'Choose a less predictable 4-digit PIN.');
      return false;
    }
    _settingUpPin = true;
    try {
      final salt = _generateSalt();
      final pinHash = await compute(_derivePinHash, (pin, salt));
      
      final profile = UserProfile(
        name: name,
        // One ledger, one currency: extra profiles take the ledger's.
        preferredCurrency: state.profiles.isEmpty ? currency : state.profiles.first.preferredCurrency,
        pinHash: pinHash,
        biometricEnabled: false,
        themePreference: AppConstants.defaultTheme,
        reminderEnabled: true,
        reminderTime: AppConstants.defaultReminderTime,
      );

      final id = await _profileDao.insertProfile(
        profile,
        saveCredentials: (id) async {
          await _secureStorage.write(key: _currentSaltKey(id, pinHash), value: salt);
        },
      );
      final createdProfile = profile.copyWith(id: id);

      final profiles = await _profileDao.getAllProfiles();
      if (!mounted) return false;
      state = state.copyWith(
        profile: createdProfile,
        profiles: profiles,
        status: AuthStatus.authenticated,
        netWorthRevealed: false,
        wrongAttempts: 0,
        clearLockedUntil: true,
        clearErrorMessage: true,
      );
      await _scheduleReminderIfEnabled(createdProfile);
      return true;
    } catch (e, stack) {
      AppLogger.e('Failed to save PIN during setup', error: e, stackTrace: stack, tag: 'AuthProvider');
      if (mounted) state = state.copyWith(errorMessage: 'Failed to save PIN.');
      return false;
    } finally {
      _settingUpPin = false;
    }
  }

  String _currentSaltKey(int id, String verifier) => '${AppConstants.securePinSaltKey}_${id}_$verifier';

  Future<({int attempts, DateTime? until})> _readThrottle() async {
    final value = await _secureStorage.read(key: _lockoutKey);
    if (value == null) return (attempts: 0, until: null);
    final data = jsonDecode(value) as Map<String, dynamic>;
    final failures = data['failures'] as int;
    final untilMs = data['until'] as int?;
    if (untilMs == null) return (attempts: failures, until: null);
    final lockMs = data['lockMs'] as int? ?? 0;
    var remaining = DateTime.fromMillisecondsSinceEpoch(untilMs).difference(_wallClock());
    if (_lockUntilMs == untilMs && _lockEndsAt != null) {
      // Locked during this session: the clock on the wall cannot shorten it.
      remaining = _lockEndsAt! - _monotonic.elapsed;
    } else if (lockMs > 0 && remaining.inMilliseconds > lockMs) {
      remaining = Duration(milliseconds: lockMs); // the clock was moved back
    }
    if (remaining <= Duration.zero) return (attempts: failures, until: null);
    return (attempts: failures, until: _wallClock().add(remaining));
  }

  Future<bool> verifyPin(String pin, {bool authenticateSession = true}) async {
    final profile = state.profile;
    final id = profile?.id;
    if (profile == null || id == null || _verifyingPin) return false;
    final startedStatus = state.status;
    if (!authenticateSession && startedStatus != AuthStatus.authenticated) return false;

    bool isCurrent() => mounted &&
        state.status == startedStatus &&
        state.profile?.id == id &&
        state.profile?.pinHash == profile.pinHash;

    _verifyingPin = true;
    try {
      final throttle = await _readThrottle();
      if (!isCurrent()) return false;
      if (throttle.until != null) {
        final remaining = throttle.until!.difference(_wallClock());
        state = state.copyWith(
          wrongAttempts: throttle.attempts,
          lockedUntil: throttle.until,
          errorMessage: 'App locked. Try again in ${remaining.inMinutes} minutes ${remaining.inSeconds % 60} seconds.',
        );
        return false;
      }

      final saved = await _profileDao.getProfileById(id);
      if (saved == null || !isCurrent()) return false;
      final legacy = !saved.pinHash.startsWith(_pinHashPrefix);
      final salt = await _secureStorage.read(
        key: legacy ? '${AppConstants.securePinSaltKey}_$id' : _currentSaltKey(id, saved.pinHash),
      );
      if (!legacy && (salt == null || salt.isEmpty)) {
        throw StateError('Device PIN credentials unavailable.');
      }
      final matches = legacy
          ? _matchesHash(sha256.convert(utf8.encode(pin)).toString(), saved.pinHash) ||
              (salt != null &&
                  _matchesHash(sha256.convert(utf8.encode(pin + salt)).toString(), saved.pinHash))
          : _matchesHash(await compute(_derivePinHash, (pin, salt!)), saved.pinHash);
      if (!isCurrent()) return false;

      if (!matches) {
        final attempts = throttle.attempts + 1;
        final delay = lockoutFor(attempts);
        final until = delay > Duration.zero ? _wallClock().add(delay) : null;
        await _secureStorage.write(
          key: _lockoutKey,
          value: jsonEncode({
            'failures': attempts,
            'until': until?.millisecondsSinceEpoch,
            'lockMs': delay.inMilliseconds,
          }),
        );
        if (until != null) {
          _lockEndsAt = _monotonic.elapsed + delay;
          _lockUntilMs = until.millisecondsSinceEpoch;
        }
        if (!isCurrent()) return false;
        state = state.copyWith(
          wrongAttempts: attempts,
          lockedUntil: until,
          clearLockedUntil: until == null,
          errorMessage: until == null
              ? 'Incorrect PIN. Please try again. (${5 - attempts % 5} attempts remaining)'
              : 'Too many failed attempts. App locked for ${describeDuration(delay)}.',
        );
        if (until != null) await NotificationService.instance.showLockoutAlert();
        return false;
      }

      await _secureStorage.delete(key: _lockoutKey);
      _lockEndsAt = null;
      _lockUntilMs = null;
      var verifier = saved.pinHash;
      if (legacy && isCurrent()) {
        try {
          final newSalt = _generateSalt();
          final hash = await compute(_derivePinHash, (pin, newSalt));
          if (!isCurrent()) return false;
          // The original verifier and salt remain usable if this upgrade fails.
          await _secureStorage.write(key: _currentSaltKey(id, hash), value: newSalt);
          final changed = await _profileDao.replacePinHash(id, saved.pinHash, hash);
          if (changed == 0) return false;
          verifier = hash;
        } catch (e) {
          AppLogger.w('PIN upgrade will retry on a later successful verification', error: e, tag: 'AuthProvider');
        }
      }
      if (!isCurrent()) return false;
      final current = state;
      final selected = current.profile!.copyWith(pinHash: verifier);
      state = current.copyWith(
        status: authenticateSession ? AuthStatus.authenticated : current.status,
        profile: selected,
        profiles: current.profiles.map((entry) => entry.id == id ? selected : entry).toList(),
        wrongAttempts: 0,
        clearLockedUntil: true,
        clearErrorMessage: true,
      );
      if (authenticateSession) await _scheduleReminderIfEnabled(selected);
      return true;
    } catch (e) {
      AppLogger.w('PIN verification unavailable', error: e, tag: 'AuthProvider');
      if (isCurrent()) {
        state = state.copyWith(errorMessage: 'Could not verify your PIN. Please try again.');
      }
      return false;
    } finally {
      _verifyingPin = false;
    }
  }

  Future<bool> authenticateBiometrically() async {
    final profile = state.profile;
    if (profile == null || !profile.biometricEnabled) return false;

    try {
      final throttle = await _readThrottle();
      if (throttle.until != null) {
        state = state.copyWith(
          wrongAttempts: throttle.attempts,
          lockedUntil: throttle.until,
          errorMessage: 'Too many failed attempts. Try again later.',
        );
        return false;
      }

      final authenticated = await (_biometricPrompt?.call() ??
          _localAuth.authenticate(
            localizedReason: 'Authenticate to access your Money Manager',
            options: const AuthenticationOptions(
              stickyAuth: true,
              biometricOnly: true,
            ),
          ));

      if (authenticated) {
        // A device unlock proves the owner is here, so earlier wrong PINs no longer count.
        await _secureStorage.delete(key: _lockoutKey);
        _lockEndsAt = null;
        _lockUntilMs = null;
        state = state.copyWith(
          status: AuthStatus.authenticated,
          wrongAttempts: 0,
          clearLockedUntil: true,
          clearErrorMessage: true,
        );
        await _scheduleReminderIfEnabled(profile);
        return true;
      }
      return false;
    } catch (e, stack) {
      AppLogger.e('Biometric authentication failed', error: e, stackTrace: stack, tag: 'AuthProvider');
      state = state.copyWith(errorMessage: 'Biometric authentication failed. Use your PIN.');
      return false;
    }
  }

  /// True only when the change was stored. Callers show the outcome (audit v2 No. 50).
  Future<bool> updateProfile(UserProfile updatedProfile) async {
    try {
      final id = updatedProfile.id!;
      final before = await _profileDao.getProfileById(id);
      if (before == null || await _profileDao.updateProfile(updatedProfile) == 0) {
        throw StateError('profile $id was not updated');
      }
      // The currency belongs to the ledger, so every profile follows the change.
      if (before.preferredCurrency != updatedProfile.preferredCurrency) {
        await _profileDao.setLedgerCurrency(updatedProfile.preferredCurrency);
      }
      final saved = await _profileDao.getProfileById(id);
      if (saved == null) throw StateError('profile $id is missing');
      if (!mounted) return true;
      final profiles = await _profileDao.getAllProfiles();
      if (!mounted) return true;
      state = state.copyWith(
        profile: state.profile?.id == saved.id ? saved : null,
        profiles: [for (final entry in profiles) entry.id == saved.id ? saved : entry],
        clearErrorMessage: true,
      );
      if (state.profile?.id == saved.id) await _scheduleReminderIfEnabled(saved);
      return true;
    } catch (e, stack) {
      AppLogger.e('Failed to update profile (${e.runtimeType})', stackTrace: stack, tag: 'AuthProvider');
      if (mounted) state = state.copyWith(errorMessage: 'Could not save your changes.');
      return false;
    }
  }

  void logout() {
    // Only a device with no profiles may reach PIN setup from here.
    state = state.copyWith(
      status: state.profiles.isEmpty && state.profile == null
          ? AuthStatus.pinSetupRequired
          : AuthStatus.unauthenticated,
      netWorthRevealed: false,
    );
  }
}

final authProvider = StateNotifierProvider<AuthNotifier, AuthState>((ref) {
  return AuthNotifier();
});

/// The ledger's currency, shared by every profile. The static formatter mirrors it
/// for code that has no `ref`, and is updated here rather than during a build.
final ledgerCurrencyProvider = Provider<String>((ref) {
  final currency = ref.watch(authProvider.select(
          (s) => s.profile?.preferredCurrency ?? s.profiles.firstOrNull?.preferredCurrency)) ??
      AppConstants.defaultCurrency;
  CurrencyFormatter.displayCurrency = currency;
  return currency;
});
