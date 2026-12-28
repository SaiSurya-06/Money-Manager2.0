import 'package:flutter/material.dart';
import '../../theme/app_theme.dart';

class ToastNotification {
  static void show(
    BuildContext context,
    String message, {
    bool isError = false,
    bool isWarning = false,
  }) {
    final scaffold = ScaffoldMessenger.of(context);
    
    IconData icon = Icons.check_circle_outline;
    Color iconColor = const Color(0xFF3DDC97);

    if (isError) {
      icon = Icons.error_outline;
      iconColor = Colors.white;
    } else if (isWarning) {
      icon = Icons.warning_amber_outlined;
      iconColor = AppColors.gold;
    }

    scaffold.clearSnackBars();
    scaffold.showSnackBar(
      SnackBar(
        content: Semantics(
          liveRegion: true,
          label: '${isError ? 'Error: ' : isWarning ? 'Warning: ' : ''}$message',
          excludeSemantics: true,
          child: Row(
            children: [
              Icon(icon, color: iconColor),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  message,
                  style: Theme.of(context).textTheme.labelLarge?.copyWith(color: Colors.white),
                ),
              ),
            ],
          ),
        ),
        backgroundColor: isError ? AppColors.expenseDark : const Color(0xFF262633),
        behavior: SnackBarBehavior.floating,
        margin: const EdgeInsets.all(16),
        padding: const EdgeInsets.all(16),
        duration: const Duration(seconds: 3),
        elevation: 6,
      ),
    );
  }
}
