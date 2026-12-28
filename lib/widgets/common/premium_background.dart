import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../theme/app_theme.dart';

/// The page canvas and its ambient light: a warm lamp from the top left, cool daylight from the right and a faint
/// warm return from below. It is opaque and never moves; cards of glass move over it.
/// Every pushed page gets one from the theme, so a page only needs a transparent Scaffold.
class PremiumBackground extends StatelessWidget {
  final Widget child;

  const PremiumBackground({
    super.key,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    // Pages without an app bar would otherwise keep the bars of the page before.
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: palette.systemBars,
      child: CustomPaint(
        painter: _AmbientLight(palette),
        isComplex: true,
        // Pages do not clip their scroll view, so without this edge a screen reader takes what has scrolled off for visible.
        child: ClipRect(child: child),
      ),
    );
  }
}

class _AmbientLight extends CustomPainter {
  const _AmbientLight(this.palette);

  final AppPalette palette;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = palette.canvas);
    canvas.clipRect(Offset.zero & size);
    void light(Color color, double alpha, double x, double y, double radius) {
      final centre = Offset(size.width * x, size.height * y);
      canvas.drawCircle(
        centre,
        radius,
        Paint()
          ..shader = RadialGradient(
            colors: [color.withValues(alpha: alpha), color.withValues(alpha: alpha * 0.4), color.withValues(alpha: 0)],
            stops: const [0, 0.45, 1],
          ).createShader(Rect.fromCircle(center: centre, radius: radius)),
      );
    }

    final reach = size.longestSide;
    light(palette.lamp, palette.dark ? 0.18 : 0.34, 0.05, 0, reach * 0.55);
    light(palette.cool, palette.dark ? 0.26 : 0.42, 1.05, 0.42, reach * 0.50);
    light(palette.lamp, palette.dark ? 0.09 : 0.18, 0, 0.95, reach * 0.40);
  }

  @override
  bool shouldRepaint(_AmbientLight old) => old.palette != palette;
}
