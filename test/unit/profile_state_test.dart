import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/core/utils/currency_formatter.dart';
import 'package:money_manager/core/utils/once_per_profile.dart';
import 'package:money_manager/models/user_profile.dart';
import 'package:money_manager/providers/auth_provider.dart';

/// Audit v2 No. 104: currency and report catch-up follow the profile, not the process.
class _Auth extends AuthNotifier {
  _Auth() : super();

  @override
  Future<void> checkProfile() async {}

  void show(UserProfile? profile) => state = AuthState(
        status: AuthStatus.authenticated,
        profile: profile,
        profiles: [if (profile != null) profile],
      );
}

UserProfile _profile(int id, String currency) => UserProfile(
      id: id, name: 'P$id', preferredCurrency: currency, pinHash: 'x',
      biometricEnabled: false, themePreference: 'dark',
      reminderEnabled: false, reminderTime: '20:00',
    );

void main() {
  test('the display currency follows the signed-in profile without a rebuild (#104)', () {
    final auth = _Auth();
    final container = ProviderContainer(overrides: [authProvider.overrideWith((ref) => auth)]);
    addTearDown(container.dispose);
    container.listen(ledgerCurrencyProvider, (_, __) {});

    expect(container.read(ledgerCurrencyProvider), 'USD', reason: 'nothing signed in yet');

    auth.show(_profile(1, 'INR'));
    expect(container.read(ledgerCurrencyProvider), 'INR');
    expect(CurrencyFormatter.displayCurrency, 'INR');

    auth.show(_profile(2, 'EUR'));
    expect(container.read(ledgerCurrencyProvider), 'EUR');
    expect(CurrencyFormatter.displayCurrency, 'EUR');
  });

  test('each profile gets its own start-up job, and a failed one may run again (#104)', () {
    final once = OncePerProfile();
    expect(once.begin(1), isTrue);
    expect(once.begin(1), isFalse);
    expect(once.begin(2), isTrue, reason: 'a second profile is not skipped');
    once.retry(1);
    expect(once.begin(1), isTrue);
  });
}
