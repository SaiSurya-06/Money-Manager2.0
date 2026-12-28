import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';

/// A small tinted tile holding an icon. It is the place for a category's or an account's own colour;
/// without a [color] it is gold.
class IconTile extends StatelessWidget {
  const IconTile(this.icon, {super.key, this.color, this.size = 40});

  final IconData icon;
  final Color? color;
  final double size;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: color?.withValues(alpha: 0.14) ?? palette.goldTint,
        borderRadius: BorderRadius.circular(size < 40 ? 8 : 12),
      ),
      child: Icon(icon, size: size / 2, color: palette.legible(color ?? palette.gold)),
    );
  }
}

/// The wallet from the app's logo, without the words that cannot be read at this size.
class LogoTile extends StatelessWidget {
  const LogoTile({super.key});

  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Image.asset(
          'assets/logo.png',
          width: 32,
          height: 32,
          scale: 10,
          fit: BoxFit.none,
          alignment: Alignment.topCenter,
        ),
      );
}
