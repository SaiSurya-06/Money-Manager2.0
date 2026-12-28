import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/core/utils/share_code_encoder.dart';
import 'package:money_manager/pages/partners/partners_page.dart';
import 'package:money_manager/pages/partners/widgets/join_consent.dart';
import 'package:money_manager/providers/partner_sync_provider.dart';

/// Audit v2 No. 20: joining a room asks first, and a repeated scan reading
/// cannot close more than one screen.
class _RecordingPartners extends PartnerSyncNotifier {
  _RecordingPartners(super.ref);

  final joined = <String>[];

  @override
  Future<bool> joinWithInviteCode(String inviteCode) async {
    joined.add(inviteCode);
    return false;
  }
}

String _invite(String url) => ShareCodeEncoder.encode({
      'url': url,
      'room': 'Ab12Cd',
      'slot': 'A',
      'password': 'synthetic-password',
      'salt': 'synthetic-salt',
    });

void main() {
  testWidgets('Join shows the server and what is shared, and sends nothing until confirmed (#20)',
      (tester) async {
    tester.view.physicalSize = const Size(1200, 3200);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    late _RecordingPartners partners;
    await tester.pumpWidget(ProviderScope(
      overrides: [partnerSyncProvider.overrideWith((ref) => partners = _RecordingPartners(ref))],
      child: const MaterialApp(home: PartnersPage()),
    ));
    await tester.pump(const Duration(seconds: 1));

    await tester.tap(find.text('Join with Code'));
    await tester.pump(const Duration(seconds: 1));
    final code = _invite('https://sync.example.test/exec');
    await tester.enterText(find.byType(TextField), code);
    await tester.pump();

    await tester.tap(find.text('Connect & Sync'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Join this room?'), findsOneWidget);
    expect(find.text('sync.example.test'), findsOneWidget);
    expect(find.textContaining('accounts you have marked as shared'), findsOneWidget);
    expect(partners.joined, isEmpty, reason: 'nothing is sent before the answer');

    await tester.tap(find.text('Cancel'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(partners.joined, isEmpty);

    await tester.tap(find.text('Connect & Sync'));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('Join and share'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(partners.joined, [code]);
  });

  testWidgets('A code that cannot be read never reaches the network (#20)', (tester) async {
    tester.view.physicalSize = const Size(1200, 3200);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    late _RecordingPartners partners;
    await tester.pumpWidget(ProviderScope(
      overrides: [partnerSyncProvider.overrideWith((ref) => partners = _RecordingPartners(ref))],
      child: const MaterialApp(home: PartnersPage()),
    ));
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('Join with Code'));
    await tester.pump(const Duration(seconds: 1));
    await tester.enterText(find.byType(TextField), 'not-an-invite');
    await tester.pump();
    await tester.tap(find.text('Connect & Sync'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Join this room?'), findsNothing);
    expect(partners.joined, isEmpty);
  });

  test('disclosure names the host, flags plain http, and ignores unusable codes (#20)', () {
    final secure = InviteDisclosure.from(_invite('https://sync.example.test:8443/exec'))!;
    expect(secure.host, 'sync.example.test');
    expect(secure.secure, isTrue);
    expect(InviteDisclosure.from(_invite('http://192.0.2.10:3000'))!.secure, isFalse);
    expect(InviteDisclosure.from(_invite('not a url')), isNull);
    expect(InviteDisclosure.from('garbage'), isNull);
  });

  test('a camera that keeps reporting the same code is taken once (#20)', () {
    final scan = FirstScan();
    expect(scan.take([null, '']), isNull);
    expect(scan.take([null, 'first', 'second']), 'first');
    expect(scan.take(['first']), isNull);
    expect(scan.take(['third']), isNull);
  });
}
