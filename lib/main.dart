import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'app.dart';
import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'core/notifications/notification_service.dart';
import 'core/utils/app_logger.dart';
import 'widgets/common/premium_error_widget.dart';

void main() async {
  runZonedGuarded(() async {
    WidgetsFlutterBinding.ensureInitialized();
    try {
      // The support folder is cleared by Erase All, so the log goes with the data.
      final folder = await getApplicationSupportDirectory();
      AppLogger.useFile(File(p.join(folder.path, 'error_log.txt')));
    } catch (_) {}

    // Catch Flutter framework errors
    FlutterError.onError = (FlutterErrorDetails details) {
      FlutterError.presentError(details);
      AppLogger.e('Framework error', error: details.exception, stackTrace: details.stack, tag: 'FlutterError');
    };

    // Override the default ErrorWidget builder to present our premium diagnostic error widget
    ErrorWidget.builder = (FlutterErrorDetails details) {
      return PremiumErrorWidget(details: details);
    };

    // Catch platform level asynchronous errors
    PlatformDispatcher.instance.onError = (Object error, StackTrace stack) {
      AppLogger.e('Unhandled asynchronous error', error: error, stackTrace: stack, tag: 'PlatformDispatcher');
      return true; // Mark as handled
    };

    runApp(
      const ProviderScope(
        child: MoneyManagerApp(),
      ),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final notifications = NotificationService.instance;
      await notifications.initialize();
      await Future.wait([
        notifications.scheduleWeeklyBackupReminder(),
        notifications.scheduleMonthEndBudgetReminder(),
      ]);
    });
  }, (error, stackTrace) {
    AppLogger.e('Unhandled zone error', error: error, stackTrace: stackTrace, tag: 'Zone');
  });
}

