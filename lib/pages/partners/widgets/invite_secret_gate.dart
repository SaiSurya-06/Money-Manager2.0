import 'package:flutter/material.dart';

import '../../../widgets/common/notice.dart';

/// Keeps the invite code off screen, and its copy and share actions out of
/// reach, until the user has been told that the code itself grants access (#74).
class InviteSecretGate extends StatefulWidget {
  const InviteSecretGate({super.key, required this.child});

  final Widget child;

  @override
  State<InviteSecretGate> createState() => _InviteSecretGateState();
}

class _InviteSecretGateState extends State<InviteSecretGate> {
  bool _revealed = false;

  static const _warning =
      'This code is a secret. It contains the password to your room, and it does not expire. '
      'Anyone who gets it can read what you share. Give it only to your partner. '
      'If it reaches anyone else, disconnect and create a new room.';

  Future<void> _reveal() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Keep this code private'),
        content: const Text(_warning),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Show code'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) setState(() => _revealed = true);
  }

  @override
  Widget build(BuildContext context) {
    if (!_revealed) {
      return FilledButton.icon(
        onPressed: _reveal,
        icon: const Icon(Icons.lock_outline),
        label: const Text('Show invite code'),
      );
    }
    return Column(children: [
      const Notice(icon: Icons.lock_outline, child: Text(_warning)),
      const SizedBox(height: 16),
      widget.child,
    ]);
  }
}
