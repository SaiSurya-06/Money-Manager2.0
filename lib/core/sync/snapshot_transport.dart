import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:http/http.dart' as http;

String snapshotChecksum(String payload) =>
    sha256.convert(ascii.encode(payload)).toString();

class SnapshotTransport {
  SnapshotTransport(this.endpoint, this.room, String password)
      : _token = Hmac(sha256, utf8.encode(password))
            .convert(utf8.encode('money-manager:snapshot-v3:$room'))
            .toString();

  static const chunkSize = 32000;
  static const maxPayloadSize = 4096000;
  final Uri endpoint;
  final String room;
  final String _token;

  Future<void> verifyHostSetup() async {
    // A fresh room has no stored token. The server denies the download after
    // checking the sheet. Only begin can register the room.
    await _call('A', 'download', const {}, {'denied'}, stage: 'Host preflight');
  }

  Future<void> upload(String slot, String payload,
      void Function(String, double) progress) async {
    if (payload.isEmpty || payload.length > maxPayloadSize) {
      throw const FormatException(
          'The partner snapshot exceeds the server size limit.');
    }
    final random = Random.secure();
    final id = List.generate(
            16, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'))
        .join();
    final checksum = snapshotChecksum(payload);
    final started = DateTime.now().millisecondsSinceEpoch;
    final count = (payload.length + chunkSize - 1) ~/ chunkSize;
    await _call(slot, 'begin', {
      'id': id,
      'length': payload.length,
      'checksum': checksum,
      'count': count,
      'started': started,
    }, {
      'ok'
    });
    // Sequential requests cap concurrency at one per sender.
    for (var part = 0; part < count; part++) {
      final start = part * chunkSize;
      progress(
          'Uploading chunk ${part + 1} of $count', (part + 1) / count * 0.5);
      final ack = await _call(slot, 'chunk', {
        'id': id,
        'index': part,
        'data':
            payload.substring(start, min(start + chunkSize, payload.length)),
      }, {
        'ok'
      });
      if (ack['index'] != part) {
        throw const FormatException('The server acknowledged the wrong chunk.');
      }
    }
    progress('Verifying uploaded data…', 0.55);
    final reply = await _call(slot, 'complete', {'id': id}, {'ready'});
    if (reply['checksum'] != checksum) {
      throw const FormatException(
          'The server did not confirm the snapshot checksum.');
    }
  }

  Future<String?> download(String slot) async {
    final reply = await _call(slot, 'download', const {}, {'ready', 'missing'});
    if (reply['status'] == 'missing') return null;
    final manifest = reply['manifest'];
    final payload = reply['payload'];
    if (manifest is! Map ||
        payload is! String ||
        payload.isEmpty ||
        payload.length > maxPayloadSize ||
        manifest['protocol'] != 3 ||
        manifest['room'] != room ||
        manifest['slot'] != slot ||
        manifest['length'] != payload.length ||
        manifest['count'] != (payload.length + chunkSize - 1) ~/ chunkSize ||
        !RegExp(r'^[a-f0-9]{32}$').hasMatch('${manifest['id']}') ||
        manifest['created'] is! int ||
        !RegExp(r'^[A-Za-z0-9_-]+={0,2}$').hasMatch(payload) ||
        manifest['checksum'] != snapshotChecksum(payload)) {
      throw const FormatException(
          'The downloaded snapshot failed its integrity check. Ask your partner to sync again.');
    }
    return payload;
  }

  Future<Map<String, dynamic>> _call(String slot, String operation,
      Map<String, Object> fields, Set<String> success,
      {String? stage}) async {
    final label = stage ?? 'Snapshot $operation';
    var retryReason = 'The Apps Script is busy. Retry in a moment.';
    final uri = endpoint.replace(queryParameters: {
      ...endpoint.queryParameters,
      'action': 'snapshot_v3',
    });
    for (var attempt = 0; attempt < 3; attempt++) {
      try {
        final raw = await _requestDeployment(uri,
            payload: jsonEncode({
              ...fields,
              'protocol': 3,
              'operation': operation,
              'room': room,
              'slot': slot,
              'token': _token,
            }));
        final Object? reply;
        try {
          reply = jsonDecode(raw);
        } on FormatException {
          throw const FormatException(
              'Unexpected response. Deploy the current partner Apps Script and retry.');
        }
        if (reply is! Map<String, dynamic>) {
          throw const FormatException(
              'Unexpected response from the partner deployment.');
        }
        final status = reply['status'];
        if (success.contains(status)) return reply;
        if (status == 'busy') {
          retryReason =
              'Apps Script reported busy. Retry and check Apps Script Executions if it persists.';
        }
        if (status != 'busy') {
          throw FormatException(switch (status) {
            'denied' =>
              'Room authorization failed. Check that you are using the correct invitation.',
            'expired' ||
            'incomplete' =>
              'Upload incomplete or expired. Retry sync to start a new upload.',
            'conflict' => 'Another upload replaced this session. Retry sync.',
            'spreadsheet-unavailable' =>
              'The script cannot open its spreadsheet. Run initialization and confirm the deployment owner can edit the private sheet.',
            'execution-failed' =>
              'Apps Script execution failed. Check Apps Script Executions, then retry.',
            'corrupt' =>
              'The server rejected the snapshot checksum. Retry sync.',
            _ =>
              'Partner protocol rejected the request. Confirm that the current Apps Script is deployed.',
          });
        }
      } on TimeoutException {
        retryReason =
            'The request timed out. Retry and check Apps Script Executions.';
      } on _RetryableHttpFailure catch (error) {
        retryReason = error.message;
      } on http.ClientException {
        retryReason =
            'Could not connect to the deployment. Check network access and retry.';
      } on FormatException catch (error) {
        throw FormatException('$label — ${error.message}');
      }
      if (attempt < 2) {
        await Future<void>.delayed(Duration(seconds: 1 << attempt));
      }
    }
    throw StateError('$label — $retryReason');
  }
}

class _RetryableHttpFailure implements Exception {
  const _RetryableHttpFailure(this.message);
  final String message;
}

String partnerDeploymentError(Object error) => switch (error) {
      _RetryableHttpFailure() => error.message,
      FormatException() => error.message,
      StateError() => error.message,
      TimeoutException() =>
        'The connection check timed out. Retry and check Apps Script Executions.',
      http.ClientException() =>
        'Could not connect to the deployment. Check network access and retry.',
      _ => 'Could not verify the deployment. Check the Web App and retry.',
    };

/// Explains a failed HTTP status. Apps Script wording is used only for Google
/// hosts, so a self-hosted server is never described as a Google deployment.
@visibleForTesting
String serverStatusMessage(Uri uri, int status) {
  final apps = uri.host == 'script.google.com';
  if (status == 429 || status >= 500) {
    return apps
        ? 'The deployment returned HTTP $status. Retry and check Apps Script Executions.'
        : 'The sync server returned HTTP $status. Retry in a moment.';
  }
  return switch (status) {
    401 || 403 => apps
        ? 'Google denied Web App access. Check the deployment permissions.'
        : 'The sync server refused access. Check the room credentials and the server settings.',
    404 || 410 => apps
        ? 'The deployment was not found. Copy the current Web App /exec URL.'
        : 'The sync server address was not found. Check the URL you entered.',
    _ => apps
        ? 'The deployment returned HTTP $status. Check the Web App URL.'
        : 'The sync server returned HTTP $status. Check the server address.',
  };
}

Future<String> postSnapshot(Uri uri, String payload,
    {Map<String, String> headers = const {}}) async {
  try {
    return await _requestDeployment(uri, payload: payload, headers: headers);
  } on _RetryableHttpFailure catch (error) {
    throw StateError(error.message);
  }
}

Future<String> getPartnerCapability(Uri uri, String version) =>
    _requestDeployment(uri.replace(queryParameters: {
      ...uri.queryParameters,
      'action': 'test',
      'client': version,
    }));

Future<String> _requestDeployment(Uri uri,
    {String? payload, Map<String, String> headers = const {}}) async {
  final client = http.Client();
  try {
    final request = http.Request(payload == null ? 'GET' : 'POST', uri)
      ..followRedirects = false
      ..headers.addAll(headers);
    if (payload != null) {
      request.headers['content-type'] = 'text/plain; charset=utf-8';
      request.body = payload;
    }
    final timeout = Duration(seconds: payload == null ? 10 : 60);
    var response = await client.send(request).timeout(timeout);
    if (response.statusCode == 302 || response.statusCode == 303) {
      final location = response.headers['location'];
      final redirect = location == null ? null : uri.resolve(location);
      if (redirect?.host == 'accounts.google.com') {
        throw const FormatException(
            'Google sign-in is required. Check the Web App access setting.');
      }
      if (uri.host != 'script.google.com' ||
          redirect == null ||
          redirect.scheme != 'https' ||
          redirect.host != 'script.googleusercontent.com' ||
          redirect.userInfo.isNotEmpty ||
          redirect.port != 443) {
        throw const FormatException(
            'Unexpected redirect from the partner server.');
      }
      await response.stream.drain<void>().timeout(const Duration(seconds: 15));
      response = await client
          .send(http.Request('GET', redirect)..followRedirects = false)
          .timeout(const Duration(seconds: 30));
    }
    if (response.statusCode == 429 || response.statusCode >= 500) {
      throw _RetryableHttpFailure(serverStatusMessage(uri, response.statusCode));
    }
    if (response.statusCode != 200) {
      throw FormatException(serverStatusMessage(uri, response.statusCode));
    }
    final mime =
        response.headers['content-type']?.split(';').first.trim().toLowerCase();
    if (mime == 'text/html') {
      throw FormatException(uri.host == 'script.google.com'
          ? 'The deployment returned HTML. Verify Web App access and check Apps Script Executions.'
          : 'The server returned a web page instead of sync data. Check the server address and access settings.');
    }
    if (uri.queryParameters['action'] == 'snapshot_v3' &&
        mime != null &&
        mime != 'application/json') {
      throw const FormatException(
          'Expected a JSON snapshot response. Check the deployed script version.');
    }
    // A snapshot response can include a JSON envelope around the entire payload.
    final bytes = <int>[];
    await for (final chunk
        in response.stream.timeout(const Duration(seconds: 30))) {
      if (bytes.length + chunk.length >
          (payload == null ? 1024 : SnapshotTransport.maxPayloadSize + 4096)) {
        throw const FormatException(
            'Partner server response exceeds the size limit.');
      }
      bytes.addAll(chunk);
    }
    try {
      return utf8.decode(bytes).trim();
    } on FormatException {
      throw const FormatException('The deployment returned invalid UTF-8.');
    }
  } finally {
    client.close();
  }
}
