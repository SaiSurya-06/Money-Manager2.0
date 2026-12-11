import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:money_manager/core/sync/snapshot_transport.dart';

void main() {
  final endpoint = Uri.parse('https://script.google.com/macros/s/test/exec');
  const room = 'abcdefghijklmnopqrstuvwx';

  test('capability follows only the Google ContentService redirect', () async {
    var requests = 0;
    await http.runWithClient(() async {
      expect(await getPartnerCapability(endpoint, '3'), 'ok:snapshot-v3');
      expect(requests, 2);
    },
        () => MockClient((request) async {
              requests++;
              expect(request.method, 'GET');
              expect(request.followRedirects, isFalse);
              if (request.url.host == 'script.google.com') {
                expect(request.url.queryParameters,
                    {'action': 'test', 'client': '3'});
                return http.Response('', 302, headers: {
                  'location': 'https://script.googleusercontent.com/response',
                });
              }
              expect(request.url.host, 'script.googleusercontent.com');
              return http.Response('ok:snapshot-v3', 200);
            }));
  });

  test('preflight expects a denied download from a fresh room', () async {
    final transport = SnapshotTransport(endpoint, room, 'synthetic');
    await http.runWithClient(
      transport.verifyHostSetup,
      () => MockClient((request) async {
        expect(request.method, 'POST');
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        expect(body.keys.toSet(),
            {'protocol', 'room', 'slot', 'token', 'operation'});
        expect(body['operation'], 'download');
        return http.Response('{"status":"denied"}', 200,
            headers: {'content-type': 'application/json'});
      }),
    );
  });

  test('spreadsheet access failure identifies the stage without server details',
      () async {
    final transport = SnapshotTransport(endpoint, room, 'synthetic');
    await http.runWithClient(() async {
      await expectLater(
        transport.verifyHostSetup(),
        throwsA(isA<FormatException>().having(
          (error) => error.message,
          'message',
          allOf(contains('Host preflight'), contains('spreadsheet'),
              isNot(contains('private-id'))),
        )),
      );
    },
        () => MockClient((_) async => http.Response(
              '{"status":"spreadsheet-unavailable","details":"private-id"}',
              200,
              headers: {'content-type': 'application/json'},
            )));
  });

  test('rejects a Google sign-in redirect without contacting it', () async {
    await http.runWithClient(() async {
      await expectLater(
        getPartnerCapability(endpoint, '3'),
        throwsA(isA<FormatException>().having(
          (error) => error.message,
          'message',
          contains('Google sign-in'),
        )),
      );
    },
        () => MockClient((request) async {
              expect(request.url.host, 'script.google.com');
              return http.Response('', 302, headers: {
                'location': 'https://accounts.google.com/?continue=private',
              });
            }));
  });
}
