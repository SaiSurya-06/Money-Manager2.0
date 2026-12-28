import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/core/sync/snapshot_transport.dart';
import 'package:money_manager/core/utils/encryption_service.dart';
import 'package:money_manager/models/account.dart';
import 'package:money_manager/models/category.dart';
import 'package:money_manager/models/transaction.dart';
import 'package:money_manager/models/user_profile.dart';
import 'package:money_manager/pages/partners/widgets/invite_secret_gate.dart';
import 'package:money_manager/providers/partner_sync_provider.dart';

/// Day 4 (#37 #74 #108). Two synthetic profiles with INR data.
void main() {
  group('self-hosted sync token (NEW-024)', () {
    const url = 'https://sync.example.test/?tenant=a';
    String? token(String room, String? password, [String at = url]) =>
        selfHostedSyncHeaders(at, room, password)['x-auth-token'];

    test('both partners derive the same token from the invite', () {
      expect(token('Ab12Cd', 'synthetic-secret'), matches(RegExp(r'^[a-f0-9]{64}$')));
      expect(token('Ab12Cd', 'synthetic-secret'), token('Ab12Cd', 'synthetic-secret'));
    });

    test('the token depends on the room and the secret, and is not the secret', () {
      final t = token('Ab12Cd', 'synthetic-secret');
      expect(t, isNot(token('Zz98Yy', 'synthetic-secret')));
      expect(t, isNot(token('Ab12Cd', 'another-secret')));
      expect(selfHostedSyncHeaders(url, 'Ab12Cd', 'synthetic-secret').toString(),
          isNot(contains('synthetic-secret')));
    });

    test('the token goes in a header, never the URL, and Apps Script gets none', () {
      expect(selfHostedSyncHeaders(url, 'Ab12Cd', 's').keys, ['x-auth-token']);
      expect(token('Ab12Cd', 's', 'https://script.google.com/macros/s/x/exec'), isNull);
      expect(token('Ab12Cd', null), isNull);
    });
  });

  final when = DateTime(2026, 12, 17);

  Account account(int id, String name, {required bool shared}) => Account(
        id: id, name: name, type: 'Bank', balance: 1000.50, icon: 'x', color: '#000000',
        isShared: shared, createdAt: when,
      );

  Transaction tx(int id, int accountId, String title,
          {bool private = false, int? parent, int? to, String type = 'expense'}) =>
      Transaction(
        id: id, accountId: accountId, categoryId: 1, title: title, amount: 125.25, type: type,
        date: when, recurrence: 'none', isPrivate: private, parentId: parent,
        transferToAccountId: to, createdAt: when,
      );

  Map<String, dynamic> received(String owner, {required DateTime sentAt}) {
    final payload = buildPartnerPayload(
      profile: null,
      accounts: [
        account(1, '$owner shared bank', shared: true),
        account(2, '$owner private savings', shared: false),
      ],
      transactions: [
        tx(10, 1, '$owner groceries'),
        tx(11, 1, '$owner gift surprise', private: true),
        tx(12, 2, '$owner savings interest', type: 'income'),
        tx(13, 1, '$owner to savings', type: 'transfer', to: 2),
        tx(14, 1, '$owner private split', private: true),
        tx(15, 1, '$owner private split part', private: true, parent: 14),
        // A part whose own flag was never set still follows its private parent.
        tx(16, 1, '$owner stale split part', parent: 14),
        tx(17, 1, '$owner open split'),
        tx(18, 1, '$owner open split part', parent: 17),
      ],
      categories: const [Category(id: 1, name: 'Food', icon: '', color: '', isDefault: false)],
      sentAt: sentAt,
    );
    // Through the real encryption, as the partner's device reads it.
    final crypto = EncryptionService.instance;
    final ciphertext = crypto.encrypt(jsonEncode(payload), 'synthetic-room-password', 'synthetic-salt');
    expect(ciphertext, isNot(contains(owner)));
    return jsonDecode(crypto.decrypt(ciphertext, 'synthetic-room-password', 'synthetic-salt'))
        as Map<String, dynamic>;
  }

  group('#37 what a partner receives', () {
    for (final owner in ['Asha', 'Ravi']) {
      test('from $owner: shared items arrive and private ones do not', () {
        final seen = received(owner, sentAt: when);
        expect([for (final a in seen['accounts'] as List) a['name']], ['$owner shared bank']);
        expect([for (final t in seen['transactions'] as List) t['t']],
            unorderedEquals(['$owner groceries', '$owner open split part']));
        final text = jsonEncode(seen);
        for (final hidden in [
          'private savings', 'gift surprise', 'savings interest', 'to savings',
          'private split', 'stale split part',
        ]) {
          expect(text, isNot(contains(hidden)), reason: hidden);
        }
      });
    }

    test('an account that is switched off takes its transactions with it', () {
      final payload = buildPartnerPayload(
        profile: null,
        accounts: [account(1, 'Bank', shared: false)],
        transactions: [tx(10, 1, 'groceries')],
        categories: const [],
        sentAt: when,
      );
      expect(payload['accounts'], isEmpty);
      expect(payload['transactions'], isEmpty);
    });

    test('profile details come from the sending profile', () {
      final payload = buildPartnerPayload(
        profile: UserProfile(
          name: 'UAT TEST', preferredCurrency: 'INR', pinHash: 'synthetic', themePreference: 'dark',
          biometricEnabled: false, reminderEnabled: false, reminderTime: '20:00',
        ),
        accounts: const [], transactions: const [], categories: const [], sentAt: when,
      );
      expect((payload['profile'] as Map)['currency'], 'INR');
    });
  });

  group('#108 snapshot freshness', () {
    const room = 'abcdefghijklmnopqrstuvwx';

    test('the send time is inside the encrypted snapshot', () {
      expect(received('Asha', sentAt: when)['sent_at'], when.millisecondsSinceEpoch);
    });

    test('newer and repeated snapshots are accepted', () {
      final first = acceptPartnerSnapshotStamp(null, room, 1000);
      expect(first, '$room:1000');
      expect(acceptPartnerSnapshotStamp(first, room, 1000), '$room:1000');
      expect(acceptPartnerSnapshotStamp(first, room, 2000), '$room:2000');
    });

    test('an older snapshot is refused with a message', () {
      expect(
        () => acceptPartnerSnapshotStamp('$room:2000', room, 1999),
        throwsA(isA<FormatException>().having((e) => e.message, 'message', contains('older'))),
      );
    });

    test('an undated snapshot is accepted only until a dated one has arrived', () {
      expect(acceptPartnerSnapshotStamp(null, room, null), isNull);
      expect(
        () => acceptPartnerSnapshotStamp('$room:2000', room, null),
        throwsA(isA<FormatException>().having((e) => e.message, 'message', contains('no send time'))),
      );
    });

    test('a new room starts again', () {
      expect(acceptPartnerSnapshotStamp('$room:2000', 'zyxwvutsrqponmlkjihgfedc', 5),
          'zyxwvutsrqponmlkjihgfedc:5');
    });
  });

  group('#74 invite code', () {
    Future<void> open(WidgetTester tester) => tester.pumpWidget(const MaterialApp(
          home: Scaffold(body: InviteSecretGate(child: Text('SYNTHETIC-INVITE'))),
        ));

    testWidgets('is hidden until the warning has been read and accepted', (tester) async {
      await open(tester);
      expect(find.text('SYNTHETIC-INVITE'), findsNothing);
      await tester.tap(find.text('Show invite code'));
      await tester.pumpAndSettle();
      expect(find.textContaining('This code is a secret'), findsOneWidget);
      expect(find.text('SYNTHETIC-INVITE'), findsNothing);
      await tester.tap(find.text('Show code'));
      await tester.pumpAndSettle();
      expect(find.text('SYNTHETIC-INVITE'), findsOneWidget);
      expect(find.textContaining('create a new room'), findsOneWidget);
    });

    testWidgets('stays hidden when the warning is cancelled', (tester) async {
      await open(tester);
      await tester.tap(find.text('Show invite code'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.text('SYNTHETIC-INVITE'), findsNothing);
    });
  });

  group('server wording (Audit v2 No. 86)', () {
    final script = Uri.parse('https://script.google.com/macros/s/x/exec');
    final own = Uri.parse('https://sync.example.test/');

    test('a self-hosted server is never described as a Google deployment', () {
      for (final status in [401, 403, 404, 410, 418, 429, 500, 503]) {
        final text = serverStatusMessage(own, status);
        expect(text, isNot(contains('Google')), reason: '$status');
        expect(text, isNot(contains('Apps Script')), reason: '$status');
        expect(text, isNot(contains('Web App')), reason: '$status');
      }
      expect(serverStatusMessage(own, 401), contains('refused access'));
    });

    test('Apps Script hosts keep the Google guidance', () {
      expect(serverStatusMessage(script, 403), contains('Google denied Web App access'));
      expect(serverStatusMessage(script, 404), contains('/exec'));
    });
  });
}
