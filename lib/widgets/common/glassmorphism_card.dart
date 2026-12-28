import 'dart:ui';
import 'package:flutter/material.dart';
import '../../theme/app_theme.dart';

/// A pane of glass on the page: the ambient light shows through it and its rim catches the lamp.
/// There is no live blur by default, because over a smooth light it cannot be seen and costs frames.
class GlassmorphismCard extends StatelessWidget {
  final Widget child;
  final double borderRadius;
  final double blur;
  final Color? color;
  final Color? borderColor;
  final EdgeInsetsGeometry padding;
  final double? width;
  final double? height;

  const GlassmorphismCard({
    super.key,
    required this.child,
    this.borderRadius = 16.0,
    this.blur = 0.0,
    this.color,
    this.borderColor,
    this.padding = const EdgeInsets.all(16.0),
    this.width,
    this.height,
  });

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final disableAnimations = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    final radius = BorderRadius.circular(borderRadius);

    Widget content = Container(
      width: width,
      height: height,
      padding: padding,
      child: Material(type: MaterialType.transparency, child: child), // lets taps ripple on top of the glass
    );
    if (!disableAnimations && blur > 0.0) {
      content = BackdropFilter(filter: ImageFilter.blur(sigmaX: blur, sigmaY: blur), child: content);
    }

    return RepaintBoundary(
      child: DecoratedBox(
        decoration: ShapeDecoration(
          color: color,
          gradient: color == null
              ? LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: palette.glass)
              : null,
          shape: borderColor == null
              ? GlassEdge(radius, dark: palette.dark)
              : RoundedRectangleBorder(borderRadius: radius, side: BorderSide(color: borderColor!)),
          shadows: palette.shadow,
        ),
        child: ClipRRect(borderRadius: radius, child: content),
      ),
    );
  }
}
