import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';

/// Something the reader should not miss, in a tinted box. Gold is for advice; give [color] for an error or a success.
class Notice extends StatelessWidget {
  const Notice({super.key, required this.icon, required this.child, this.color});

  final IconData icon;
  final Widget child;
  final Color? color;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: (color ?? AppColors.gold).withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 20, color: color ?? AppPalette.of(context).gold),
            const SizedBox(width: 12),
            Expanded(child: child),
          ],
        ),
      );
}
