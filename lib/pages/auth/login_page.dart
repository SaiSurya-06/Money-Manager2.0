import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../providers/auth_provider.dart';
import '../../widgets/common/glassmorphism_card.dart';
import '../../widgets/common/icon_tile.dart';
import '../../widgets/common/page_hero.dart';
import '../../widgets/common/toast_notification.dart';
import '../../theme/app_theme.dart';

class LoginPage extends ConsumerStatefulWidget {
  const LoginPage({super.key});

  @override
  ConsumerState<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends ConsumerState<LoginPage> {
  String _pin = '';
  final int _pinLength = 4;
  Timer? _lockoutTimer;
  bool _obscurePin = true;

  @override
  void initState() {
    super.initState();
    // Auto-trigger biometric login after frame is rendered if enabled
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _triggerBiometrics();
    });
  }

  @override
  void dispose() {
    _lockoutTimer?.cancel();
    super.dispose();
  }

  Future<void> _triggerBiometrics() async {
    final authState = ref.read(authProvider);
    if (authState.profile != null && authState.profile!.biometricEnabled) {
      final success = await ref.read(authProvider.notifier).authenticateBiometrically();
      if (success && mounted) {
        ToastNotification.show(context, 'Authenticated successfully!');
      }
    }
  }

  bool _verifyingPin = false;

  void _onKeypadTap(String key) {
    if (_verifyingPin || _pin.length >= _pinLength) return;

    setState(() {
      _pin += key;
    });

    if (_pin.length == _pinLength) {
      _verifyPin();
    }
  }

  void _onBackspace() {
    if (_verifyingPin || _pin.isEmpty) return;
    setState(() {
      _pin = _pin.substring(0, _pin.length - 1);
    });
  }

  Future<void> _verifyPin() async {
    _verifyingPin = true;
    final success = await ref.read(authProvider.notifier).verifyPin(_pin);
    if (!mounted) return;
    _verifyingPin = false;
    if (success) {
      ToastNotification.show(context, 'Welcome back!');
    } else {
      setState(() => _pin = '');
      final error = ref.read(authProvider).errorMessage ?? 'Incorrect PIN. Try again.';
      ToastNotification.show(context, error, isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final authState = ref.watch(authProvider);
    final profile = authState.profile;
    final text = Theme.of(context).textTheme;
    final palette = AppPalette.of(context);

    final isLockedOut = authState.lockedUntil != null &&
        DateTime.now().isBefore(authState.lockedUntil!);

    if (profile == null && authState.profiles.isNotEmpty) {
      return _screen(
        PageHero(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                'Who is using Money Manager?',
                textAlign: TextAlign.center,
                style: text.headlineMedium,
              ),
              const SizedBox(height: 8),
              Text(
                'All profiles open the same accounts and transactions.',
                textAlign: TextAlign.center,
                style: text.bodyMedium?.copyWith(color: palette.muted),
              ),
              const SizedBox(height: 32),
              Wrap(
                spacing: 24,
                runSpacing: 24,
                alignment: WrapAlignment.center,
                children: [
                  ...authState.profiles.map((p) {
                    return InkWell(
                      onTap: () => ref.read(authProvider.notifier).selectProfile(p),
                      borderRadius: BorderRadius.circular(16),
                      child: Container(
                        width: 100,
                        padding: const EdgeInsets.all(8),
                        child: Column(
                          children: [
                            GlassmorphismCard(
                              width: 72,
                              height: 72,
                              borderRadius: 36,
                              padding: EdgeInsets.zero,
                              child: Center(
                                child: Text(
                                  p.name.substring(0, 1).toUpperCase(),
                                  style: text.headlineMedium?.copyWith(color: palette.gold),
                                ),
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              p.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.center,
                              style: text.titleSmall,
                            ),
                          ],
                        ),
                      ),
                    );
                  }),
                ],
              ),
            ],
          ),
        ),
      );
    }

    if (isLockedOut) {
      _lockoutTimer ??= Timer.periodic(const Duration(seconds: 1), (timer) {
          if (mounted) {
            setState(() {});
          }
          if (authState.lockedUntil == null || DateTime.now().isAfter(authState.lockedUntil!)) {
            _lockoutTimer?.cancel();
            _lockoutTimer = null;
          }
        });

      final remaining = authState.lockedUntil!.difference(DateTime.now());
      final min = remaining.inMinutes.toString().padLeft(2, '0');
      final sec = (remaining.inSeconds % 60).toString().padLeft(2, '0');

      return _screen(
        PageHero(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconTile(Icons.security_outlined, color: palette.expense, size: 56),
              const SizedBox(height: 16),
              Text('Security Lockout', style: text.titleLarge),
              const SizedBox(height: 8),
              Text(
                'Too many failed login attempts. Money Manager has been locked for your security.',
                textAlign: TextAlign.center,
                style: text.bodyMedium?.copyWith(color: palette.muted),
              ),
              const SizedBox(height: 32),
              Text.rich(
                TextSpan(
                  text: 'Try again in:\n',
                  style: text.labelMedium,
                  children: [
                    TextSpan(text: '$min:$sec', style: text.displayMedium?.copyWith(color: palette.expense)),
                  ],
                ),
                textAlign: TextAlign.center,
              ),
              // The lockout belongs to this profile only; another profile has its own PIN.
              if (authState.profiles.length > 1) ...[
                const SizedBox(height: 24),
                TextButton(
                  onPressed: () => ref.read(authProvider.notifier).showSelector(),
                  child: const Text('Switch Profile'),
                ),
              ],
            ],
          ),
        ),
      );
    } else {
      if (_lockoutTimer != null) {
        _lockoutTimer?.cancel();
        _lockoutTimer = null;
      }
    }

    return GestureDetector(
      onTap: () => FocusScope.of(context).unfocus(),
      behavior: HitTestBehavior.translucent,
      child: _screen(
        // Without a Back button the bar keeps its height, so the greeting stays where it is.
        appBar: AppBar(
          flexibleSpace: const GlassBar(),
          automaticallyImplyLeading: false,
          leading: authState.profiles.isNotEmpty
              ? IconButton(
                  tooltip: 'Back',
                  icon: const Icon(Icons.arrow_back),
                  onPressed: () => ref.read(authProvider.notifier).showSelector(),
                )
              : null,
        ),
        Column(
          children: [
            Expanded(
              child: PageHero(
                child: Column(
                  children: [
                    const Spacer(),

                    // Welcome Header
                    Text('Welcome Back,', style: text.bodyLarge?.copyWith(color: palette.muted)),
                    const SizedBox(height: 4),
                    Text(
                      profile?.name ?? 'User',
                      textAlign: TextAlign.center,
                      style: text.displaySmall,
                    ),

                    const Spacer(),

                    // PIN Dots Indicator with Show/Hide Toggle
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const SizedBox(width: 48), // Spacing to balance the eye icon
                        ...List.generate(_pinLength, (index) {
                          final active = index < _pin.length;
                          return SizedBox.square(
                            dimension: 32,
                            child: Center(
                              child: !_obscurePin && active
                                  ? Text(_pin[index], style: text.titleLarge)
                                  : Container(
                                      width: 16,
                                      height: 16,
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        color: active ? AppColors.gold : palette.well,
                                        border: Border.all(color: active ? AppColors.gold : palette.muted),
                                      ),
                                    ),
                            ),
                          );
                        }),
                        IconButton(
                          tooltip: _obscurePin ? 'Show PIN' : 'Hide PIN',
                          icon: Icon(
                            _obscurePin ? Icons.visibility_outlined : Icons.visibility_off_outlined,
                            color: palette.muted,
                            size: 20,
                          ),
                          onPressed: () {
                            setState(() {
                              _obscurePin = !_obscurePin;
                            });
                          },
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),

            // Numeric Custom Keypad
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 40),
              child: Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      _buildKeypadButton('1'),
                      _buildKeypadButton('2'),
                      _buildKeypadButton('3'),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      _buildKeypadButton('4'),
                      _buildKeypadButton('5'),
                      _buildKeypadButton('6'),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      _buildKeypadButton('7'),
                      _buildKeypadButton('8'),
                      _buildKeypadButton('9'),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      // Biometrics Toggle Button
                      (profile != null && profile.biometricEnabled)
                          ? _buildIconButton(
                              Icons.fingerprint,
                              _triggerBiometrics,
                            )
                          : const SizedBox(width: 72, height: 72),
                      _buildKeypadButton('0'),
                      _buildIconButton(
                        Icons.backspace_outlined,
                        _onBackspace,
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 24),

            TextButton(
              onPressed: () => ref.read(authProvider.notifier).showSelector(),
              child: const Text('Switch Profile'),
            ),
            const SizedBox(height: 16),
          ],
        ),
      ),
    );
  }

  /// Every state of this page fills the screen, and scrolls only on a phone too small for it.
  Widget _screen(Widget child, {PreferredSizeWidget? appBar}) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: appBar,
      body: CustomScrollView(
        clipBehavior: Clip.none, // the hero is also painted behind the bar
        slivers: [
          SliverFillRemaining(hasScrollBody: false, child: SafeArea(top: false, child: child)),
        ],
      ),
    );
  }

  Widget _buildKeypadButton(String digit) {
    return GlassmorphismCard(
      width: 72,
      height: 72,
      borderRadius: 36,
      padding: EdgeInsets.zero,
      child: InkWell(
        onTap: () => _onKeypadTap(digit),
        child: Center(child: Text(digit, style: Theme.of(context).textTheme.headlineMedium)),
      ),
    );
  }

  /// A quiet key without glass, so the digits stay in front.
  Widget _buildIconButton(IconData iconData, VoidCallback onTap) {
    final palette = AppPalette.of(context);
    final isFingerprint = iconData == Icons.fingerprint;
    return SizedBox.square(
      dimension: 72,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: Center(
            child: Icon(
              iconData,
              semanticLabel: isFingerprint ? 'Fingerprint' : MaterialLocalizations.of(context).deleteButtonTooltip,
              size: isFingerprint ? 32 : 24,
              color: isFingerprint ? palette.gold : palette.muted,
            ),
          ),
        ),
      ),
    );
  }
}
