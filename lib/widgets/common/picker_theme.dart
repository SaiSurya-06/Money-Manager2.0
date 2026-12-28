import 'package:flutter/material.dart';
import '../../core/finance/input_rules.dart';
import '../../theme/app_theme.dart';

/// A date range picker whose limits are relative to today and always contain the [current]
/// range, so a saved range outside the usual window can still be opened (Audit v2 #101).
Future<DateTimeRange?> pickDateRange(BuildContext context, {DateTimeRange? current, DateTimeRange? initial}) =>
    showDateRangePicker(
      context: context,
      firstDate: InputRules.dateLimits(current?.start).first,
      lastDate: InputRules.dateLimits(current?.end).last,
      initialDateRange: initial ?? current,
      builder: pickerTheme,
    );

/// Builder for date pickers: light text on the dark surface and dark text on the light one.
/// (Forcing the dark colour scheme left white text on a white sheet in the light theme.)
Widget pickerTheme(BuildContext context, Widget? child) {
  final theme = Theme.of(context);
  final dark = theme.brightness == Brightness.dark;
  final scheme = dark
      ? const ColorScheme.dark(
          primary: AppColors.gold,
          onPrimary: AppColors.darkBackground,
          surface: AppColors.dialogDark,
        )
      : const ColorScheme.light(
          primary: AppColors.gold,
          onPrimary: AppColors.darkBackground,
          surface: Colors.white,
          onSurface: Colors.black87,
        );
  return Theme(
    data: theme.copyWith(
      colorScheme: scheme,
      // Large text makes the range picker's header taller, and it would squeeze the bar with the Save button.
      appBarTheme: theme.appBarTheme.copyWith(toolbarHeight: MediaQuery.textScalerOf(context).scale(14) / 14 * 48 + 8),
    ),
    child: child!,
  );
}
