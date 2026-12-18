import 'package:flutter/material.dart';
import '../../theme/app_theme.dart';

/// Builder for date pickers: light text on the dark surface and dark text on the light one.
/// (Forcing the dark colour scheme left white text on a white sheet in the light theme.)
Widget pickerTheme(BuildContext context, Widget? child) {
  final dark = Theme.of(context).brightness == Brightness.dark;
  final scheme = dark
      ? const ColorScheme.dark(
          primary: AppColors.expense,
          onPrimary: Colors.white,
          surface: AppColors.dialogDark,
        )
      : const ColorScheme.light(
          primary: AppColors.expense,
          onPrimary: Colors.white,
          surface: Colors.white,
          onSurface: Colors.black87,
        );
  return Theme(data: Theme.of(context).copyWith(colorScheme: scheme), child: child!);
}
