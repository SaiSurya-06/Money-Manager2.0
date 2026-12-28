import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/constants/app_constants.dart';
import '../../providers/auth_provider.dart';
import '../../widgets/common/page_hero.dart';
import '../../widgets/common/toast_notification.dart';
import '../../theme/app_theme.dart';

class PinSetupPage extends ConsumerStatefulWidget {
  const PinSetupPage({super.key});

  @override
  ConsumerState<PinSetupPage> createState() => _PinSetupPageState();
}

class _PinSetupPageState extends ConsumerState<PinSetupPage> {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _pinController = TextEditingController();
  final _confirmPinController = TextEditingController();
  String _selectedCurrency = 'USD';

  final List<String> _currencies = AppConstants.supportedCurrencies;
  bool _working = false;

  @override
  void dispose() {
    _nameController.dispose();
    _pinController.dispose();
    _confirmPinController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_working || !_formKey.currentState!.validate()) return;

    if (_pinController.text != _confirmPinController.text) {
      ToastNotification.show(context, 'PINs do not match!', isError: true);
      return;
    }

    // A second tap while the PIN is being prepared would be refused and look like a failure.
    setState(() => _working = true);
    final success = await ref.read(authProvider.notifier).setupPin(
          _nameController.text.trim(),
          _selectedCurrency,
          _pinController.text,
        );

    if (!mounted) return;
    setState(() => _working = false);
    if (success) {
      ToastNotification.show(context, 'Profile set up successfully!');
    } else {
      ToastNotification.show(
        context,
        ref.read(authProvider).errorMessage ?? 'Could not create the profile.',
        isError: true,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final muted = AppPalette.of(context).muted;
    final authState = ref.watch(authProvider);

    return Scaffold(
      backgroundColor: Colors.transparent,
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
      body: SingleChildScrollView(
        clipBehavior: Clip.none, // the hero and what scrolls up are seen through the bar
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              PageHero(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (authState.profiles.isEmpty) ...[
                      LinearProgressIndicator(value: 0.5, borderRadius: BorderRadius.circular(4)),
                      const SizedBox(height: 8),
                      Text('Step 1 of 2: Profile Settings', style: text.labelMedium),
                      const SizedBox(height: 24),
                    ],
                    Text('Welcome to\nMoney Manager', style: text.displaySmall),
                    const SizedBox(height: 8),
                    Text(
                      authState.profiles.isEmpty
                          ? 'Set up your secure offline profile to begin tracking your finances on-device.\n\n'
                              'New phone? After this step, connect Google Drive in Settings to bring your data back.'
                          : 'This adds another PIN. All profiles share the same accounts and transactions.',
                      style: text.bodyMedium?.copyWith(color: muted),
                    ),
                  ],
                ),
              ),
              SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                  child: Column(
                    children: [
                      // Name Input
                      TextFormField(
                        controller: _nameController,
                        autofocus: true,
                        keyboardType: TextInputType.name,
                        textCapitalization: TextCapitalization.words,
                        decoration: const InputDecoration(
                          labelText: 'Display Name',
                          floatingLabelBehavior: FloatingLabelBehavior.always,
                          hintText: 'Enter your name',
                          prefixIcon: Icon(Icons.person_outline),
                        ),
                        validator: (value) {
                          if (value == null || value.trim().isEmpty) {
                            return 'Please enter a name';
                          }
                          return null;
                        },
                      ),
                      const SizedBox(height: 24),

                      // Currency Dropdown
                      if (authState.profiles.isNotEmpty)
                        // One ledger, one currency: extra profiles use the ledger's.
                        InputDecorator(
                          decoration: const InputDecoration(
                            labelText: 'Preferred Currency',
                            prefixIcon: Icon(Icons.monetization_on_outlined),
                            enabled: false,
                            filled: false, // to be read, not filled in
                            disabledBorder: InputBorder.none,
                          ),
                          child: Text(
                            '${authState.profiles.first.preferredCurrency} (shared by all profiles)',
                            style: text.bodyLarge,
                          ),
                        )
                      else
                        DropdownButtonFormField<String>(
                          isExpanded: true,
                          value: _selectedCurrency,
                          style: text.dropdown,
                          decoration: const InputDecoration(
                            labelText: 'Preferred Currency',
                            prefixIcon: Icon(Icons.monetization_on_outlined),
                          ),
                          items: _currencies.map((currency) {
                            return DropdownMenuItem<String>(
                              value: currency,
                              child: Text(currency),
                            );
                          }).toList(),
                          onChanged: (val) {
                            if (val != null) {
                              setState(() {
                                _selectedCurrency = val;
                              });
                            }
                          },
                        ),
                      const SizedBox(height: 24),

                      // PIN Input
                      TextFormField(
                        controller: _pinController,
                        keyboardType: TextInputType.number,
                        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                        enableSuggestions: false,
                        obscureText: true,
                        maxLength: 4,
                        decoration: const InputDecoration(
                          labelText: 'Secure 4-Digit PIN',
                          floatingLabelBehavior: FloatingLabelBehavior.always,
                          hintText: 'Enter a 4-digit code',
                          prefixIcon: Icon(Icons.lock_outline),
                          counterText: '',
                        ),
                        validator: (value) {
                          if (value == null || value.length != 4 || int.tryParse(value) == null) {
                            return 'Please enter a valid 4-digit PIN';
                          }
                          if (AuthNotifier.isWeakPin(value)) {
                            return 'Too easy to guess. Avoid repeats and sequences.';
                          }
                          return null;
                        },
                      ),
                      const SizedBox(height: 24),

                      // Confirm PIN Input
                      TextFormField(
                        controller: _confirmPinController,
                        keyboardType: TextInputType.number,
                        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                        enableSuggestions: false,
                        obscureText: true,
                        maxLength: 4,
                        decoration: const InputDecoration(
                          labelText: 'Confirm PIN',
                          floatingLabelBehavior: FloatingLabelBehavior.always,
                          hintText: 'Re-enter your 4-digit code',
                          prefixIcon: Icon(Icons.lock_reset),
                          counterText: '',
                        ),
                        validator: (value) {
                          if (value == null || value.length != 4 || int.tryParse(value) == null) {
                            return 'Please confirm your 4-digit PIN';
                          }
                          return null;
                        },
                      ),
                      const SizedBox(height: 32),

                      // Submit Button
                      ElevatedButton(
                        style: ElevatedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                        onPressed: _working ? null : _submit,
                        child: _working
                            ? const SizedBox(
                                width: 20, height: 20,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Text('Create Profile'),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
