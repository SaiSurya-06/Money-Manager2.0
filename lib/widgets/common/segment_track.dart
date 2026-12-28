import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';

/// Two or more choices side by side in one track pressed into the glass. The chosen one lights up in its own colour,
/// or in gold when the choice has no colour of its own.
class SegmentTrack extends StatelessWidget {
  const SegmentTrack(this.segments, {super.key});

  final List<({String label, bool selected, VoidCallback onTap, Color? color})> segments;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final text = Theme.of(context).textTheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: palette.field,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: palette.line),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: Row(
          children: [
            for (final (:label, :selected, :onTap, :color) in segments)
              Expanded(
                child: Semantics(
                  button: true,
                  selected: selected,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: onTap,
                    child: Padding(
                      padding: const EdgeInsets.all(4),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 160),
                        constraints: const BoxConstraints(minHeight: 40),
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: selected ? color?.withValues(alpha: 0.2) ?? palette.goldTint : null,
                          borderRadius: BorderRadius.circular(8),
                          border: selected ? Border.all(color: palette.chosen(color)) : null,
                        ),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            label,
                            style: selected
                                ? text.titleSmall?.copyWith(
                                    color: color == null ? palette.gold : palette.legible(color, tint: 0.2))
                                : text.labelLarge?.copyWith(color: palette.muted),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
