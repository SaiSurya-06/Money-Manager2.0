import '../../widgets/common/notifications_blocked_notice.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../providers/auth_provider.dart';
import '../../providers/accounts_provider.dart';
import '../../providers/transactions_provider.dart';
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
import '../../widgets/common/empty_state.dart';
import '../../widgets/common/glassmorphism_card.dart';
import '../../widgets/common/icon_tile.dart';
import '../../widgets/common/page_hero.dart';
import '../../widgets/common/toast_notification.dart';
import '../../core/backup/backup_service.dart';
import '../../core/backup/drive_backup.dart';
import '../../providers/restored_ledger.dart';
import '../../widgets/common/drive_outcome.dart';
import '../../core/services/data_eraser.dart';
import '../../providers/partner_sync_provider.dart';
import '../../core/localization/app_localizations.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common/glass_sheet.dart';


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
        ElevatedButton(onPressed: () => Navigator.pop(context, true), child: const Text('Change label')),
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
    DriveBackup.instance.refreshStatus();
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
        title: const Text('Delete Database?'),
        content: const Text(
          'This will permanently delete all profiles, PINs, transactions, budgets, savings goals, debts, '
          'reports, partner data and reminders on this device. Backups in your Google Drive are kept. '
          'This action is irreversible.\n\nAre you sure you want to proceed?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.expenseDark, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Proceed'),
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
      ...ledgerDerivedProviders,
    ]) {
      container.invalidate(provider);
    }
  }

  Future<void> _uninstallAppData() async {
    final choice = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Wipe & Uninstall Data'),
        content: const Text(
          'This will wipe all application profiles, transactions, and settings to simulate a complete uninstall.\n\n'
          'Would you like to back up your database (.db) to your local files first to avoid permanent data loss?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          TextButton(
            style: TextButton.styleFrom(foregroundColor: AppPalette.of(context).expense),
            onPressed: () {
              Navigator.pop(context, 'wipe');
            },
            child: const Text('Wipe Without Backup'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.expenseDark, foregroundColor: Colors.white),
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
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: text.titleSmall),
        Text(description, style: text.bodySmall),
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

    final picked = await showTimePicker(context: context, initialTime: initialTime);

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
    showGlassSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (context) {
        final text = Theme.of(context).textTheme;
        // Scrolls so every option stays reachable (the CSV note made the sheet taller than the screen).
        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Backup Options', style: text.titleLarge),
              const SizedBox(height: 4),
              Text(
                'Choose format and destination for backup',
                style: text.bodyMedium?.copyWith(color: AppPalette.of(context).muted),
              ),
              const SizedBox(height: 24),
              _buildBackupSection(context, 'sqlite', 'SQLite Database (.db)', 'Contains unencrypted financial data. Save it somewhere private.'),
              const SizedBox(height: 24),
              _buildBackupSection(context, 'json', 'JSON Database Export (.json)', 'Human-readable portable format.'),
              const SizedBox(height: 24),
              _buildBackupSection(context, 'csv', 'CSV Transaction Ledger (.csv)', 'Transactions only. Not included: accounts (types, opening balances, card settings), category splits, budgets. Split purchases are saved as one row. To move to a new phone, use SQLite or JSON.'),
            ],
          ),
        );
      },
    );
  }

  Widget _buildBackupSection(BuildContext context, String format, String title, String subtitle) {
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: text.titleSmall),
        const SizedBox(height: 4),
        Text(subtitle, style: text.bodySmall),
        const SizedBox(height: 12),
        Row(
          spacing: 8,
          children: [
            if (format == 'sqlite')
              _buildPlaceButton(
                onPressed: () => _performBackup(context, format, 'save'),
                icon: Icons.save_alt,
                label: 'Save File',
              ),
            _buildPlaceButton(
              onPressed: () => _performBackup(context, format, 'drive'),
              icon: Icons.cloud_upload_outlined,
              label: BackupService.instance.isSimulatedMode ? 'Local copy only' : 'Google Drive',
            ),
            _buildPlaceButton(
              onPressed: () => _performBackup(context, format, 'local'),
              icon: Icons.share,
              label: 'Share File',
            ),
          ],
        ),
      ],
    );
  }

  /// A place to save to or read from. The label stands under the icon, so three places fit side by side.
  Widget _buildPlaceButton({required VoidCallback onPressed, required IconData icon, required String label}) {
    return Expanded(
      child: OutlinedButton(
        style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12)),
        onPressed: onPressed,
        child: Column(
          children: [
            Icon(icon, size: 20),
            const SizedBox(height: 4),
            SizedBox(
              height: MediaQuery.textScalerOf(context).scale(20), // one line, so a label scaled down keeps the row even
              child: FittedBox(fit: BoxFit.scaleDown, child: Text(label)),
            ),
          ],
        ),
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
        if (format == 'sqlite' && !BackupService.instance.isSimulatedMode) {
          final outcome = DriveBackup.instance.status.value.connected
              ? await DriveBackup.instance.run(force: true)
              : await DriveBackup.instance.connect();
          if (mounted) await showDriveOutcome(this.context, outcome);
          return;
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

  static String _driveText(DriveBackupStatus drive) {
    if (!drive.connected) {
      return 'Connect once. Your data is then backed up to your Google Drive every day, and comes back when you connect on a new phone.';
    }
    final last = drive.lastBackup;
    return [
      if (drive.signInNeeded)
        'Backup has stopped. Tap to sign in to Google again.'
      else if (drive.failed)
        'The last backup did not work. The app tries again when you next open it.'
      else
        'Daily backup is on.',
      if (drive.email != null) 'Google account: ${drive.email}',
      if (last != null) 'Last backup: ${DateFormat('d MMM y, h:mm a').format(last)}',
    ].join('\n');
  }

  Future<void> _onDriveTile() async {
    final service = BackupService.instance;
    final drive = DriveBackup.instance;
    if (service.isSimulatedMode) {
      await service.signOut();
      if (!mounted) return;
      setState(() {});
      ToastNotification.show(context, 'Signed out of backup services.');
      return;
    }
    if (drive.status.value.connected && !drive.status.value.signInNeeded) {
      final backUp = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Google Drive'),
          content: const Text('Your data is backed up when you open or leave the app, if it changed. '
              'If you disconnect, the daily backup stops. The backups on your Drive stay there.'),
          actions: [
            TextButton(
              style: TextButton.styleFrom(foregroundColor: AppPalette.of(context).expense),
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Disconnect'),
            ),
            ElevatedButton(onPressed: () => Navigator.pop(context, true), child: const Text('Back up now')),
          ],
        ),
      );
      if (backUp == null || !mounted) return;
      if (backUp) {
        ToastNotification.show(context, 'Starting backup...');
        final outcome = await drive.run(force: true);
        if (mounted) await showDriveOutcome(context, outcome);
      } else {
        try {
          await drive.disconnect();
        } catch (_) {
          if (mounted) ToastNotification.show(context, 'Could not disconnect. Please try again.', isError: true);
          return;
        }
        if (mounted) ToastNotification.show(context, 'Google Drive is disconnected. The daily backup is off.');
      }
      return;
    }
    // Choosing a Google account can take longer than the app stays unlocked in the background.
    final outcome = await ref.read(authProvider.notifier).whilePickerOpen(drive.connect);
    if (!mounted) return;
    if (outcome != DriveOutcome.cancelled) return showDriveOutcome(context, outcome);
    final onDevice = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Connection Failed'),
        content: const Text(
          'Could not connect to Google Drive. You can keep copies on this device only instead.\n\n'
          'These copies are not an off-device backup: they are lost with the phone or a data wipe.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          ElevatedButton(
              onPressed: () => Navigator.pop(context, true), child: const Text('Keep copies on this device')),
        ],
      ),
    );
    if (onDevice != true || !mounted) return;
    setState(service.enableSimulatedMode);
    ToastNotification.show(context, 'Copies will stay on this device only.');
  }

  Future<void> _showRestoreOptionsSheet(BuildContext context) async {
    showGlassSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (context) {
        final text = Theme.of(context).textTheme;
        // Scrolls so every option stays reachable on small screens.
        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Restore Options', style: text.titleLarge),
              const SizedBox(height: 4),
              Text(
                'Select format and source to restore database',
                style: text.bodyMedium?.copyWith(color: AppPalette.of(context).muted),
              ),
              const SizedBox(height: 24),
              _buildRestoreSection(context, 'sqlite', 'SQLite Database (.db)', 'Overwrite current database with a DB backup.'),
              const SizedBox(height: 24),
              _buildRestoreSection(context, 'json', 'JSON Database Export (.json)', 'Restore database tables from a JSON backup.'),
              const SizedBox(height: 24),
              _buildRestoreSection(context, 'csv', 'CSV Transaction Ledger (.csv)', 'Replaces all transactions. Accounts that are not on this device are created only if you agree, starting at 0: use a SQLite or JSON backup to bring back their balances. Older CSV files cannot tell split parts apart, so their parts would count twice.'),
              const SizedBox(height: 16),
              Center(
                child: TextButton.icon(
                  onPressed: () => _performRestore(context, 'sqlite', 'previous'),
                  icon: const Icon(Icons.undo, size: 20),
                  label: const Text('Undo last restore'),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildRestoreSection(BuildContext context, String format, String title, String subtitle) {
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: text.titleSmall),
        const SizedBox(height: 4),
        Text(subtitle, style: text.bodySmall),
        const SizedBox(height: 12),
        Row(
          spacing: 8,
          children: [
            _buildPlaceButton(
              onPressed: () => _performRestore(context, format, 'drive'),
              icon: Icons.cloud_download_outlined,
              label: 'Google Drive',
            ),
            _buildPlaceButton(
              onPressed: () => _performRestore(context, format, 'local'),
              icon: Icons.folder_open,
              label: 'Browse File',
            ),
          ],
        ),
      ],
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
          ElevatedButton(onPressed: () => Navigator.pop(context, true), child: const Text('Replace')),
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
          ElevatedButton(onPressed: () => Navigator.pop(context, true), child: const Text('Create and restore')),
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
        result = format == 'sqlite' && !BackupService.instance.isSimulatedMode
            ? await DriveBackup.instance.restoreNewest()
            : await BackupService.instance.restoreFromGoogleDriveWithResult(format, confirmNewAccounts: _confirmNewAccounts);
      }

      if (mounted) {
        if (result.success) {
          reloadRestoredLedger(ProviderScope.containerOf(context, listen: false));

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
      return const Scaffold(
        backgroundColor: Colors.transparent,
        body: Center(child: CircularProgressIndicator()),
      );
    }

    final text = Theme.of(context).textTheme;
    final palette = AppPalette.of(context);
    final hasUnsavedChanges = _isEditingName && _nameController.text.trim() != profile.name;

    return PopScope(
      canPop: !hasUnsavedChanges,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return;
        final discard = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Unsaved Changes'),
            content: const Text('You have unsaved changes in your profile name. Do you want to discard them?'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Cancel'),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(backgroundColor: AppColors.expenseDark, foregroundColor: Colors.white),
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Discard'),
              ),
            ],
          ),
        );
        if (discard == true && mounted && context.mounted) {
          Navigator.pop(context);
        }
      },
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          flexibleSpace: const GlassBar(),
          title: Text('settings'.tr(ref)),
        ),
        body: SingleChildScrollView(
          clipBehavior: Clip.none, // the hero and what scrolls up are seen through the bar
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Profile Section
              PageHero(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Profile Details', style: text.labelMedium),
                    const SizedBox(height: 4),
                    Row(
                      children: _isEditingName
                          ? [
                              Expanded(
                                child: TextFormField(
                                  controller: _nameController,
                                  keyboardType: TextInputType.name,
                                  textCapitalization: TextCapitalization.words,
                                  decoration: const InputDecoration(
                                    contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              IconButton(
                                tooltip: 'Confirm',
                                onPressed: _updateName,
                                icon: Icon(Icons.check, color: palette.gold),
                              ),
                              IconButton(
                                tooltip: 'Close',
                                onPressed: () {
                                  setState(() {
                                    _nameController.text = profile.name;
                                    _isEditingName = false;
                                  });
                                },
                                icon: const Icon(Icons.close),
                              ),
                            ]
                          : [
                              Flexible(child: Text(profile.name, style: text.headlineMedium)),
                              IconButton(
                                tooltip: 'Edit',
                                onPressed: () => setState(() => _isEditingName = true),
                                icon: Icon(Icons.edit, size: 20, color: palette.gold),
                              ),
                            ],
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Regional Settings Section
                    Text('Regional & Theme', style: text.titleMedium),
                    const SizedBox(height: 8),
                    GlassmorphismCard(
                      padding: EdgeInsets.zero,
                      child: Column(
                        children: [
                          // Currency selection dialog trigger button (with search filter inside selection)
                          ListTile(
                            leading: const IconTile(Icons.payments_outlined),
                            title: Text('preferred_currency'.tr(ref)),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  profile.preferredCurrency,
                                  style: text.titleSmall?.copyWith(color: palette.gold),
                                ),
                                Icon(Icons.arrow_drop_down, color: palette.gold),
                              ],
                            ),
                            onTap: () => _showCurrencyPickerDialog(context, profile.preferredCurrency),
                          ),
                          const Divider(height: 1, indent: 72),

                          // Dark mode toggle
                          SwitchListTile(
                            value: profile.themePreference == 'dark',
                            secondary: _switchIcon(Icons.dark_mode_outlined, on: profile.themePreference == 'dark'),
                            title: Text('dark_mode'.tr(ref)),
                            onChanged: _updateTheme,
                          ),
                          if (languagePickerEnabled) ...[
                            const Divider(height: 1, indent: 72),

                            // Language dropdown
                            ListTile(
                              leading: const IconTile(Icons.language),
                              title: Text('language'.tr(ref)),
                              trailing: DropdownButton<String>(
                                value: ref.watch(localeProvider),
                                underline: const SizedBox(),
                                iconEnabledColor: palette.gold,
                                style: text.dropdown,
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
                        ],
                      ),
                    ),
                    const SizedBox(height: 24),

                    // Security & Auth Section
                    Text('security_biometrics'.tr(ref), style: text.titleMedium),
                    const SizedBox(height: 8),
                    GlassmorphismCard(
                      padding: EdgeInsets.zero,
                      child: Column(
                        children: [
                          SwitchListTile(
                            value: profile.biometricEnabled,
                            secondary: _switchIcon(Icons.fingerprint, on: profile.biometricEnabled),
                            title: Text('biometric_login'.tr(ref)),
                            subtitle: const Text(
                              'Verify fingerprint or face recognition upon opening the application.',
                            ),
                            onChanged: _updateBiometric,
                          ),
                          const Divider(height: 1, indent: 72),
                          SwitchListTile(
                            value: _widgetHidden,
                            secondary: _switchIcon(Icons.visibility_off_outlined, on: _widgetHidden),
                            title: const Text('Hide figures on home screen widget'),
                            subtitle: const Text(
                              "Keeps today's spend off the widget, which stays visible while the app is locked.",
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
                        ],
                      ),
                    ),
                    const SizedBox(height: 24),

                    // Backup & Restore Section
                    Text('database_backup'.tr(ref), style: text.titleMedium),
                    const SizedBox(height: 8),
                    GlassmorphismCard(
                      padding: EdgeInsets.zero,
                      child: Column(
                        children: [
                          ListTile(
                            leading: const IconTile(Icons.upload),
                            title: Text('backup_database'.tr(ref)),
                            subtitle: const Text(
                              'Backup your data as JSON, SQLite DB, or CSV ledger to Google Drive or Local Storage.',
                            ),
                            onTap: () => _showBackupOptionsSheet(context),
                          ),
                          const Divider(height: 1, indent: 72),
                          ListTile(
                            leading: const IconTile(Icons.download),
                            title: Text('restore_database'.tr(ref)),
                            subtitle: const Text('Restore database from Google Drive or Local Storage backup.'),
                            onTap: () => _showRestoreOptionsSheet(context),
                          ),
                          const Divider(height: 1, indent: 72),
                          ValueListenableBuilder(
                            valueListenable: DriveBackup.instance.status,
                            builder: (context, drive, _) {
                              final driveOn = drive.connected && !drive.signInNeeded;
                              return ListTile(
                                // Only a real Google sign-in earns the green cloud (audit v2 No. 26).
                                leading: IconTile(
                                  driveOn
                                      ? (drive.failed ? Icons.warning_amber_outlined : Icons.cloud_done_outlined)
                                      : (BackupService.instance.isSimulatedMode
                                          ? Icons.phone_android
                                          : Icons.cloud_off_outlined),
                                  color: driveOn
                                      ? (drive.failed ? palette.gold : palette.income)
                                      : (BackupService.instance.isSimulatedMode ? palette.gold : palette.muted),
                                ),
                                title: Text(
                                  BackupService.instance.isSimulatedMode ? 'Local copy only' : 'Google Drive Connection',
                                ),
                                subtitle: Text(
                                  BackupService.instance.isSimulatedMode
                                      ? 'Copies stay on this device. This is not a cloud backup.'
                                      : _driveText(drive),
                                ),
                                onTap: _onDriveTile,
                              );
                            },
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                    GlassmorphismCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(Icons.info_outline, color: palette.gold, size: 20),
                              const SizedBox(width: 8),
                              Expanded(child: Text('Backup & Restore Formats Info', style: text.titleSmall)),
                            ],
                          ),
                          const SizedBox(height: 16),
                          _buildFormatInfoItem(
                            'SQLite Database (.db)',
                            'A complete binary snapshot of the application state. Restoring from SQLite replaces all data including user profiles, settings, categories, and logs. Recommended for full device transfers.',
                          ),
                          const SizedBox(height: 16),
                          _buildFormatInfoItem(
                            'JSON Export (.json)',
                            'A portable, human-readable file containing structured tables of your accounts, transactions, budgets, categories, and goals. Best format for backing up and restoring between different versions.',
                          ),
                          const SizedBox(height: 16),
                          _buildFormatInfoItem(
                            'CSV Transaction Ledger (.csv)',
                            'A comma-separated plain text file containing only the transaction ledger entries (date, amount, category, account, note). It cannot rebuild accounts, so restore it on a device that already has them. Easy to open in Excel, Google Sheets, or Numbers.',
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 24),

                    // Reminders Section
                    Text('Daily Log Reminders', style: text.titleMedium),
                    const SizedBox(height: 8),
                    GlassmorphismCard(
                      padding: EdgeInsets.zero,
                      child: Column(
                        children: [
                          SwitchListTile(
                            value: profile.reminderEnabled,
                            secondary: _switchIcon(Icons.notifications_outlined, on: profile.reminderEnabled),
                            title: const Text('Daily Reminder Notification'),
                            subtitle: const Text('Sends a notification reminding you to log daily transactions.'),
                            onChanged: _updateReminderToggle,
                          ),
                          if (profile.reminderEnabled) ...[
                            const Divider(height: 1, indent: 72),
                            ListTile(
                              leading: const IconTile(Icons.schedule),
                              title: const Text('Reminder Time'),
                              trailing: Text(
                                DateHelpers.formatTime(profile.reminderTime),
                                style: text.titleSmall?.copyWith(color: palette.gold),
                              ),
                              onTap: _selectReminderTime,
                            ),
                          ],
                        ],
                      ),
                    ),
                    if (profile.reminderEnabled)
                      const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 16),
                        child: NotificationsBlockedNotice(),
                      ),
                    const SizedBox(height: 24),

                    // Switch User Profile Button (always show to allow adding new profiles)
                    if (ref.watch(authProvider).profiles.isNotEmpty) ...[
                      GlassmorphismCard(
                        padding: EdgeInsets.zero,
                        child: Column(
                          children: [
                            ListTile(
                              leading: const IconTile(Icons.people),
                              title: const Text('Switch User Profile'),
                              onTap: () {
                                ref.read(authProvider.notifier).showSelector();
                                ToastNotification.show(context, 'Switching profile...');
                              },
                            ),
                            const Divider(height: 1, indent: 72),
                            ListTile(
                              leading: const IconTile(Icons.person_add_alt),
                              title: const Text('Add PIN Profile'),
                              onTap: _addProfile,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 8),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: Text(
                          'Profiles are extra PINs. All of them open the same accounts and transactions.',
                          style: text.bodySmall,
                        ),
                      ),
                      const SizedBox(height: 24),
                    ],

                    // App Logout Button
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                      onPressed: () {
                        ref.read(authProvider.notifier).logout();
                        ToastNotification.show(context, 'Logged out successfully.');
                      },
                      icon: const Icon(Icons.logout, size: 20),
                      label: const Text('Log Out / Lock Session'),
                    ),
                    const SizedBox(height: 24),

                    // Danger Zone
                    Text('Danger Zone', style: text.titleMedium?.copyWith(color: palette.expense)),
                    const SizedBox(height: 8),
                    GlassmorphismCard(
                      padding: EdgeInsets.zero,
                      child: Column(
                        children: [
                          ListTile(
                            leading: IconTile(Icons.delete_forever, color: palette.expense),
                            title: Text(
                              'Delete Database',
                              style: text.titleSmall?.copyWith(color: palette.expense),
                            ),
                            subtitle: const Text(
                              'Permanently wipe all profiles, accounts, transactions, and settings. This cannot be undone.',
                            ),
                            onTap: _confirmDeleteDatabase,
                          ),
                          const Divider(height: 1, indent: 72),
                          ListTile(
                            leading: IconTile(Icons.phonelink_erase, color: palette.expense),
                            title: Text(
                              'Wipe & Uninstall App Data',
                              style: text.titleSmall?.copyWith(color: palette.expense),
                            ),
                            subtitle: const Text(
                              'Wipe all application data to simulate an uninstall, with an option to backup your SQLite database file first.',
                            ),
                            onTap: _uninstallAppData,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// The tile in front of a switch is lit while the switch is on.
  Widget _switchIcon(IconData icon, {required bool on}) =>
      IconTile(icon, color: on ? null : AppPalette.of(context).muted);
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
    return AlertDialog(
      title: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Select Currency'),
          const SizedBox(height: 16),
          TextField(
            controller: _searchController,
            textCapitalization: TextCapitalization.characters,
            decoration: InputDecoration(
              hintText: 'Search currency...',
              prefixIcon: const Icon(Icons.search),
              suffixIcon: _searchController.text.isNotEmpty
                  ? IconButton(
                      tooltip: 'Clear',
                      icon: const Icon(Icons.clear),
                      onPressed: () => _searchController.clear(),
                    )
                  : null,
              contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: double.maxFinite,
        height: 300,
        child: _filteredCurrencies.isEmpty
            ? const EmptyState('No currencies match your search.')
            // Its own Material, so the tint of the chosen row stays inside the list while it scrolls.
            : Material(
                type: MaterialType.transparency,
                clipBehavior: Clip.hardEdge,
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: _filteredCurrencies.length,
                  itemBuilder: (context, index) {
                    final curr = _filteredCurrencies[index];
                    final isSelected = curr == widget.initialCurrency;
                    return ListTile(
                      selected: isSelected,
                      title: Text(curr),
                      trailing: isSelected ? const Icon(Icons.check) : null,
                      onTap: () => Navigator.pop(context, curr),
                    );
                  },
                ),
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
    final text = Theme.of(context).textTheme;
    final palette = AppPalette.of(context);
    return AlertDialog(
      scrollable: true,
      titlePadding: const EdgeInsets.fromLTRB(24, 16, 12, 0),
      contentPadding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
      title: Row(
        children: [
          const Expanded(child: Text('Verify security PIN')),
          IconButton(
            tooltip: 'Close',
            icon: const Icon(Icons.close),
            onPressed: () => Navigator.pop(context),
          ),
        ],
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(widget.message, style: text.bodyMedium?.copyWith(color: palette.muted)),
          const SizedBox(height: 24),

          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const SizedBox(width: 48), // balances the eye, so the dots stand over the middle key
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
                onPressed: () => setState(() => _obscurePin = !_obscurePin),
              ),
            ],
          ),

          if (_errorMessage != null) ...[
            const SizedBox(height: 8),
            Text(
              _errorMessage!,
              textAlign: TextAlign.center,
              style: text.bodyMedium?.copyWith(color: palette.expense),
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
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  _buildKeypadButton('4'),
                  _buildKeypadButton('5'),
                  _buildKeypadButton('6'),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  _buildKeypadButton('7'),
                  _buildKeypadButton('8'),
                  _buildKeypadButton('9'),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  const SizedBox(width: 64),
                  _buildKeypadButton('0'),
                  SizedBox.square(
                    dimension: 64,
                    child: IconButton(
                      onPressed: _onBackspace,
                      tooltip: MaterialLocalizations.of(context).deleteButtonTooltip,
                      icon: Icon(Icons.backspace_outlined, color: palette.muted),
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
    return Material(
      color: AppPalette.of(context).well,
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: () => _onKeypadTap(digit),
        child: SizedBox.square(
          dimension: 64,
          child: Center(child: Text(digit, style: Theme.of(context).textTheme.headlineMedium)),
        ),
      ),
    );
  }
}
