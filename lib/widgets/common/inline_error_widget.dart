import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';

/// What replaces one widget that failed to build. It stays the size of a short notice, so the
/// rest of the screen is still usable (audit v2 No. 118); the full-page Premium widget is not
/// used for this.
class InlineErrorWidget extends StatelessWidget {
  const InlineErrorWidget({super.key, required this.details});

  final FlutterErrorDetails details;

  static Widget builder(FlutterErrorDetails details) => InlineErrorWidget(details: details);

  @override
  Widget build(BuildContext context) {
    final color = AppPalette.of(context).expense;
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        alignment: Alignment.centerLeft,
        decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(12)),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.warning_amber_rounded, size: 20, color: color),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                kDebugMode ? details.exceptionAsString() : 'This part could not be shown.',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(color: AppPalette.of(context).ink),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
