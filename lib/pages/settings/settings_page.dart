import '../../widgets/common/notifications_blocked_notice.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../providers/auth_provider.dart';
import '../../providers/accounts_provider.dart';
import '../../providers/transactions_provider.dart';
import '../../providers/planning_state_provider.dart';
import '../../providers/money_map_view_model.dart';
import '../../providers/money_intelligence_provider.dart';
import '../../providers/analytics_provider.dart';
import '../../providers/diagnostic_provider.dart';
import '../../core/ai/ai_connection_store.dart';
import '../../core/ai/assistant_name.dart';
import '../../core/constants/app_constants.dart';
import '../../core/services/widget_privacy.dart';
import '../../core/utils/app_logger.dart';
import '../../providers/categories_provider.dart';
import '../../providers/budgets_provider.dart';
import '../../providers/debts_provider.dart';
import '../../providers/savings_goals_provider.dart';
import '../../providers/transaction_templates_provider.dart';
import '../../core/notifications/notification_service.dart';
import '../../core/utils/date_helpers.dart';
import '../../widgets/common/glassmorphism_card.dart';
import '../../widgets/common/toast_notification.dart';
import '../../core/backup/backup_service.dart';
import '../../core/services/data_eraser.dart';
import '../../providers/partner_sync_provider.dart';
import '../../core/localization/app_localizations.dart';
import '../../theme/app_theme.dart';


/// Changing the currency only changes the label shown on stored amounts (#84).
@visibleForTesting
Future<bool> confirmCurrencyChange(BuildContext context, String from, String to) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Change currency?'),
      content: Text('Your amounts will be shown as $to instead of $from. They are not converted, '
          'so 100 $from becomes 100 $to.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
        TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Change label')),
      ],
    ),
  );
  return ok == true;
}

class SettingsPage extends ConsumerStatefulWidget {
  const SettingsPage({super.key});

  @override
  ConsumerState<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends ConsumerState<SettingsPage> {
  final _nameController = TextEditingController();
  bool _isEditingName = false;

  final List<String> _currencies = AppConstants.supportedCurrencies;
  bool _widgetHidden = false;

  @override
  void initState() {
    super.initState();
    final profile = ref.read(authProvider).profile;
    _nameController.text = profile?.name ?? '';
    WidgetPrivacy.isHidden().then((hidden) {
      if (mounted) setState(() => _widgetHidden = hidden);
    });
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _updateName() async {
    final profile = ref.read(authProvider).profile;
    if (profile == null) return;

    final newName = _nameController.text.trim();
    if (newName.isEmpty) return;

    final updated = profile.copyWith(name: newName);
    final saved = await ref.read(authProvider.notifier).updateProfile(updated);
    if (!mounted) return;
    if (!saved) {
      ToastNotification.show(context, 'Could not save the name. Please try again.', isError: true);
      return;
    }
    setState(() => _isEditingName = false);
    ToastNotification.show(context, 'Name updated successfully.');
  }

  Future<void> _updateCurrency(String val) async {
    final profile = ref.read(authProvider).profile;
    if (profile == null) return;

    if (val == profile.preferredCurrency) return;
    if (!await confirmCurrencyChange(context, profile.preferredCurrency, val)) return;
    final updated = profile.copyWith(preferredCurrency: val);
    final saved = await ref.read(authProvider.notifier).updateProfile(updated);
    if (!mounted) return;
    ToastNotification.show(
      context,
      saved ? 'Currency updated to $val.' : 'Could not change the currency. Please try again.',
      isError: !saved,
    );
  }

  /// The picker closes first, so the confirmation is the only dialog left on screen (audit v2 No. 10).
  Future<void> _showCurrencyPickerDialog(BuildContext context, String currentCurrency) async {
    final picked = await showDialog<String>(
      context: context,
      builder: (context) => _CurrencyPickerDialog(
        currencies: _currencies,
        initialCurrency: currentCurrency,
      ),
    );
    if (picked != null && mounted) await _updateCurrency(picked);
  }

  Future<void> _confirmDeleteDatabase() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: Theme.of(context).cardColor,
        title: const Text('Delete Database?', style: TextStyle(fontWeight: FontWeight.bold, color: AppColors.expense)),
        content: const Text(
          'This will permanently delete all profiles, PINs, transactions, budgets, savings goals, debts, '
          'reports, partner data and reminders on this device. Backups in your Google Drive are kept. '
          'This action is irreversible.\n\nAre you sure you want to proceed?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel', style: TextStyle(color: Colors.grey)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Proceed', style: TextStyle(color: AppColors.expense, fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );

    if (confirm == true && mounted) {
      _showPinVerificationDialog();
    }
  }

  void _showPinVerificationDialog() {
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) {
        return _PinVerificationDialog(
          verify: (pin) => ref.read(authProvider.notifier).verifyPin(
            pin, authenticateSession: false,
          ),
          errorMessage: () => ref.read(authProvider).errorMessage,
          onVerified: () {
            Navigator.pop(context); // Close PIN Dialog
            _deleteDatabase();
          },
        );
      },
    );
  }

  void _addProfile() {
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => _PinVerificationDialog(
        message: 'Enter your current 4-digit PIN to add a profile.',
        verify: (pin) => ref.read(authProvider.notifier).startCreateProfile(pin),
        errorMessage: () => ref.read(authProvider).errorMessage,
        onVerified: () => Navigator.pop(context),
      ),
    );
  }

  Future<void> _deleteDatabase() async {
    final auth = ref.read(authProvider.notifier);
    final container = ProviderScope.containerOf(context, listen: false);
    try {
      await DataEraser.eraseAll();
      if (mounted) ToastNotification.show(context, 'All data deleted.');
    } catch (e) {
      AppLogger.e('Delete database failed (${e.runtimeType})', error: e, tag: 'Settings');
      if (mounted) {
        ToastNotification.show(context, 'Some data could not be deleted. Please try again.', isError: true);
      }
    }
    await _resetSession(container, auth);
  }

  /// Drops everything cached in memory, then returns to first-run setup.
  Future<void> _resetSession(ProviderContainer container, AuthNotifier auth) async {
    // Reload before locking, so an erased profile's PIN screen is never shown again.
    await auth.checkProfile();
    auth.logout();
    for (final provider in <ProviderOrFamily>[
      accountsProvider, transactionsProvider, categoriesProvider, budgetsProvider,
      debtsProvider, savingsGoalsProvider, transactionTemplatesProvider, partnerSyncProvider,
      assistantNameProvider, aiConnectionProvider,
      ..._derivedProviders,
    ]) {
      container.invalidate(provider);
    }
  }

  /// Screens built from the ledger rather than reading it: planning, Money Map and the
  /// assistant. They keep their own copy, so erase and restore must reset them (audit v2 No. 35).
  static final List<ProviderOrFamily> _derivedProviders = [
    planningStateProvider, moneyMapViewModelProvider, moneyIntelligenceProvider,
    analyticsProvider, diagnosticProvider,
  ];

  Future<void> _uninstallAppData() async {
    final choice = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: Theme.of(context).cardColor,
        title: const Text('Wipe & Uninstall Data', style: TextStyle(fontWeight: FontWeight.bold, color: AppColors.expense)),
        content: const Text(
          'This will wipe all application profiles, transactions, and settings to simulate a complete uninstall.\n\n'
          'Would you like to back up your database (.db) to your local files first to avoid permanent data loss?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel', style: TextStyle(color: Colors.grey)),
          ),
          TextButton(
            onPressed: () {
              Navigator.pop(context, 'wipe');
            },
            child: const Text('Wipe Without Backup', style: TextStyle(color: AppColors.expense)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.expense),
            onPressed: () async {
              Navigator.pop(context, 'backup');
            },
            child: const Text('Back Up & Wipe'),
          ),
        ],
      ),
    );

    // Back, tapping outside and Cancel all return null and do nothing.
    if (choice == null || !mounted) return;

    bool backupSuccess = true;
    if (choice == 'backup') {
      backupSuccess = await _backupDatabaseBeforeWipe();
    }

    if (backupSuccess) {
      _showPinVerificationForUninstallWipe();
    }
  }

  void _showPinVerificationForUninstallWipe() {
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) {
        return _PinVerificationDialog(
          verify: (pin) => ref.read(authProvider.notifier).verifyPin(
            pin, authenticateSession: false,
          ),
          errorMessage: () => ref.read(authProvider).errorMessage,
          onVerified: () {
            Navigator.pop(context); // Close PIN Dialog
            _performWipeAndExit();
          },
        );
      },
    );
  }

  Future<void> _performWipeAndExit() async {
    // Read before the first await: resetting the session removes this page.
    final auth = ref.read(authProvider.notifier);
    final container = ProviderScope.containerOf(context, listen: false);
    final isAndroid = defaultTargetPlatform == TargetPlatform.android;
    var erased = false;
    try {
      await DataEraser.eraseAll();
      erased = true;
      if (mounted) {
        ToastNotification.show(context, 'All app data wiped successfully. Exiting app...');
        if (!isAndroid) {
          Future.delayed(const Duration(milliseconds: 1000), () {
            SystemNavigator.pop();
          });
        }
      }
    } catch (e) {
      if (mounted) {
        AppLogger.e('Wipe failed (${e.runtimeType})', error: e, tag: 'Settings');
        ToastNotification.show(context, 'Some app data could not be wiped. Please try again.', isError: true);
      }
    }
    if (!isAndroid) return;
    // Android can keep the process alive, so the old session must not survive.
    await _resetSession(container, auth);
    if (erased) {
      await Future<void>.delayed(const Duration(milliseconds: 1000));
      // SystemNavigator.pop only backgrounds a root activity on Android 12+.
      await const MethodChannel('com.saisurya.moneymanager/activity')
          .invokeMethod<void>('finishActivity');
    }
  }

  Future<bool> _backupDatabaseBeforeWipe() async {
    try {
      return await BackupService.instance.saveSqliteBackup();
    } catch (_) {
      if (mounted) {
        ToastNotification.show(context, 'Could not save the database backup. Please retry.', isError: true);
      }
      return false;
    }
  }

  Widget _buildFormatInfoItem(String title, String description) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: AppColors.expense),
        ),
        const SizedBox(height: 4),
        Text(
          description,
          style: const TextStyle(fontSize: 11, color: Colors.grey, height: 1.4),
        ),
      ],
    );
  }

  Future<void> _updateTheme(bool isDark) async {
    final profile = ref.read(authProvider).profile;
    if (profile == null) return;

    final updated = profile.copyWith(themePreference: isDark ? 'dark' : 'light');
    final saved = await ref.read(authProvider.notifier).updateProfile(updated);
    if (!saved && mounted) {
      ToastNotification.show(context, 'Could not save the theme. Please try again.', isError: true);
    }
  }

  Future<void> _updateBiometric(bool enabled) async {
    final profile = ref.read(authProvider).profile;
    if (profile == null) return;

    if (enabled) {
      // Validate device supports biometrics
      final isAvailable = ref.read(authProvider).isBiometricAvailable;
      if (!isAvailable) {
        ToastNotification.show(context, 'Biometrics not available or supported on this device.', isError: true);
        return;
      }
    }

    final updated = profile.copyWith(biometricEnabled: enabled);
    final saved = await ref.read(authProvider.notifier).updateProfile(updated);
    if (!mounted) return;
    ToastNotification.show(
      context,
      !saved
          ? 'Could not change biometric login. Please try again.'
          : (enabled ? 'Biometric login enabled.' : 'Biometric login disabled.'),
      isError: !saved,
    );
  }

  Future<void> _updateReminderToggle(bool enabled) async {
    final profile = ref.read(authProvider).profile;
    if (profile == null) return;

    final updated = profile.copyWith(reminderEnabled: enabled);
    if (!await ref.read(authProvider.notifier).updateProfile(updated)) {
      if (mounted) {
        ToastNotification.show(context, 'Could not change the reminder. Please try again.', isError: true);
      }
      return;
    }

    if (enabled) {
      // Schedule reminder
      final parts = profile.reminderTime.split(':');
      final hour = int.parse(parts[0]);
      final min = int.parse(parts[1]);
      // Request notifications permission (important for Android 13+)
      await NotificationService.instance.requestPermissions();
      final scheduled = await NotificationService.instance.scheduleDailyReminder(hour, min);
      if (!scheduled) {
        if (mounted) {
          ToastNotification.show(context, 'The reminder could not be scheduled on this device.', isError: true);
        }
        return;
      }
    } else {
      // Cancel reminder
      await NotificationService.instance.cancelDailyReminder();
    }

    if (mounted) {
      ToastNotification.show(context, enabled ? 'Daily reminder enabled.' : 'Daily reminder disabled.');
    }
  }

  Future<void> _selectReminderTime() async {
    final profile = ref.read(authProvider).profile;
    if (profile == null) return;

    final parts = profile.reminderTime.split(':');
    final initialTime = TimeOfDay(hour: int.parse(parts[0]), minute: int.parse(parts[1]));

    final picked = await showTimePicker(
      context: context,
      initialTime: initialTime,
      builder: (context, child) {
        return Theme(
          data: Theme.of(context).copyWith(
            colorScheme: const ColorScheme.dark(
              primary: AppColors.expense,
              onPrimary: Colors.white,
              surface: AppColors.dialogDark,
            ),
          ),
          child: child!,
        );
      },
    );

    if (picked != null) {
      final hour = picked.hour;
      final min = picked.minute;
      final timeStr = '${hour.toString().padLeft(2, '0')}:${min.toString().padLeft(2, '0')}';

      final updated = profile.copyWith(reminderTime: timeStr);
      if (!await ref.read(authProvider.notifier).updateProfile(updated)) {
        if (mounted) {
          ToastNotification.show(context, 'Could not save the reminder time. Please try again.', isError: true);
        }
        return;
      }

      if (profile.reminderEnabled &&
          !await NotificationService.instance.scheduleDailyReminder(hour, min)) {
        if (mounted) {
          ToastNotification.show(context, 'The reminder could not be scheduled on this device.', isError: true);
        }
        return;
      }

      if (mounted) {
        ToastNotification.show(context, 'Reminder time set to ${DateHelpers.formatTime(timeStr)}.');
      }
    }
  }

  // --- Backup & Restore Sheet Helpers ---

  Future<void> _showBackupOptionsSheet(BuildContext context) async {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (context) {
        final isDark = Theme.of(context).brightness == Brightness.dark;
        return Container(
          decoration: BoxDecoration(
            color: isDark ? AppColors.insetDark : Colors.white,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
          // Scrolls so every option stays reachable (the CSV note made the sheet taller than the screen).
          child: SingleChildScrollView(child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.grey.withValues(alpha: 0.3),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              const Text(
                'Backup Options',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              const Text(
                'Choose format and destination for backup',
                style: TextStyle(fontSize: 12, color: Colors.grey),
              ),
              const SizedBox(height: 24),
              _buildBackupSection(context, 'sqlite', 'SQLite Database (.db)', 'Contains unencrypted financial data. Save it somewhere private.'),
              const SizedBox(height: 12),
              _buildBackupSection(context, 'json', 'JSON Database Export (.json)', 'Human-readable portable format.'),
              const SizedBox(height: 12),
              _buildBackupSection(context, 'csv', 'CSV Transaction Ledger (.csv)', 'Transactions only. Not included: accounts (types, opening balances, card settings), category splits, budgets. Split purchases are saved as one row. To move to a new phone, use SQLite or JSON.'),
              const SizedBox(height: 24),
            ],
          )),
        );
      },
    );
  }

  Widget _buildBackupSection(BuildContext context, String format, String title, String subtitle) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      decoration: BoxDecoration(
        color: isDark ? AppColors.dialogDark : Colors.black.withValues(alpha: 0.02),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: isDark ? Colors.white12 : Colors.black12, width: 0.5),
      ),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
          const SizedBox(height: 4),
          Text(subtitle, style: const TextStyle(fontSize: 11, color: Colors.grey)),
          const SizedBox(height: 12),
          if (format == 'sqlite')
            OutlinedButton.icon(
              onPressed: () => _performBackup(context, format, 'save'),
              icon: const Icon(Icons.save_alt, size: 16),
              label: const Text('Save File'),
            ),
          Row(
            children: [
              Expanded(
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.expense,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                  onPressed: () => _performBackup(context, format, 'drive'),
                  icon: const Icon(Icons.cloud_upload_outlined, size: 16),
                  label: Text(BackupService.instance.isSimulatedMode ? 'Local copy only' : 'Google Drive',
                      style: const TextStyle(fontSize: 12)),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: isDark ? Colors.white10 : Colors.black.withValues(alpha: 0.05),
                    foregroundColor: isDark ? Colors.white : Colors.black87,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    elevation: 0,
                  ),
                  onPressed: () => _performBackup(context, format, 'local'),
                  icon: const Icon(Icons.share, size: 16),
                  label: const Text('Share File', style: TextStyle(fontSize: 12)),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _performBackup(BuildContext context, String format, String destination) async {
    Navigator.pop(context); // Close bottom sheet
    ToastNotification.show(this.context, 'Starting backup...');

    try {
      bool success = false;
      if (destination == 'save') {
        success = await BackupService.instance.saveSqliteBackup();
      } else if (destination == 'local') {
        success = await BackupService.instance.backupToLocal(format);
      } else {
        if (!BackupService.instance.isSignedIn && !BackupService.instance.isSimulatedMode) {
          final signedIn = await BackupService.instance.signIn();
          if (!signedIn) {
            if (mounted) {
              ToastNotification.show(this.context, 'Failed to sign in to Google Drive', isError: true);
            }
            return;
          }
        }
        success = await BackupService.instance.backupToGoogleDrive(format);
      }

      if (mounted) {
        if (success) {
          ToastNotification.show(
            this.context,
            BackupService.instance.isSimulatedMode && destination == 'drive'
                ? 'Saved a copy on this device only. It is not an off-device backup.'
                : 'Backup completed successfully!'
          );
        } else if (destination == 'drive') {
          ToastNotification.show(this.context, 'Could not upload the backup. Please retry.', isError: true);
        } else {
          ToastNotification.show(this.context, 'Backup cancelled.');
        }
      }
    } on BackupExportException catch (error) {
      if (mounted) ToastNotification.show(this.context, error.message, isError: true);
    } catch (_) {
      if (mounted) {
        ToastNotification.show(this.context, 'Unable to complete the backup. Please retry.', isError: true);
      }
    }
  }

  Future<void> _showRestoreOptionsSheet(BuildContext context) async {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (context) {
        final isDark = Theme.of(context).brightness == Brightness.dark;
        return Container(
          decoration: BoxDecoration(
            color: isDark ? AppColors.insetDark : Colors.white,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
          // Scrolls so every option stays reachable on small screens.
          child: SingleChildScrollView(child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.grey.withValues(alpha: 0.3),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              const Text(
                'Restore Options',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              const Text(
                'Select format and source to restore database',
                style: TextStyle(fontSize: 12, color: Colors.grey),
              ),
              const SizedBox(height: 24),
              _buildRestoreSection(context, 'sqlite', 'SQLite Database (.db)', 'Overwrite current database with a DB backup.'),
              const SizedBox(height: 12),
              _buildRestoreSection(context, 'json', 'JSON Database Export (.json)', 'Restore database tables from a JSON backup.'),
              const SizedBox(height: 12),
              _buildRestoreSection(context, 'csv', 'CSV Transaction Ledger (.csv)', 'Replaces all transactions. Accounts that are not on this device are created only if you agree, starting at 0: use a SQLite or JSON backup to bring back their balances. Older CSV files cannot tell split parts apart, so their parts would count twice.'),
              TextButton.icon(
                onPressed: () => _performRestore(context, 'sqlite', 'previous'),
                icon: const Icon(Icons.undo, size: 16),
                label: const Text('Undo last restore'),
              ),
              const SizedBox(height: 24),
            ],
          )),
        );
      },
    );
  }

  Widget _buildRestoreSection(BuildContext context, String format, String title, String subtitle) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      decoration: BoxDecoration(
        color: isDark ? AppColors.dialogDark : Colors.black.withValues(alpha: 0.02),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: isDark ? Colors.white12 : Colors.black12, width: 0.5),
      ),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
          const SizedBox(height: 4),
          Text(subtitle, style: const TextStyle(fontSize: 11, color: Colors.grey)),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF1E88E5),
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                  onPressed: () => _performRestore(context, format, 'drive'),
                  icon: const Icon(Icons.cloud_download_outlined, size: 16),
                  label: const Text('Google Drive', style: TextStyle(fontSize: 12)),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: isDark ? Colors.white10 : Colors.black.withValues(alpha: 0.05),
                    foregroundColor: isDark ? Colors.white : Colors.black87,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    elevation: 0,
                  ),
                  onPressed: () => _performRestore(context, format, 'local'),
                  icon: const Icon(Icons.folder_open, size: 16),
                  label: const Text('Browse File', style: TextStyle(fontSize: 12)),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<bool> _confirmRestore(BuildContext sheetContext, String format, String destination) async {
    final source = switch (destination) {
      'drive' => 'the Google Drive ${format.toUpperCase()} backup',
      'previous' => 'the data saved before your last restore',
      _ => 'the ${format.toUpperCase()} file you choose next',
    };
    final replaced = format == 'csv'
        ? 'All current transactions'
        : 'All current accounts, transactions, budgets and categories';
    final confirmed = await showDialog<bool>(
      context: sheetContext,
      builder: (context) => AlertDialog(
        title: const Text('Replace your data?'),
        content: Text('$replaced will be replaced by $source. '
            'A copy of the current data is kept so you can undo this.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Replace')),
        ],
      ),
    );
    return confirmed == true;
  }

  /// A CSV has no opening balances or card settings, so the user decides about accounts it needs.
  Future<bool> _confirmNewAccounts(List<String> names) async {
    if (!mounted) return false;
    final create = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(names.length == 1 ? 'Create 1 account?' : 'Create ${names.length} accounts?'),
        content: Text('This CSV uses accounts that are not on this device:\n\n${names.join('\n')}\n\n'
            'They will start from 0, because a CSV has no opening balances or card settings. '
            'After the restore, check the type and balance of each one in Accounts.\n\n'
            'If you have a SQLite or JSON backup, restore that instead: it brings back everything.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Create and restore')),
        ],
      ),
    );
    return create == true;
  }

  Future<void> _performRestore(BuildContext sheetContext, String format, String destination) async {
    if (destination == 'previous' &&
        !await (await BackupService.instance.preRestoreFile()).exists()) {
      if (mounted) ToastNotification.show(context, 'There is no restore to undo yet.', isError: true);
      return;
    }
    if (!sheetContext.mounted ||
        !await _confirmRestore(sheetContext, format, destination) ||
        !mounted) {
      return;
    }
    // Everything after this uses the page context, which outlives the sheet.
    if (sheetContext.mounted) Navigator.pop(sheetContext);
    final auth = ref.read(authProvider.notifier);
    ToastNotification.show(context, 'Starting restore and validating database...');

    try {
      RestoreResult result;
      if (destination == 'local') {
        result = await auth.whilePickerOpen(
            () => BackupService.instance.restoreFromLocalWithResult(format, confirmNewAccounts: _confirmNewAccounts));
      } else if (destination == 'previous') {
        result = await BackupService.instance
            .restoreFromFile(await BackupService.instance.preRestoreFile());
      } else {
        if (!BackupService.instance.isSignedIn && !BackupService.instance.isSimulatedMode) {
          final signedIn = await BackupService.instance.signIn();
          if (!signedIn) {
            if (mounted) {
              ToastNotification.show(context, 'Failed to sign in to Google Drive', isError: true);
            }
            return;
          }
        }
        result = await BackupService.instance.restoreFromGoogleDriveWithResult(format, confirmNewAccounts: _confirmNewAccounts);
      }

      if (mounted) {
        if (result.success) {
          ref.read(accountsProvider.notifier).loadAccounts();
          ref.read(transactionsProvider.notifier).loadTransactions(postDue: true);
          ref.read(authProvider.notifier).checkProfile();
          ref.read(categoriesProvider.notifier).loadCategories();
          ref.read(budgetsProvider.notifier).loadBudgetsForCurrentMonth();
          ref.read(debtsProvider.notifier).loadDebts();
          ref.read(savingsGoalsProvider.notifier).loadGoals();
          ref.read(transactionTemplatesProvider.notifier).loadTemplates();
          for (final provider in _derivedProviders) {
            ref.invalidate(provider);
          }

          ToastNotification.show(
            context,
            BackupService.instance.isSimulatedMode && destination == 'drive'
                ? 'Restored from the copy kept on this device. ${result.restoredAccounts} accounts & ${result.restoredTransactions} transactions reconciled.'
                : 'Restored successfully! ${result.restoredAccounts} accounts & ${result.restoredTransactions} transactions reconciled.',
          );
        } else {
          ToastNotification.show(
            context,
            result.errorMessage != null
                ? 'Restore failed: ${result.errorMessage}'
                : 'Restore failed: Unable to validate or read backup file.',
            isError: true,
          );
        }
      }
    } catch (e) {
      AppLogger.e('Restore failed (${e.runtimeType})', error: e, tag: 'Settings');
      if (mounted) {
        ToastNotification.show(context, 'The restore could not be completed. Your data is unchanged.', isError: true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final authState = ref.watch(authProvider);
    final profile = authState.profile;
    
    if (profile == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final hasUnsavedChanges = _isEditingName && _nameController.text.trim() != profile.name;

    return PopScope(
      canPop: !hasUnsavedChanges,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return;
        final discard = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            backgroundColor: Theme.of(context).cardColor,
            title: const Text('Unsaved Changes', style: TextStyle(fontWeight: FontWeight.bold)),
            content: const Text('You have unsaved changes in your profile name. Do you want to discard them?'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Cancel', style: TextStyle(color: Colors.grey)),
              ),
              TextButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Discard', style: TextStyle(color: AppColors.expense, fontWeight: FontWeight.bold)),
              ),
            ],
          ),
        );
        if (discard == true && mounted && context.mounted) {
          Navigator.pop(context);
        }
      },
      child: Scaffold(
      appBar: AppBar(
        title: Text('settings'.tr(ref)),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(20.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Profile Section
            Text(
              'Profile Details',
              style: TextStyle(
                fontSize: 12,
                color: isDark ? Colors.white54 : Colors.black45,
                fontWeight: FontWeight.bold,
                letterSpacing: 1.0,
              ),
            ),
            const SizedBox(height: 12),
            GlassmorphismCard(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: _isEditingName
                        ? TextFormField(
                            controller: _nameController,
                            keyboardType: TextInputType.name,
                            textCapitalization: TextCapitalization.words,
                            decoration: const InputDecoration(
                              contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                            ),
                          )
                        : Text(
                            profile.name,
                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                          ),
                  ),
                  _isEditingName
                      ? Row(
                          children: [
                            IconButton(tooltip: 'Confirm', 
                              onPressed: _updateName,
                              icon: const Icon(Icons.check, color: Colors.green),
                            ),
                            IconButton(tooltip: 'Close', 
                              onPressed: () {
                                setState(() {
                                  _nameController.text = profile.name;
                                  _isEditingName = false;
                                });
                              },
                              icon: const Icon(Icons.close, color: Colors.red),
                            ),
                          ],
                        )
                      : IconButton(tooltip: 'Edit', 
                          onPressed: () => setState(() => _isEditingName = true),
                          icon: const Icon(Icons.edit, size: 20, color: Colors.grey),
                        ),
                ],
              ),
            ),

            const SizedBox(height: 24),

            // Regional Settings Section
            Text(
              'Regional & Theme',
              style: TextStyle(
                fontSize: 12,
                color: isDark ? Colors.white54 : Colors.black45,
                fontWeight: FontWeight.bold,
                letterSpacing: 1.0,
              ),
            ),
            const SizedBox(height: 12),
            GlassmorphismCard(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Column(
                children: [
                  // Currency dropdown
                  // Currency selection dialog trigger button (with search filter inside selection)
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'preferred_currency'.tr(ref),
                        style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                      ),
                      InkWell(
                        onTap: () => _showCurrencyPickerDialog(context, profile.preferredCurrency),
                        borderRadius: BorderRadius.circular(8),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                          decoration: BoxDecoration(
                            color: isDark ? Colors.white.withValues(alpha: 0.04) : Colors.black.withValues(alpha: 0.03),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: isDark ? Colors.white10 : Colors.black12, width: 0.5),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                profile.preferredCurrency,
                                style: TextStyle(
                                  color: isDark ? Colors.white : Colors.black,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 14,
                                ),
                              ),
                              const SizedBox(width: 4),
                              const Icon(Icons.arrow_drop_down, color: Colors.grey, size: 20),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                  const Divider(height: 24, thickness: 0.5),

                  // Dark mode toggle
                  SwitchListTile(
                    value: profile.themePreference == 'dark',
                    activeColor: AppColors.expense,
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      'dark_mode'.tr(ref),
                      style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                    ),
                    onChanged: _updateTheme,
                  ),
                  if (languagePickerEnabled) ...[
                      const Divider(height: 24, thickness: 0.5),

                      // Language dropdown
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            'language'.tr(ref),
                            style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                          ),
                          Theme(
                            data: Theme.of(context).copyWith(
                              canvasColor: isDark ? AppColors.dialogDark : Colors.white,
                            ),
                            child: DropdownButton<String>(
                              value: ref.watch(localeProvider),
                              underline: const SizedBox(),
                              icon: const Icon(Icons.arrow_drop_down, color: Colors.grey),
                              style: TextStyle(
                                color: isDark ? Colors.white : Colors.black,
                                fontWeight: FontWeight.bold,
                                fontSize: 14,
                              ),
                              items: const [
                                DropdownMenuItem(value: 'en', child: Text('English')),
                                DropdownMenuItem(value: 'es', child: Text('Español')),
                                DropdownMenuItem(value: 'hi', child: Text('हिन्दी')),
                              ],
                              onChanged: (val) {
                                if (val != null) {
                                  ref.read(localeProvider.notifier).setLocale(val);
                                  ToastNotification.show(context, 'Language updated!');
                                }
                              },
                            ),
                          ),
                        ],
                      ),

                  ],
                ],
              ),
            ),

            const SizedBox(height: 24),

            // Security & Auth Section
            Text(
              'security_biometrics'.tr(ref),
              style: TextStyle(
                fontSize: 12,
                color: isDark ? Colors.white54 : Colors.black45,
                fontWeight: FontWeight.bold,
                letterSpacing: 1.0,
              ),
            ),
            const SizedBox(height: 12),
            GlassmorphismCard(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: SwitchListTile(
                value: profile.biometricEnabled,
                activeColor: AppColors.expense,
                contentPadding: EdgeInsets.zero,
                title: Text(
                  'biometric_login'.tr(ref),
                  style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                ),
                subtitle: const Text(
                  'Verify fingerprint or face recognition upon opening the application.',
                  style: TextStyle(fontSize: 11),
                ),
                onChanged: _updateBiometric,
              ),
            ),
            const SizedBox(height: 12),
            GlassmorphismCard(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: SwitchListTile(
                value: _widgetHidden,
                activeColor: AppColors.expense,
                contentPadding: EdgeInsets.zero,
                title: const Text(
                  'Hide figures on home screen widget',
                  style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                ),
                subtitle: const Text(
                  "Keeps today's spend off the widget, which stays visible while the app is locked.",
                  style: TextStyle(fontSize: 11),
                ),
                onChanged: (hide) async {
                  final saved = await WidgetPrivacy.setHidden(hide);
                  if (!mounted || !context.mounted) return;
                  if (saved) {
                    setState(() => _widgetHidden = hide);
                  } else {
                    ToastNotification.show(context, 'Could not change the widget setting on this device.', isError: true);
                  }
                },
              ),
            ),

            const SizedBox(height: 24),

            // Backup & Restore Section
            Text(
              'database_backup'.tr(ref),
              style: TextStyle(
                fontSize: 12,
                color: isDark ? Colors.white54 : Colors.black45,
                fontWeight: FontWeight.bold,
                letterSpacing: 1.0,
              ),
            ),
            const SizedBox(height: 12),
            GlassmorphismCard(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Column(
                children: [
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      'backup_database'.tr(ref),
                      style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                    ),
                    subtitle: const Text(
                      'Backup your data as JSON, SQLite DB, or CSV ledger to Google Drive or Local Storage.',
                      style: TextStyle(fontSize: 11),
                    ),
                    trailing: const Icon(Icons.upload, color: Colors.grey),
                    onTap: () => _showBackupOptionsSheet(context),
                  ),
                  const Divider(height: 24, thickness: 0.5),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      'restore_database'.tr(ref),
                      style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                    ),
                    subtitle: const Text(
                      'Restore database from Google Drive or Local Storage backup.',
                      style: TextStyle(fontSize: 11),
                    ),
                    trailing: const Icon(Icons.download, color: Colors.grey),
                    onTap: () => _showRestoreOptionsSheet(context),
                  ),
                  const Divider(height: 24, thickness: 0.5),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      BackupService.instance.isSimulatedMode ? 'Local copy only' : 'Google Drive Connection',
                      style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                    ),
                    subtitle: Text(
                      BackupService.instance.isSignedIn
                          ? 'Signed in as ${BackupService.instance.currentUser?.email}'
                          : (BackupService.instance.isSimulatedMode 
                              ? 'Copies stay on this device. This is not a cloud backup.' 
                              : 'Secure your financial history on Google Drive.'),
                      style: const TextStyle(fontSize: 11),
                    ),
                    // Only a real Google sign-in earns the green cloud (audit v2 No. 26).
                    trailing: Icon(
                      BackupService.instance.isSignedIn
                          ? Icons.cloud_done_outlined
                          : (BackupService.instance.isSimulatedMode
                              ? Icons.phone_android
                              : Icons.cloud_off_outlined),
                      color: BackupService.instance.isSignedIn
                          ? Colors.green
                          : (BackupService.instance.isSimulatedMode ? Colors.orange : Colors.grey),
                    ),
                    onTap: () async {
                      if (BackupService.instance.isSignedIn || BackupService.instance.isSimulatedMode) {
                        await BackupService.instance.signOut();
                        if (!context.mounted) return;
                        setState(() {});
                        ToastNotification.show(context, 'Signed out of backup services.');
                      } else {
                        final success = await BackupService.instance.signIn();
                        if (!context.mounted) return;
                        setState(() {});
                        if (success) {
                          ToastNotification.show(
                            context,
                            'Google Drive Backup connected successfully!'
                          );
                        } else {
                          if (mounted) {
                            showDialog<void>(
                              context: context,
                              builder: (BuildContext ctx) {
                                return AlertDialog(
                                  backgroundColor: Theme.of(context).cardColor,
                                  title: const Text('Connection Failed', style: TextStyle(fontWeight: FontWeight.bold)),
                                  content: const Text(
                                    'Could not connect to Google Drive. You can keep copies on this device only instead.\n\n'
                                    'These copies are not an off-device backup: they are lost with the phone or a data wipe.',
                                  ),
                                  actions: [
                                    TextButton(
                                      onPressed: () {
                                        Navigator.pop(ctx);
                                      },
                                      child: const Text('Cancel', style: TextStyle(color: Colors.grey)),
                                    ),
                                    TextButton(
                                      onPressed: () {
                                        BackupService.instance.enableSimulatedMode();
                                        Navigator.pop(ctx);
                                        setState(() {});
                                        ToastNotification.show(context, 'Copies will stay on this device only.');
                                      },
                                      child: const Text('Keep copies on this device', style: TextStyle(color: AppColors.expense, fontWeight: FontWeight.bold)),
                                    ),
                                  ],
                                );
                              },
                            );
                          }
                        }
                      }
                    },
                  ),
                ],
              ),
            ),

            const SizedBox(height: 16),
            GlassmorphismCard(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.info_outline, color: AppColors.expense, size: 20),
                      const SizedBox(width: 8),
                      Text(
                        'Backup & Restore Formats Info',
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: isDark ? Colors.white : Colors.black),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  _buildFormatInfoItem(
                    'SQLite Database (.db)',
                    'A complete binary snapshot of the application state. Restoring from SQLite replaces all data including user profiles, settings, categories, and logs. Recommended for full device transfers.',
                  ),
                  const Divider(height: 16, thickness: 0.5),
                  _buildFormatInfoItem(
                    'JSON Export (.json)',
                    'A portable, human-readable file containing structured tables of your accounts, transactions, budgets, categories, and goals. Best format for backing up and restoring between different versions.',
                  ),
                  const Divider(height: 16, thickness: 0.5),
                  _buildFormatInfoItem(
                    'CSV Transaction Ledger (.csv)',
                    'A comma-separated plain text file containing only the transaction ledger entries (date, amount, category, account, note). It cannot rebuild accounts, so restore it on a device that already has them. Easy to open in Excel, Google Sheets, or Numbers.',
                  ),
                ],
              ),
            ),

            const SizedBox(height: 24),

            // Reminders Section
            Text(
              'Daily Log Reminders',
              style: TextStyle(
                fontSize: 12,
                color: isDark ? Colors.white54 : Colors.black45,
                fontWeight: FontWeight.bold,
                letterSpacing: 1.0,
              ),
            ),
            const SizedBox(height: 12),
            GlassmorphismCard(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Column(
                children: [
                  SwitchListTile(
                    value: profile.reminderEnabled,
                    activeColor: AppColors.expense,
                    contentPadding: EdgeInsets.zero,
                    title: const Text(
                      'Daily Reminder Notification',
                      style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                    ),
                    subtitle: const Text(
                      'Sends a notification reminding you to log daily transactions.',
                      style: TextStyle(fontSize: 11),
                    ),
                    onChanged: _updateReminderToggle,
                  ),
                  if (profile.reminderEnabled) ...[
                    const NotificationsBlockedNotice(),
                    const Divider(height: 24, thickness: 0.5),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          'Reminder Time',
                          style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                        ),
                        InkWell(
                          onTap: _selectReminderTime,
                          borderRadius: BorderRadius.circular(8),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                            decoration: BoxDecoration(
                              color: isDark ? Colors.white.withValues(alpha: 0.04) : Colors.black.withValues(alpha: 0.03),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              DateHelpers.formatTime(profile.reminderTime),
                              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: AppColors.expense),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),

            const SizedBox(height: 48),

            // Switch User Profile Button (always show to allow adding new profiles)
            if (ref.watch(authProvider).profiles.isNotEmpty) ...[
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: isDark ? AppColors.dialogDark : Colors.black.withValues(alpha: 0.02),
                  foregroundColor: isDark ? Colors.white70 : Colors.black87,
                  side: BorderSide(color: isDark ? Colors.white24 : Colors.black26, width: 1),
                  minimumSize: const Size(double.infinity, 54),
                ),
                onPressed: () {
                  ref.read(authProvider.notifier).showSelector();
                  ToastNotification.show(context, 'Switching profile...');
                },
                icon: const Icon(Icons.people),
                label: const Text('Switch User Profile'),
              ),
              const SizedBox(height: 16),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(minimumSize: const Size(double.infinity, 54)),
                onPressed: _addProfile,
                icon: const Icon(Icons.person_add_alt),
                label: const Text('Add PIN Profile'),
              ),
              const SizedBox(height: 8),
              const Text(
                'Profiles are extra PINs. All of them open the same accounts and transactions.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, color: Colors.grey),
              ),
              const SizedBox(height: 16),
            ],

             // App Logout Button
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: isDark ? AppColors.dialogDark : Colors.black.withValues(alpha: 0.02),
                foregroundColor: AppColors.expense,
                side: const BorderSide(color: AppColors.expense, width: 1),
                minimumSize: const Size(double.infinity, 54),
              ),
              onPressed: () {
                ref.read(authProvider.notifier).logout();
                ToastNotification.show(context, 'Logged out successfully.');
              },
              icon: const Icon(Icons.logout),
              label: const Text('Log Out / Lock Session'),
            ),
            const SizedBox(height: 24),

            // Danger Zone
            const Text(
              'Danger Zone',
              style: TextStyle(
                fontSize: 12,
                color: AppColors.expense,
                fontWeight: FontWeight.bold,
                letterSpacing: 1.0,
              ),
            ),
            const SizedBox(height: 12),
            GlassmorphismCard(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Column(
                children: [
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text(
                      'Delete Database',
                      style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14, color: AppColors.expense),
                    ),
                    subtitle: const Text(
                      'Permanently wipe all profiles, accounts, transactions, and settings. This cannot be undone.',
                      style: TextStyle(fontSize: 11),
                    ),
                    trailing: const Icon(Icons.delete_forever, color: AppColors.expense),
                    onTap: _confirmDeleteDatabase,
                  ),
                  const Divider(),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text(
                      'Wipe & Uninstall App Data',
                      style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14, color: AppColors.expense),
                    ),
                    subtitle: const Text(
                      'Wipe all application data to simulate an uninstall, with an option to backup your SQLite database file first.',
                      style: TextStyle(fontSize: 11),
                    ),
                    trailing: const Icon(Icons.phonelink_erase, color: AppColors.expense),
                    onTap: _uninstallAppData,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 40),
          ],
        ),
      ),
    ),
  );
}
}

class _CurrencyPickerDialog extends StatefulWidget {
  final List<String> currencies;
  final String initialCurrency;

  const _CurrencyPickerDialog({
    required this.currencies,
    required this.initialCurrency,
  });

  @override
  State<_CurrencyPickerDialog> createState() => _CurrencyPickerDialogState();
}

class _CurrencyPickerDialogState extends State<_CurrencyPickerDialog> {
  late List<String> _filteredCurrencies;
  final _searchController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _filteredCurrencies = widget.currencies;
    _searchController.addListener(_filterList);
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _filterList() {
    final query = _searchController.text.toUpperCase().trim();
    setState(() {
      if (query.isEmpty) {
        _filteredCurrencies = widget.currencies;
      } else {
        _filteredCurrencies = widget.currencies
            .where((curr) => curr.contains(query))
            .toList();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return AlertDialog(
      backgroundColor: isDark ? AppColors.insetDark : Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      titlePadding: const EdgeInsets.fromLTRB(20, 20, 20, 10),
      contentPadding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
      title: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Select Currency',
            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _searchController,
            textCapitalization: TextCapitalization.characters,
            decoration: InputDecoration(
              hintText: 'Search currency...',
              prefixIcon: const Icon(Icons.search, size: 20),
              suffixIcon: _searchController.text.isNotEmpty
                  ? IconButton(tooltip: 'Clear', 
                      icon: const Icon(Icons.clear, size: 20),
                      onPressed: () => _searchController.clear(),
                    )
                  : null,
              contentPadding: const EdgeInsets.symmetric(vertical: 0, horizontal: 16),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: double.maxFinite,
        height: 300,
        child: _filteredCurrencies.isEmpty
            ? const Center(
                child: Text(
                  'No currencies match your search.',
                  style: TextStyle(color: Colors.grey),
                ),
              )
            : ListView.builder(
                shrinkWrap: true,
                itemCount: _filteredCurrencies.length,
                itemBuilder: (context, index) {
                  final curr = _filteredCurrencies[index];
                  final isSelected = curr == widget.initialCurrency;
                  return ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                    title: Text(
                      curr,
                      style: TextStyle(
                        fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                        color: isSelected ? AppColors.expense : null,
                      ),
                    ),
                    trailing: isSelected
                        ? const Icon(Icons.check, color: AppColors.expense)
                        : null,
                    onTap: () => Navigator.pop(context, curr),
                  );
                },
              ),
      ),
    );
  }
}

class _PinVerificationDialog extends StatefulWidget {
  final Future<bool> Function(String) verify;
  final String? Function() errorMessage;
  final VoidCallback onVerified;
  final String message;

  const _PinVerificationDialog({
    this.message = 'Enter your 4-digit profile PIN to confirm database deletion.',
    required this.verify,
    required this.errorMessage,
    required this.onVerified,
  });

  @override
  State<_PinVerificationDialog> createState() => _PinVerificationDialogState();
}

class _PinVerificationDialogState extends State<_PinVerificationDialog> {
  String _pin = '';
  final int _pinLength = 4;
  bool _obscurePin = true;
  String? _errorMessage;

  bool _verifying = false;

  void _onKeypadTap(String key) {
    if (_verifying || _pin.length >= _pinLength) return;
    setState(() {
      _pin += key;
      _errorMessage = null;
    });

    if (_pin.length == _pinLength) {
      _verifyPin();
    }
  }

  void _onBackspace() {
    if (_verifying || _pin.isEmpty) return;
    setState(() {
      _pin = _pin.substring(0, _pin.length - 1);
      _errorMessage = null;
    });
  }

  Future<void> _verifyPin() async {
    setState(() => _verifying = true);
    final verified = await widget.verify(_pin);
    if (!mounted) return;
    if (verified) {
      widget.onVerified();
      return;
    }
    setState(() {
      _verifying = false;
      _pin = '';
      _errorMessage = widget.errorMessage() ?? 'Could not verify your PIN.';
    });
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return AlertDialog(
      backgroundColor: isDark ? AppColors.insetDark : Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      contentPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'Verify security PIN',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
              ),
              IconButton(tooltip: 'Close', 
                icon: const Icon(Icons.close, size: 20, color: Colors.grey),
                onPressed: () => Navigator.pop(context),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            widget.message,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 12, color: Colors.grey),
          ),
          const SizedBox(height: 24),
          
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: List.generate(_pinLength, (index) {
                  final active = index < _pin.length;
                  return Container(
                    margin: const EdgeInsets.symmetric(horizontal: 10),
                    width: 24,
                    height: 24,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(color: AppColors.expense, width: 1.5),
                      color: active
                          ? AppColors.expense.withValues(alpha: _obscurePin ? 1.0 : 0.15)
                          : Colors.transparent,
                    ),
                    alignment: Alignment.center,
                    child: !_obscurePin && active
                        ? Text(
                            _pin[index],
                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: AppColors.expense),
                          )
                        : null,
                  );
                }),
              ),
              const SizedBox(width: 8),
              IconButton(
                tooltip: _obscurePin ? 'Show PIN' : 'Hide PIN',
                icon: Icon(
                  _obscurePin ? Icons.visibility_outlined : Icons.visibility_off_outlined,
                  color: Colors.grey,
                  size: 20,
                ),
                onPressed: () => setState(() => _obscurePin = !_obscurePin),
              ),
            ],
          ),
          
          if (_errorMessage != null) ...[
            const SizedBox(height: 12),
            Text(
              _errorMessage!,
              style: const TextStyle(color: AppColors.expense, fontSize: 12, fontWeight: FontWeight.w600),
            ),
          ],
          
          const SizedBox(height: 24),
          
          Column(
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  _buildKeypadButton('1'),
                  _buildKeypadButton('2'),
                  _buildKeypadButton('3'),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  _buildKeypadButton('4'),
                  _buildKeypadButton('5'),
                  _buildKeypadButton('6'),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  _buildKeypadButton('7'),
                  _buildKeypadButton('8'),
                  _buildKeypadButton('9'),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  const SizedBox(width: 60),
                  _buildKeypadButton('0'),
                  SizedBox(
                    width: 60,
                    height: 60,
                    child: IconButton(
                      onPressed: _onBackspace,
                      icon: const Icon(Icons.backspace_outlined, color: Colors.grey),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildKeypadButton(String digit) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      width: 60,
      height: 60,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: isDark ? Colors.white.withValues(alpha: 0.04) : Colors.black.withValues(alpha: 0.03),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(30),
          onTap: () => _onKeypadTap(digit),
          child: Center(
            child: Text(
              digit,
              style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
            ),
          ),
        ),
      ),
    );
  }
}


