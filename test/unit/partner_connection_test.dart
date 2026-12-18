import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/core/utils/share_code_encoder.dart';
import 'package:money_manager/providers/partner_sync_provider.dart';

/// Partner connection set-up and tear-down. These paths run before any network
/// request: the app only talks to HTTPS Web App URLs, so a plain http URL is
/// refused locally and no request is made.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const paths = MethodChannel('plugins.flutter.io/path_provider');
  late Directory dir;
  late ProviderContainer container;

  const room = 'Ab12Cd';
  const url = 'http://sync.example.test/exec';

  String invite({
    String inviteUrl = url,
    String inviteRoom = room,
    String slot = 'A',
    String password = 'synthetic-secret',
    String salt = 'synthetic-salt',
  }) =>
      ShareCodeEncoder.encode({
        'url': inviteUrl,
        'room': inviteRoom,
        'slot': slot,
        'password': password,
        'salt': salt,
      });

  PartnerSyncNotifier notifier() => container.read(partnerSyncProvider.notifier);
  PartnerSyncState current() => container.read(partnerSyncProvider);

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('partner_connection_');
    messenger.setMockMethodCallHandler(paths, (_) async => dir.path);
    FlutterSecureStorage.setMockInitialValues({});
    container = ProviderContainer();
  });

  tearDown(() async {
    container.dispose();
    messenger.setMockMethodCallHandler(paths, null);
    await dir.delete(recursive: true);
  });

  group('connection test', () {
    test('refuses a URL that is not HTTPS without contacting it', () async {
      expect(await notifier().testConnection(url), isFalse);

      expect(current().errorMessage, 'Connection check — Enter a valid HTTPS Web App URL.');
      expect(current().isConnected, isFalse);
    });

    test('refuses a Google Apps Script URL that does not end in /exec', () async {
      expect(await notifier().testConnection('https://script.google.com/macros/s/AKfycbx/dev'), isFalse);

      expect(current().errorMessage, contains('ending in /exec'));
    });
  });

  group('joining with an invitation code', () {
    Future<void> expectRejected(String code, String message) async {
      expect(await notifier().joinWithInviteCode(code), isFalse);

      expect(current().isConnected, isFalse);
      expect(current().isSyncing, isFalse, reason: 'the screen must be usable again');
      expect(current().errorMessage, message);
      expect(current().roomCode, isEmpty);
      expect(File('${dir.path}/partner_sync_state.json').existsSync(), isFalse,
          reason: 'a rejected invitation leaves nothing behind');
    }

    test('rejects text that is not an invitation', () async {
      await expectRejected('not an invitation!', 'Invalid invitation or deployment response.');
    });

    test('rejects an oversized code', () async {
      await expectRejected('A' * 8193, 'Invalid invitation or deployment response.');
    });

    test('rejects a room code of the wrong shape', () async {
      await expectRejected(invite(inviteRoom: 'short'), 'Invalid invite code parameters.');
    });

    test('rejects an invitation that does not come from a host slot', () async {
      await expectRejected(invite(slot: 'B'), 'Invalid invite code parameters.');
    });

    test('rejects an invitation without its secret', () async {
      await expectRejected(invite(password: ''), 'Invalid invite code parameters.');
    });

    test('does not join when the host script cannot be verified', () async {
      await expectRejected(invite(), 'Could not connect to the host spreadsheet script.');
      expect(await const FlutterSecureStorage().readAll(), isEmpty, reason: 'no secret is stored');
    });
  });

  group('disconnecting', () {
    test('forgets the room, deletes the saved state and removes the stored secret', () async {
      // A guest (slot B) that is already connected starts no polling timer.
      File('${dir.path}/partner_sync_state.json').writeAsStringSync(jsonEncode({
        'isConnected': true,
        'roomCode': room,
        'mySlot': 'B',
        'webAppUrl': 'https://sync.example.test/exec',
        'partnerName': 'Asha',
        'partnerCurrency': 'INR',
      }));
      FlutterSecureStorage.setMockInitialValues({
        'partner-room-$room': jsonEncode(['synthetic-secret', 'synthetic-salt']),
        'user_pin_salt_1_x': 'unrelated',
      });
      container.listen(partnerSyncProvider, (_, __) {});
      for (var i = 0; i < 100 && !current().isConnected; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(current().isConnected, isTrue, reason: 'the saved connection was restored');
      expect(current().partnerName, 'Asha');
      expect(current().syncPassword, 'synthetic-secret');

      await notifier().disconnect();

      expect(current().isConnected, isFalse);
      expect(current().roomCode, isEmpty);
      expect(current().partnerName, isEmpty);
      expect(current().syncPassword, isNull);
      expect(File('${dir.path}/partner_sync_state.json').existsSync(), isFalse);
      expect(await const FlutterSecureStorage().readAll(), {'user_pin_salt_1_x': 'unrelated'});
    });

    test('can be called when nothing is connected', () async {
      await notifier().disconnect();

      expect(current().isConnected, isFalse);
    });
  });
}
