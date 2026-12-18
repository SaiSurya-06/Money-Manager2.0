import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:sqflite_common/sqlite_api.dart' show DatabaseException;

enum LogLevel { debug, info, warning, error }

class AppLogger {
  /// Warnings and errors are also appended here once [useFile] is called, so a
  /// failure in a release build can be traced afterwards (#89).
  static File? _file;
  static const _maxBytes = 256 * 1024;

  static void useFile(File? file) => _file = file;

  /// Stops writing to the log file and deletes it, so nothing logged later brings it back.
  /// Erase All uses this (audit v2 No. 118).
  static void stopFileLogging() {
    final file = _file;
    _file = null;
    if (file == null) return;
    for (final path in [file.path, '${file.path}.1']) {
      try {
        final old = File(path);
        if (old.existsSync()) old.deleteSync();
      } catch (_) {
        // Nothing more can be done here; the erase step reports its own failures.
      }
    }
  }

  /// A database error carries the SQL and its values, which are the user's amounts and titles.
  /// Only the type of such an error is written to the file (audit v2 No. 18).
  @visibleForTesting
  static String describeForFile(Object error) =>
      error is DatabaseException ? 'Database error (${error.runtimeType})' : error.toString();

  static void log(String message, {LogLevel level = LogLevel.info, Object? error, StackTrace? stackTrace, String? tag}) {
    final tagPrefix = tag != null ? '[$tag] ' : '';
    final timeStr = DateTime.now().toIso8601String();
    final logMessage = '[$timeStr] [${level.name.toUpperCase()}] $tagPrefix$message';

    if (kDebugMode) {
      debugPrint(logMessage);
      if (error != null) debugPrint('Error details: $error');
      if (stackTrace != null) debugPrint('StackTrace: $stackTrace');
    }
    if (level.index >= LogLevel.warning.index) _append(logMessage, error, stackTrace);
  }

  static void _append(String line, Object? error, StackTrace? stackTrace) {
    final file = _file;
    if (file == null) return;
    try {
      // Keep one older file, so the log never grows without bound.
      if (file.existsSync() && file.lengthSync() > _maxBytes) {
        file.renameSync('${file.path}.1');
      }
      final detail = StringBuffer(line);
      if (error != null) detail.write('\n  ${describeForFile(error)}');
      if (stackTrace != null) detail.write('\n  ${stackTrace.toString().split('\n').take(12).join('\n  ')}');
      file.writeAsStringSync('$detail\n', mode: FileMode.append, flush: true);
    } catch (_) {
      // Logging must never break the app.
    }
  }

  static void d(String message, {String? tag}) => log(message, level: LogLevel.debug, tag: tag);
  static void i(String message, {String? tag}) => log(message, level: LogLevel.info, tag: tag);
  static void w(String message, {Object? error, String? tag}) => log(message, level: LogLevel.warning, error: error, tag: tag);
  static void e(String message, {Object? error, StackTrace? stackTrace, String? tag}) => log(message, level: LogLevel.error, error: error, stackTrace: stackTrace, tag: tag);
}
