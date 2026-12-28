import 'widgets/invite_secret_gate.dart';
import 'widgets/join_consent.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:intl/intl.dart';
import '../../core/utils/motion.dart';

import '../../core/finance/partner_filter.dart';
import '../../providers/partner_sync_provider.dart';
import '../../widgets/common/glassmorphism_card.dart';
import '../../widgets/common/toast_notification.dart';
import '../../core/utils/currency_formatter.dart';
import '../accounts/account_card.dart';
import '../transactions/transaction_list_item.dart';
import '../../core/utils/share_code_encoder.dart';
import '../../models/transaction.dart';
import 'widgets/partner_credit_card_usage_card.dart';
import 'widgets/partner_filter_button.dart';
import '../../theme/app_theme.dart';
import '../../widgets/common/empty_state.dart';
import '../../widgets/common/glass_sheet.dart';
import '../../widgets/common/icon_tile.dart';
import '../../widgets/common/month_row.dart';
import '../../widgets/common/notice.dart';
import '../../widgets/common/page_hero.dart';
import '../../widgets/common/segment_track.dart';

class PartnersPage extends ConsumerStatefulWidget {
  const PartnersPage({super.key});

  @override
  ConsumerState<PartnersPage> createState() => _PartnersPageState();
}

class _PartnersPageState extends ConsumerState<PartnersPage> with SingleTickerProviderStateMixin {
  int _onboardingTabIndex = 0; // 0 = Host, 1 = Join
  int _dashboardTabIndex = 0; // 0 = Accounts, 1 = Ledger

  final TextEditingController _urlController = TextEditingController();
  final TextEditingController _joinCodeController = TextEditingController();
  final TextEditingController _searchController = TextEditingController();

  bool _isTestingConnection = false;
  bool _isHosting = false;
  bool _hostingFailed = false;
  bool _testingSuccess = false;
  String? _generatedInviteCode;
  String _searchQuery = '';
  PartnerFilter _filter = const PartnerFilter();

  late AnimationController _syncIconController;

  @override
  void initState() {
    super.initState();
    _syncIconController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 1),
    );
  }

  @override
  void dispose() {
    _urlController.dispose();
    _joinCodeController.dispose();
    _searchController.dispose();
    _syncIconController.dispose();
    super.dispose();
  }

  Future<void> _copyScript() async {
    try {
      final script = await rootBundle.loadString('assets/gas_sync_template.js');
      await Clipboard.setData(ClipboardData(text: script));
      if (mounted) {
        ToastNotification.show(context, 'Apps Script template copied to clipboard!');
      }
    } catch (e) {
      if (mounted) {
        ToastNotification.show(context, 'Could not load the Apps Script template. Use the repository deployment guide.', isError: true);
      }
    }
  }

  Future<void> _testConnection() async {
    final url = _urlController.text.trim();
    if (url.isEmpty) {
      ToastNotification.show(context, 'Please input your Web App URL.', isError: true);
      return;
    }

    setState(() {
      _isTestingConnection = true;
      _testingSuccess = false;
    });

    final success = await ref.read(partnerSyncProvider.notifier).testConnection(url);
    if (!mounted) return;

    setState(() {
      _isTestingConnection = false;
      _testingSuccess = success;
    });

    if (success) {
      ToastNotification.show(context, 'Connection successful! Web App is active.');
    } else {
      final error = ref.read(partnerSyncProvider).errorMessage ??
          'Connection failed. Please check the URL and script deployment.';
      ToastNotification.show(context, error, isError: true);
    }
  }

  Future<void> _startHosting() async {
    final url = _urlController.text.trim();
    if (url.isEmpty) {
      ToastNotification.show(context, 'Please enter the Web App URL first.', isError: true);
      return;
    }

    setState(() => _isHosting = true);
    final code = await ref.read(partnerSyncProvider.notifier).generateInviteCode(url);
    if (!mounted) return;
    setState(() {
      _isHosting = false;
      _hostingFailed = code == null;
    });
    if (code == null) {
      final error = ref.read(partnerSyncProvider).errorMessage;
      ToastNotification.show(
        context,
        error ?? 'Could not create the room. Please try again.',
        isError: true,
      );
      return;
    }

    setState(() {
      _generatedInviteCode = code;
    });
    ToastNotification.show(context, 'Room generated successfully! Share the invitation.');
  }

  Future<void> _joinRoom() async {
    final code = _joinCodeController.text.trim();
    if (code.isEmpty) {
      ToastNotification.show(context, 'Please paste the invitation code.', isError: true);
      return;
    }

    final disclosure = InviteDisclosure.from(code);
    if (disclosure == null) {
      ToastNotification.show(context, 'This invitation code could not be read.', isError: true);
      return;
    }
    if (!await confirmJoin(context, disclosure) || !mounted) return;

    final success = await ref.read(partnerSyncProvider.notifier).joinWithInviteCode(code);
    if (!mounted) return;
    if (success) {
      if (mounted) {
        ToastNotification.show(context, 'Successfully joined and synchronized partner room!');
      }
    } else {
      final error = ref.read(partnerSyncProvider).errorMessage ?? 'Failed to connect. Please try again.';
      ToastNotification.show(context, error, isError: true);
    }
  }

  Future<void> _scanQrCode() async {
    final status = await Permission.camera.request();
    if (status != PermissionStatus.granted) {
      if (mounted) {
        ToastNotification.show(context, 'Camera permission is required to scan QR codes.', isError: true);
      }
      return;
    }

    if (!mounted) return;
    final scan = FirstScan();
    final code = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      clipBehavior: Clip.antiAlias, // the sheet's round corners, also over the camera picture
      backgroundColor: Colors.black,
      builder: (context) {
        return Scaffold(
          backgroundColor: Colors.black,
          appBar: AppBar(
            backgroundColor: Colors.black,
            title: const Text('Scan QR Code', style: TextStyle(color: Colors.white)),
            leading: IconButton(tooltip: 'Close', 
              icon: const Icon(Icons.close, color: Colors.white),
              onPressed: () => Navigator.pop(context),
            ),
          ),
          body: MobileScanner(
            onDetect: (capture) {
              final value = scan.take(capture.barcodes.map((b) => b.rawValue));
              if (value != null) Navigator.pop(context, value);
            },
          ),
        );
      },
    );

    if (code != null && code.isNotEmpty) {
      _joinCodeController.text = code;
      setState(() {});
      _joinRoom();
    }
  }

  Future<void> _manualSync() async {
    _syncIconController.repeat();
    final success = await ref.read(partnerSyncProvider.notifier).syncNow();
    if (!mounted) return;
    _syncIconController.stop();

    if (success) {
      ToastNotification.show(context, ref.read(partnerSyncProvider).syncStatusMessage ?? 'Data synced successfully.');
    } else {
      final error = ref.read(partnerSyncProvider).errorMessage ?? 'Sync failed.';
      ToastNotification.show(context, error, isError: true);
    }
  }

  Future<void> _disconnect() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Disconnect Sharing?'),
        content: const Text('This will delete the partner connection and clear cached partner data from this device. Your local data will remain unaffected.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.expenseDark, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Disconnect'),
          ),
        ],
      ),
    );

    if (confirm == true) {
      await ref.read(partnerSyncProvider.notifier).disconnect();
      if (!mounted) return;
      setState(() {
        _generatedInviteCode = null;
        _urlController.clear();
        _joinCodeController.clear();
        _filter = const PartnerFilter(); // not for the next partner
      });
      ToastNotification.show(context, 'Disconnected.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final syncState = ref.watch(partnerSyncProvider);
    // Once linked, the hero stays in place, or brings the bar's glass where it does not.
    final standing = syncState.isConnected && !_waitsForPartner(syncState) && syncState.lastSyncTime != null;
    final layout = syncState.isConnected ? _buildActiveLayout(syncState) : _buildOnboardingLayout();

    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        flexibleSpace: standing ? null : const GlassBar(),
        title: const Text('Partner Sharing'),
        leading: IconButton(tooltip: 'Back', 
          icon: const Icon(Icons.arrow_back),
          onPressed: () => context.pop(),
        ),
      ),
      body: TweenAnimationBuilder<double>(
        tween: Tween<double>(begin: 0.0, end: 1.0),
        duration: entranceDuration(context),
        curve: Curves.easeOutQuart,
        builder: (context, value, child) => Opacity(opacity: value, child: child),
        child: standing ? layout : SafeArea(bottom: false, child: layout),
      ),
    );
  }

  bool _waitsForPartner(PartnerSyncState syncState) =>
      syncState.mySlot == 'A' && syncState.partnerName == 'Waiting...';

  Widget _buildOnboardingLayout() {
    final text = Theme.of(context).textTheme;
    final palette = AppPalette.of(context);
    return SingleChildScrollView(
      clipBehavior: Clip.none, // so the hero is also painted behind the app bar
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          PageHero(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Share Finances Safely', style: text.headlineMedium),
                const SizedBox(height: 8),
                Text(
                  'Track joint transactions, account balances, and credit card pending payments with your partner in real-time. Only one person does the spreadsheet setup!',
                  style: text.bodyMedium?.copyWith(color: palette.muted),
                ),
              ],
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 24 + MediaQuery.paddingOf(context).bottom),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Data Sharing & Security Diagram Card
                _buildSecurityDiagram(),
                const SizedBox(height: 24),

                SegmentTrack([
                  for (final (index, label) in const ['Set Up as Host', 'Join with Code'].indexed)
                    (
                      label: label,
                      selected: index == _onboardingTabIndex,
                      onTap: () => setState(() => _onboardingTabIndex = index),
                      color: null,
                    ),
                ]),
                const SizedBox(height: 24),

                // Tab content
                _onboardingTabIndex == 0 ? _buildHostSetupTab() : _buildJoinTab(),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHostSetupTab() {
    final text = Theme.of(context).textTheme;
    final palette = AppPalette.of(context);
    final instruction = text.bodyMedium?.copyWith(color: palette.muted);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('1. Deploy Apps Script (Google Sheets)', style: text.titleSmall),
        const SizedBox(height: 4),
        Text(
          'Create a blank Google Sheet, click Extensions → Apps Script, delete any placeholder code, and paste our script template below.',
          style: instruction,
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: _copyScript,
          icon: const Icon(Icons.copy_rounded, size: 18),
          label: const Text('Copy Script Template'),
        ),
        const SizedBox(height: 24),

        Text('2. Deploy as Web App', style: text.titleSmall),
        const SizedBox(height: 4),
        Text(
          'In Apps Script, click Deploy → New Deployment.\n• Select type: Web App\n• Execute as: Me (your email)\n• Who has access: Anyone\nFor a new sheet, run initializePartnerSharing from the Apps Script editor and approve spreadsheet access before deploying.\nCopy the Web App URL generated at the end.',
          style: instruction,
        ),
        const SizedBox(height: 24),

        Text('3. Link to Money Manager', style: text.titleSmall),
        const SizedBox(height: 12),
        TextField(
          controller: _urlController,
          enabled: !_isHosting,
          onChanged: (val) => setState(() {
            _testingSuccess = false;
            _hostingFailed = false;
          }),
          decoration: InputDecoration(
            hintText: 'https://script.google.com/macros/s/.../exec',
            hintStyle: instruction,
            hintMaxLines: _urlController.text.isEmpty ? 2 : 1, // a hidden hint keeps its height
            prefixIcon: const Icon(Icons.link),
            suffixIcon: _testingSuccess
                ? Icon(Icons.check_circle_rounded, color: palette.income)
                : null,
          ),
        ),
        const SizedBox(height: 16),
        OutlinedButton(
          onPressed: _isTestingConnection || _isHosting ? null : _testConnection,
          child: _isTestingConnection
              ? const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    strokeAlign: CircularProgressIndicator.strokeAlignInside,
                  ),
                )
              : const Text('Verify Connection'),
        ),
        const SizedBox(height: 8),
        ElevatedButton(
          onPressed: _testingSuccess && !_isHosting ? _startHosting : null,
          child: Text(_isHosting
              ? 'Setting up…'
              : _hostingFailed ? 'Retry Hosting' : 'Start Hosting'),
        ),
      ],
    );
  }

  Widget _buildJoinTab() {
    final text = Theme.of(context).textTheme;
    final palette = AppPalette.of(context);
    // Three lines of text: this much below an icon keeps it beside the first one.
    final belowFirstLine = EdgeInsets.only(bottom: MediaQuery.textScalerOf(context).scale(16) * 3);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Connect to Shared Sheets', style: text.titleSmall),
        const SizedBox(height: 4),
        Text(
          'Paste the Room Invitation code shared by your partner below. This will automatically resolve their spreadsheet URL and join the room.',
          style: text.bodyMedium?.copyWith(color: palette.muted),
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _joinCodeController,
          maxLines: 3,
          onChanged: (val) => setState(() {}),
          decoration: InputDecoration(
            hintText: 'Paste invite code here...',
            prefixIcon: Padding(
              padding: belowFirstLine,
              child: const Icon(Icons.vpn_key),
            ),
            suffixIcon: Padding(
              padding: belowFirstLine,
              child: IconButton(
                icon: Icon(Icons.qr_code_scanner, color: palette.gold),
                onPressed: _scanQrCode,
                tooltip: 'Scan QR Code',
              ),
            ),
          ),
        ),
        const SizedBox(height: 16),
        ElevatedButton(
          onPressed: _joinCodeController.text.isNotEmpty ? _joinRoom : null,
          child: const Text('Connect & Sync'),
        ),
      ],
    );
  }

  Widget _buildActiveLayout(PartnerSyncState syncState) {
    final text = Theme.of(context).textTheme;
    final palette = AppPalette.of(context);
    // If hosting and partner has not joined yet, show the onboarding room info
    if (_waitsForPartner(syncState)) {
      if (syncState.isSyncing) {
        return SingleChildScrollView(
          clipBehavior: Clip.none,
          child: PageHero(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const IconTile(Icons.link_rounded),
                const SizedBox(height: 16),
                Text('Linking with your partner', style: text.headlineMedium),
                const SizedBox(height: 16),
                LinearProgressIndicator(
                  value: syncState.syncProgress > 0 ? syncState.syncProgress : null,
                  semanticsLabel: 'Partner linking progress',
                  borderRadius: BorderRadius.circular(4),
                ),
                const SizedBox(height: 8),
                Text(
                  syncState.syncStatusMessage ?? 'Connecting…',
                  style: text.bodyMedium?.copyWith(color: palette.muted),
                ),
              ],
            ),
          ),
        );
      }
      final localInviteCode = _generatedInviteCode ?? 
          ShareCodeEncoder.encode({
            'url': syncState.webAppUrl,
            'room': syncState.roomCode,
            'slot': 'A',
            if (syncState.syncPassword != null) 'password': syncState.syncPassword,
            if (syncState.syncSalt != null) 'salt': syncState.syncSalt,
          });

      return SingleChildScrollView(
        clipBehavior: Clip.none,
        child: Column(
          children: [
            PageHero(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  IconTile(Icons.cloud_done_rounded, color: palette.income),
                  const SizedBox(height: 16),
                  Text('Room Connection Ready! 🚀', style: text.headlineMedium),
                  const SizedBox(height: 8),
                  Text(
                    'Your sync server is online. Ask your partner to open the app, tap Join Room, and scan/paste the details below.',
                    style: text.bodyMedium?.copyWith(color: palette.muted),
                  ),
                ],
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 24 + MediaQuery.paddingOf(context).bottom),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  InviteSecretGate(child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // QR Code Card: a camera needs it black on white, whatever the theme
                      Center(
                        child: Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(16),
                          ),
                          child: QrImageView(
                            data: localInviteCode,
                            version: QrVersions.auto,
                            size: 180.0,
                            backgroundColor: Colors.white,
                            eyeStyle: const QrEyeStyle(
                              eyeShape: QrEyeShape.square,
                              color: Colors.black,
                            ),
                            dataModuleStyle: const QrDataModuleStyle(
                              dataModuleShape: QrDataModuleShape.square,
                              color: Colors.black,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),

                      // Short/Long Invite code copy
                      GlassmorphismCard(
                        padding: EdgeInsets.zero,
                        child: InkWell(
                          onTap: () {
                            Clipboard.setData(ClipboardData(text: localInviteCode));
                            ToastNotification.show(context, 'Invite Code copied to clipboard.');
                          },
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Row(
                              children: [
                                Icon(Icons.copy_rounded, size: 20, color: palette.gold),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text('Invite Code', style: text.labelMedium),
                                      const SizedBox(height: 4),
                                      Text(
                                        localInviteCode,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: text.bodyMedium,
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),

                      ElevatedButton.icon(
                        onPressed: () {
                          Share.share(localInviteCode, subject: 'Join my Money Manager Room');
                        },
                        icon: const Icon(Icons.share),
                        label: const Text('Share Code'),
                      ),
                    ],
                  )),
                  const SizedBox(height: 24),

                  // Waiting indicator — host is idle, no sync button shown
                  GlassmorphismCard(
                    child: Row(
                      children: [
                        TweenAnimationBuilder<double>(
                          tween: Tween(begin: 0.4, end: 1.0),
                          duration: const Duration(milliseconds: 800),
                          curve: Curves.easeInOut,
                          onEnd: () => setState(() {}),
                          builder: (context, val, _) => Opacity(
                            opacity: val,
                            child: _dot(palette.gold),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(syncState.isSyncing ? (syncState.syncStatusMessage ?? 'Preparing data') :
                                  syncState.errorMessage != null ? 'Retry required' : 'Upload verified',
                                style: text.titleSmall),
                              const SizedBox(height: 4),
                              Text('Waiting for your partner to open the app and paste the invite code...',
                                style: text.bodySmall),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),

                  if (syncState.errorMessage != null) ...[
                    const SizedBox(height: 8),
                    _syncError(syncState),
                  ],
                  if (syncState.errorMessage != null && !syncState.isSyncing) ...[
                    const SizedBox(height: 8),
                    OutlinedButton(onPressed: _manualSync, child: const Text('Retry Sync')),
                  ],
                  const SizedBox(height: 24),
                  Center(child: _disconnectRoomButton(syncState)),
                ],
              ),
            ),
          ],
        ),
      );
    }

    if (syncState.lastSyncTime == null) {
      return SingleChildScrollView(
        clipBehavior: Clip.none,
        child: Column(
          children: [
            PageHero(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    syncState.syncStatusMessage ?? 'Connected · Initial Sync Pending',
                    style: text.headlineMedium,
                  ),
                  if (syncState.isSyncing) ...[
                    const SizedBox(height: 16),
                    LinearProgressIndicator(borderRadius: BorderRadius.circular(4)),
                  ],
                ],
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 24 + MediaQuery.paddingOf(context).bottom),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (syncState.errorMessage != null) ...[
                    _syncError(syncState),
                    const SizedBox(height: 16),
                  ],
                  ElevatedButton(
                    onPressed: syncState.isSyncing ? null : _manualSync,
                    child: const Text('Retry Sync'),
                  ),
                  const SizedBox(height: 24),
                  Center(child: _disconnectRoomButton(syncState)),
                ],
              ),
            ),
          ],
        ),
      );
    }

    // Otherwise, we are fully connected and have partner info
    return StandingHero(
      // The link and the tabs stay in place while the open tab scrolls: together they are the hero.
      hero: PageHero(
        padding: const EdgeInsets.fromLTRB(16, 0, 4, 8), // the last icon's own padding makes up the margin
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Sync Status Bar
            Row(
              children: [
                _dot(syncState.isSyncing ? palette.gold : palette.income),
                const SizedBox(width: 8),
                Expanded(
                  // A long name shrinks a little, then takes a second line: whatever this part takes, the open tab loses.
                  child: LayoutBuilder(
                    builder: (context, room) => FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: ConstrainedBox(
                        constraints: BoxConstraints(maxWidth: room.maxWidth * 1.4),
                        child: Text(
                          syncState.isSyncing
                              ? 'Syncing...'
                              : 'Linked with ${(syncState.partnerName == "Connecting..." || syncState.partnerName == "Waiting...") ? "Partner" : syncState.partnerName}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: text.headlineMedium,
                        ),
                      ),
                    ),
                  ),
                ),
                IconButton(
                  icon: RotationTransition(
                    turns: _syncIconController,
                    child: const Icon(Icons.sync),
                  ),
                  tooltip: 'Sync',
                  color: palette.gold,
                  onPressed: syncState.isSyncing ? null : _manualSync,
                ),
                IconButton(
                  icon: const Icon(Icons.power_settings_new),
                  tooltip: 'Disconnect',
                  color: palette.muted,
                  onPressed: _disconnect,
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.only(top: 8, right: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (syncState.isSyncing) ...[
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            syncState.syncStatusMessage ?? 'Syncing shared ledger...',
                            style: text.bodyMedium?.copyWith(color: palette.muted),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text('${(syncState.syncProgress * 100).toInt()}%', style: text.titleSmall),
                      ],
                    ),
                    const SizedBox(height: 8),
                    TweenAnimationBuilder<double>(
                      duration: const Duration(milliseconds: 300),
                      curve: Curves.easeInOut,
                      tween: Tween<double>(
                        begin: 0.0,
                        end: syncState.syncProgress,
                      ),
                      builder: (context, value, child) =>
                          LinearProgressIndicator(value: value, borderRadius: BorderRadius.circular(4)),
                    ),
                    const SizedBox(height: 16),
                  ],

                  // Sticky Note: Manual Sync Reminder
                  const Notice(
                    icon: Icons.info_outline,
                    child: Text('Auto-sync is paused. Tap the 🔄 icon above to manually sync with your partner.'),
                  ),
                  const SizedBox(height: 16),

                  // Tab Selector for Dashboard
                  SegmentTrack([
                    for (final (index, label) in const ['Accounts', 'Ledger', 'Calendar'].indexed)
                      (
                        label: label,
                        selected: index == _dashboardTabIndex,
                        onTap: () => setState(() => _dashboardTabIndex = index),
                        color: null,
                      ),
                  ]),
                ],
              ),
            ),
          ],
        ),
      ),
      child: Column(
        children: [
          // The Ledger has its hairline under its own search field.
          if (_dashboardTabIndex != 1) _scrollHairline(),

          Expanded(
            child: _dashboardTabIndex == 0
                ? _buildAccountsGrid(syncState)
                : (_dashboardTabIndex == 1
                    ? _buildTransactionsLedger(syncState)
                    : _buildPartnerCalendar(syncState)),
          ),
        ],
      ),
    );
  }

  Widget _dot(Color color) => Container(
        width: 8,
        height: 8,
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      );

  /// Appears once content has scrolled away under it; keyed, so that a tab opened afresh starts without it.
  Widget _scrollHairline() => ScrollHairline(key: ValueKey(_dashboardTabIndex));

  Widget _syncError(PartnerSyncState syncState) => Notice(
        icon: Icons.error_outline,
        color: AppPalette.of(context).expense,
        child: Text(syncState.errorMessage!),
      );

  Widget _disconnectRoomButton(PartnerSyncState syncState) => TextButton(
        onPressed: syncState.isSyncing ? null : _disconnect,
        style: TextButton.styleFrom(foregroundColor: AppPalette.of(context).expense),
        child: const Text('Disconnect Room'),
      );

  Widget _buildAccountsGrid(PartnerSyncState syncState) {
    if (syncState.partnerAccounts.isEmpty) {
      return const EmptyState('No shared accounts found.', icon: Icons.account_balance_wallet_outlined);
    }

    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: PartnerCreditCardUsageCard(syncState: syncState),
          ),
        ),
        SliverPadding(
          padding: EdgeInsets.fromLTRB(16, 0, 16, 24 + MediaQuery.paddingOf(context).bottom),
          sliver: SliverAccountBoxes(
            itemCount: syncState.partnerAccounts.length,
            itemBuilder: (context, index, compact) {
              final account = syncState.partnerAccounts[index];
              return AccountCard(
                account: account,
                  compact: compact,
                currency: syncState.partnerCurrency,
                onTap: () {
                  context.push('/partner-sharing/account-detail', extra: account);
                },
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildTransactionsLedger(PartnerSyncState syncState) {
    if (syncState.partnerTransactions.isEmpty) {
      return const EmptyState('No transaction history synced.', icon: Icons.receipt_long_outlined);
    }

    // Filter transactions locally
    final filter = _filter.on(syncState.partnerTransactions);
    final filtered = syncState.partnerTransactions.where((tx) {
      if (!filter.shows(tx)) return false;
      if (_searchQuery.isEmpty) return true;
      final q = _searchQuery.toLowerCase();
      final titleMatch = tx.title.toLowerCase().contains(q);
      final noteMatch = tx.note?.toLowerCase().contains(q) ?? false;
      final accountMatch = tx.accountName.toLowerCase().contains(q);
      final categoryMatch = tx.categoryName.toLowerCase().contains(q);
      return titleMatch || noteMatch || accountMatch || categoryMatch;
    }).toList();

    return Column(
      children: [
        // Search bar
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: TextField(
            controller: _searchController,
            onChanged: (val) {
              setState(() {
                _searchQuery = val;
              });
            },
            decoration: InputDecoration(
              hintText: 'Search partner transactions...',
              prefixIcon: const Icon(Icons.search),
              suffixIcon: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_searchQuery.isNotEmpty)
                    IconButton(tooltip: 'Clear',
                      icon: const Icon(Icons.clear),
                      onPressed: () {
                        _searchController.clear();
                        setState(() {
                          _searchQuery = '';
                        });
                      },
                    ),
                  PartnerFilterButton(
                    filter: filter,
                    rows: syncState.partnerTransactions,
                    onChanged: (chosen) => setState(() => _filter = chosen),
                  ),
                ],
              ),
              contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            ),
          ),
        ),
        // The search field above stays on a low screen too, so there this edge is needed as well.
        SizedBox(key: ValueKey(_dashboardTabIndex), height: 1, child: const GlassBar(depth: 1)),

        Expanded(
          child: filtered.isEmpty
              ? const EmptyState('No matching transactions found.', icon: Icons.receipt_long_outlined)
              : ListView.builder(
                  padding: EdgeInsets.fromLTRB(16, 8, 16, 16 + MediaQuery.paddingOf(context).bottom),
                  itemCount: filtered.length,
                  itemBuilder: (context, index) {
                    final tx = filtered[index];
                    
                    // Re-package partner transaction to standard transaction model
                    final modelTx = Transaction(
                      title: tx.title,
                      amount: tx.amount,
                      type: tx.type,
                      date: tx.date,
                      note: tx.note,
                      recurrence: tx.recurrence,
                      isPrivate: false,
                      accountId: 0,
                      categoryId: 0,
                      createdAt: tx.date,
                    );

                    return Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: TransactionListItem(
                        transaction: modelTx,
                        categoryName: tx.categoryName,
                        categoryColorHex: tx.categoryColor,
                        categoryIconKey: tx.categoryIcon,
                        accountName: tx.accountName,
                        currency: syncState.partnerCurrency,
                        onTap: () => _showTransactionDetails(tx, syncState.partnerCurrency),
                        onLongPress: () => _showTransactionDetails(tx, syncState.partnerCurrency),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  void _showTransactionDetails(PartnerTransaction tx, String currency) {
    final palette = AppPalette.of(context);
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true, // a long note at large text
        title: Text(tx.title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildDetailRow(
              'Amount',
              '${tx.type == 'income' ? '+' : '-'}${CurrencyFormatter.format(tx.amount, currency)}',
              valueColor: tx.type == 'income' ? palette.income : palette.expense,
            ),
            _buildDetailRow('Account', tx.accountName),
            _buildDetailRow('Category', tx.categoryName),
            _buildDetailRow('Date', tx.date.toIso8601String().substring(0, 10)),
            if (tx.note != null && tx.note!.isNotEmpty)
              _buildDetailRow('Note', tx.note!),
            if (tx.recurrence != 'none')
              _buildDetailRow('Recurrence', tx.recurrence),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Widget _buildDetailRow(String label, String value, {Color? valueColor}) {
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            flex: 2,
            child: Text('$label: ', style: text.bodyMedium?.copyWith(color: AppPalette.of(context).muted)),
          ),
          Expanded(
            flex: 3,
            child: Text(
              value,
              style: valueColor == null ? text.bodyMedium : text.titleSmall?.copyWith(color: valueColor),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSecurityDiagram() {
    final text = Theme.of(context).textTheme;
    final palette = AppPalette.of(context);
    final arrow = SizedBox(height: 40, child: Icon(Icons.swap_horiz, color: palette.muted, size: 20));
    return GlassmorphismCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.shield_outlined, color: palette.income, size: 20),
              const SizedBox(width: 8),
              Expanded(child: Text('Data Sharing & Security', style: text.titleSmall)),
            ],
          ),
          const SizedBox(height: 16),
          
          // Visual block diagram
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildDiagramNode('My Device', Icons.phone_android),
              arrow,
              _buildDiagramNode('Secure Cloud\n(sync server)', Icons.cloud_outlined, flex: 5),
              arrow,
              _buildDiagramNode('Partner', Icons.people_outline),
            ],
          ),
          
          const SizedBox(height: 16),
          Text(
            '• You choose what is sent: only accounts with "Share with partner" switched on, and their transactions that are not marked Private. A shared account\'s balance still includes its private transactions.',
            style: text.bodySmall,
          ),
          const SizedBox(height: 8),
          Text(
            '• Secure Encryption: Sync credentials, keys, and connection details are stored using secure storage.',
            style: text.bodySmall,
          ),
        ],
      ),
    );
  }

  Widget _buildDiagramNode(String label, IconData icon, {int flex = 4}) {
    return Expanded(
      flex: flex,
      child: Column(
        children: [
          IconTile(icon, color: AppPalette.of(context).muted),
          const SizedBox(height: 8),
          Text(label, textAlign: TextAlign.center, style: Theme.of(context).textTheme.labelMedium),
        ],
      ),
    );
  }

  Widget _buildPartnerCalendar(PartnerSyncState syncState) {
    if (syncState.partnerTransactions.isEmpty) {
      return const EmptyState('No transaction history synced.', icon: Icons.calendar_today_outlined);
    }

    return _PartnerCalendarView(
      transactions: syncState.partnerTransactions,
      currency: syncState.partnerCurrency,
    );
  }
}


// ─────────────────────────────────────────────────────────────────────────────
// Partner Calendar View – lightweight monthly heatmap using PartnerTransaction
// ─────────────────────────────────────────────────────────────────────────────
class _PartnerCalendarView extends StatefulWidget {
  final List<PartnerTransaction> transactions;
  final String currency;

  const _PartnerCalendarView({
    required this.transactions,
    required this.currency,
  });

  @override
  State<_PartnerCalendarView> createState() => _PartnerCalendarViewState();
}

class _PartnerCalendarViewState extends State<_PartnerCalendarView> {
  late DateTime _focusedMonth;

  @override
  void initState() {
    super.initState();
    _focusedMonth = DateTime(DateTime.now().year, DateTime.now().month, 1);
  }

  Map<String, List<PartnerTransaction>> get _dailyMap {
    final map = <String, List<PartnerTransaction>>{};
    for (final tx in widget.transactions) {
      final key = '${tx.date.year}-${tx.date.month.toString().padLeft(2, '0')}-${tx.date.day.toString().padLeft(2, '0')}';
      map.putIfAbsent(key, () => []).add(tx);
    }
    return map;
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final palette = AppPalette.of(context);
    final daily = _dailyMap;

    final firstDay = DateTime(_focusedMonth.year, _focusedMonth.month, 1);
    final lastDay = DateTime(_focusedMonth.year, _focusedMonth.month + 1, 0);
    final startWeekday = firstDay.weekday % 7; // 0 = Sunday

    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(16, 8, 16, 24 + MediaQuery.paddingOf(context).bottom),
      child: GlassmorphismCard(
        child: Column(
          children: [
            // Month navigation
            MonthRow(
              DateFormat('MMMM yyyy').format(_focusedMonth),
              onPrevious: () => setState(() {
                _focusedMonth = DateTime(_focusedMonth.year, _focusedMonth.month - 1, 1);
              }),
              onNext: () => setState(() {
                _focusedMonth = DateTime(_focusedMonth.year, _focusedMonth.month + 1, 1);
              }),
            ),
            const SizedBox(height: 8),

            // Day-of-week headers
            Row(
              children: ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'].map((d) {
                return Expanded(
                  child: Center(
                    child: Text(d, style: text.labelSmall),
                  ),
                );
              }).toList(),
            ),
            const SizedBox(height: 8),

            // Calendar grid
            GridView.builder(
              shrinkWrap: true,
              padding: EdgeInsets.zero,
              physics: const NeverScrollableScrollPhysics(),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 7,
                mainAxisSpacing: 4,
                crossAxisSpacing: 4,
                childAspectRatio: 1,
              ),
              itemCount: startWeekday + lastDay.day,
              itemBuilder: (context, index) {
                if (index < startWeekday) {
                  return const SizedBox.shrink();
                }
                final day = index - startWeekday + 1;
                final date = DateTime(_focusedMonth.year, _focusedMonth.month, day);
                final dateKey = '${_focusedMonth.year}-${_focusedMonth.month.toString().padLeft(2, '0')}-${day.toString().padLeft(2, '0')}';
                final txsForDay = daily[dateKey] ?? [];
                final hasActivity = txsForDay.isNotEmpty;

                final totalExpense = txsForDay
                    .where((t) => t.type == 'expense')
                    .fold(0.0, (sum, t) => sum + t.amount);
                final totalIncome = txsForDay
                    .where((t) => t.type == 'income')
                    .fold(0.0, (sum, t) => sum + t.amount);

                Color dotColor = Colors.transparent;
                if (totalExpense > 0 && totalIncome > 0) {
                  dotColor = AppColors.gold;
                } else if (totalExpense > 0) {
                  dotColor = palette.expenseMark;
                } else if (totalIncome > 0) {
                  dotColor = palette.incomeMark;
                }

                return InkWell(
                  onTap: hasActivity ? () => _showDaySheet(date, txsForDay) : null,
                  borderRadius: BorderRadius.circular(8),
                  child: Container(
                    decoration: BoxDecoration(
                      color: hasActivity ? palette.well : null,
                      borderRadius: BorderRadius.circular(8),
                      border: DateUtils.isSameDay(date, DateTime.now())
                          ? Border.all(color: palette.ink, width: 2)
                          : null,
                    ),
                    alignment: Alignment.center,
                    // Large text on a narrow phone needs more than the cell has.
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Column(
                        children: [
                          Text(
                            '$day',
                            style: hasActivity
                                ? text.titleSmall
                                : text.bodyMedium?.copyWith(color: palette.muted),
                          ),
                          if (hasActivity) _dot(dotColor, 6),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
            const SizedBox(height: 16),

            // Legend
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                _legendDot(palette.incomeMark, 'Income'),
                const SizedBox(width: 16),
                _legendDot(palette.expenseMark, 'Expense'),
                const SizedBox(width: 16),
                _legendDot(AppColors.gold, 'Both'),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _dot(Color color, double size) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      );

  Widget _legendDot(Color color, String label) {
    return Row(
      children: [
        _dot(color, 8),
        const SizedBox(width: 4),
        Text(label, style: Theme.of(context).textTheme.labelSmall),
      ],
    );
  }

  void _showDaySheet(DateTime date, List<PartnerTransaction> txs) {
    final text = Theme.of(context).textTheme;
    final palette = AppPalette.of(context);
    showGlassSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (context) {
        return DraggableScrollableSheet(
          initialChildSize: 0.5,
          minChildSize: 0.3,
          maxChildSize: 0.9,
          expand: false,
          builder: (context, scrollController) {
            return Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(DateFormat('MMMM d, yyyy').format(date), style: text.titleLarge),
                  const SizedBox(height: 8),
                  Expanded(
                    child: ListView.builder(
                      controller: scrollController,
                      padding: const EdgeInsets.only(bottom: 24),
                      itemCount: txs.length,
                      itemBuilder: (context, i) {
                        final tx = txs[i];
                        // A transfer leaves the account it is listed under, as its details say.
                        final isExpense = tx.type != 'income';
                        final amountColor = isExpense
                            ? palette.expense
                            : palette.income;
                        return ListTile(
                          contentPadding: const EdgeInsets.symmetric(vertical: 4),
                          horizontalTitleGap: 12,
                          leading: IconTile(
                            isExpense ? Icons.arrow_upward : Icons.arrow_downward,
                            color: amountColor,
                          ),
                          title: Text(tx.title, style: text.titleSmall),
                          subtitle: Text('${tx.categoryName} · ${tx.accountName}'),
                          trailing: Text(
                            '${isExpense ? '-' : '+'}${CurrencyFormatter.format(tx.amount, widget.currency)}',
                            style: text.titleMedium?.copyWith(color: amountColor),
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}
