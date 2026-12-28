import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';

/// A word or two of state on a small pill. [color] carries a meaning or a category; without it the pill is neutral.
class StatusPill extends StatelessWidget {
  const StatusPill(this.label, {super.key, this.icon, this.color});

  final String label;
  final IconData? icon;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final tone = color == null ? palette.muted : palette.legible(color!, tint: 0.14, ground: palette.pane);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: ShapeDecoration(
        // In the light the tint lies on a card's white: seen through, the gold light of a hero dulls it.
        color: color == null
            ? palette.well
            : Color.alphaBlend(color!.withValues(alpha: 0.14), palette.dark ? Colors.transparent : palette.raised),
        shape: const StadiumBorder(),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 12, color: tone),
            const SizedBox(width: 4),
          ],
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(color: tone),
            ),
          ),
        ],
      ),
    );
  }
}
