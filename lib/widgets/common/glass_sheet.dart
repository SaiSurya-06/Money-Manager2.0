import 'dart:ui';

import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';

/// [showModalBottomSheet] as a pane of frosted glass with one drag handle. The content brings no background,
/// corners or handle of its own. A sheet that is pulled up by its handle passes `handle: false` and starts its list with
/// a [SheetHandle].
Future<T?> showGlassSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool isScrollControlled = false,
  bool enableDrag = true,
  bool handle = true,
}) =>
    showModalBottomSheet<T>(
      context: context,
      isScrollControlled: isScrollControlled,
      enableDrag: enableDrag,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      elevation: 0,
      showDragHandle: false,
      builder: (context) => _GlassSheet(handle: handle, child: Builder(builder: builder)),
    );

class _GlassSheet extends StatelessWidget {
  const _GlassSheet({required this.handle, required this.child});

  final bool handle;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    const radius = BorderRadius.vertical(top: Radius.circular(24));
    return ClipRRect(
      borderRadius: radius,
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
        child: DecoratedBox(
          decoration: ShapeDecoration(
            color: palette.dark ? const Color(0xDB14141C) : const Color(0xF5FFFFFF),
            shape: GlassEdge(radius, dark: palette.dark),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (handle) const SheetHandle(),
              // Clears the gesture bar when the sheet opens above the tabs' own bottom bar.
              Flexible(child: SafeArea(top: false, child: child)),
            ],
          ),
        ),
      ),
    );
  }
}

/// The same handle and spoken "Dismiss" action as the framework's own, without its 48 px of empty space.
class SheetHandle extends StatelessWidget {
  const SheetHandle({super.key});

  @override
  Widget build(BuildContext context) {
    final route = ModalRoute.of(context);
    return Semantics(
      label: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      container: true,
      onTap: () {
        if (route?.isCurrent ?? false) Navigator.pop(context);
      },
      // As wide as the sheet, so that a searching finger finds it.
      child: Padding(
        padding: const EdgeInsets.only(top: 12, bottom: 8),
        child: Center(
          heightFactor: 1,
          child: Container(
            width: 32,
            height: 4,
            decoration: ShapeDecoration(
              color: AppPalette.of(context).muted.withValues(alpha: 0.5),
              shape: const StadiumBorder(),
            ),
          ),
        ),
      ),
    );
  }
}
