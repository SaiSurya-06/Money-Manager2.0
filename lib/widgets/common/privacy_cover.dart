import 'package:flutter/material.dart';

import 'icon_tile.dart';
import 'premium_background.dart';

/// Hides the app's contents whenever it is not in front, so balances do not show in
/// the app switcher on any platform (audit v2 No. 15). Android 13 and newer also
/// takes no switcher thumbnail at all (MainActivity).
class PrivacyCover extends StatefulWidget {
  const PrivacyCover({super.key, required this.child});

  final Widget? child;

  @override
  State<PrivacyCover> createState() => _PrivacyCoverState();
}

class _PrivacyCoverState extends State<PrivacyCover> with WidgetsBindingObserver {
  bool _covered = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final covered = state != AppLifecycleState.resumed;
    if (covered != _covered) setState(() => _covered = covered);
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      textDirection: TextDirection.ltr,
      fit: StackFit.passthrough,
      children: [
        if (widget.child != null) widget.child!,
        if (_covered)
          Positioned.fill(
            child: ColoredBox(
              key: const ValueKey('privacy-cover'),
              color: Theme.of(context).scaffoldBackgroundColor,
              child: const PremiumBackground(child: Center(child: IconTile(Icons.lock_outline, size: 72))),
            ),
          ),
      ],
    );
  }
}
