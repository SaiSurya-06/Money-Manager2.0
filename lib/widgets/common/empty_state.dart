import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import 'icon_tile.dart';

/// The page's own sentence, where a list or chart would be, for when there is nothing to show yet. It scrolls where the
/// keyboard, large text or a phone on its side leaves it too little room.
class EmptyState extends StatelessWidget {
  const EmptyState(this.message, {super.key, this.icon, this.action});

  final String message;
  final IconData? icon;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Center(
        child: SingleChildScrollView(
          primary: false,
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                IconTile(icon!, size: 56),
                const SizedBox(height: 16),
              ],
              Text(
                message,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: AppPalette.of(context).muted),
              ),
              if (action != null) ...[
                const SizedBox(height: 16),
                action!,
              ],
            ],
          ),
        ),
      );
}
