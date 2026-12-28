import 'package:flutter/material.dart';

/// The words of a dropdown entry. The closed field has room for one line, so a long name ends in "…" there; the open
/// menu shows all of it.
class MenuText extends StatelessWidget {
  const MenuText(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    // Only the closed field sits inside the form field's decoration.
    final closed = context.findAncestorWidgetOfExactType<InputDecorator>() != null;
    return closed
        ? Text(text, overflow: TextOverflow.ellipsis)
        : Text(text, style: const TextStyle(height: 1.25));
  }
}
