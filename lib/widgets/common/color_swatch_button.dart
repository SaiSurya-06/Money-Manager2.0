import 'package:flutter/material.dart';

/// A colour choice with a 48 px touch target, a spoken label, and a check mark
/// on the selected one so the choice is not shown by colour alone (#96).
class ColorSwatchButton extends StatelessWidget {
  final Color color;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final double size;
  final Color ringColor;

  const ColorSwatchButton({
    super.key,
    required this.color,
    required this.label,
    required this.selected,
    required this.onTap,
    required this.ringColor,
    this.size = 32,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: label,
      button: true,
      selected: selected,
      excludeSemantics: true,
      onTap: onTap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          width: 48,
          height: 48,
          child: Center(
            child: Container(
              width: size,
              height: size,
              decoration: BoxDecoration(
                color: color,
                shape: BoxShape.circle,
                border: selected ? Border.all(color: ringColor, width: 2) : null,
              ),
              child: selected
                  ? Icon(
                      Icons.check,
                      size: size / 2,
                      color: ThemeData.estimateBrightnessForColor(color) == Brightness.dark ? Colors.white : Colors.black,
                    )
                  : null,
            ),
          ),
        ),
      ),
    );
  }
}
