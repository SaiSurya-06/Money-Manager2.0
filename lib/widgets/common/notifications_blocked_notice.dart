import 'package:flutter/material.dart';

import '../../core/notifications/notification_service.dart';

/// Says so when Android is blocking this app's notifications. Checked again
/// on return to the app, because the setting is changed outside it (#42).
class NotificationsBlockedNotice extends StatefulWidget {
  const NotificationsBlockedNotice({super.key, this.check});

  final Future<bool> Function()? check;

  @override
  State<NotificationsBlockedNotice> createState() => _NotificationsBlockedNoticeState();
}

class _NotificationsBlockedNoticeState extends State<NotificationsBlockedNotice>
    with WidgetsBindingObserver {
  bool _blocked = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  Future<void> _refresh() async {
    final allowed = await (widget.check ?? NotificationService.instance.areAllowed)();
    if (mounted) setState(() => _blocked = !allowed);
  }

  @override
  Widget build(BuildContext context) {
    if (!_blocked) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Text(
        'Notifications are blocked for Money Manager, so reminders will not appear. '
        'Allow them in Android Settings > Apps > Money Manager > Notifications.',
        style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.error),
      ),
    );
  }
}
