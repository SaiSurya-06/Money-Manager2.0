import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:googleapis/drive/v3.dart' as drive;
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:money_manager/core/backup/drive_backup.dart';
import 'package:money_manager/core/database/database.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// The daily Google Drive backup, with two phones and a Drive that lives in memory.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late _Drive google;
  late DateTime now;
  late DriveBackup backup;
  late Map<String, Map<String, String>> secrets;
  var phone = '';

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  /// Continues on [name], as the app would after a start there: its own files, and nothing in memory.
  Future<void> use(String name) async {
    if (phone.isNotEmpty) secrets[phone] = await const FlutterSecureStorage().readAll();
    await AppDatabase.instance.close();
    phone = name;
    await Directory('${root.path}/$name').create();
    FlutterSecureStorage.setMockInitialValues({...?secrets[name]});
    backup = DriveBackup(
        api: () async => google.signedIn ? drive.DriveApi(MockClient(google.answer)) : null,
        signIn: () async => google.signedIn = true,
        clock: () => now);
  }

  setUp(() async {
    root = await Directory.systemTemp.createTemp('drive_backup_');
    google = _Drive();
    now = DateTime(2026, 12, 28, 9);
    secrets = {};
    phone = '';
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => '${root.path}/$phone',
    );
    await use('old');
  });

  tearDown(() async {
    await AppDatabase.instance.close();
    await root.delete(recursive: true);
  });

  Future<Database> db() => AppDatabase.instance.database;
  Future<void> profile(String currency) async => (await db()).insert('user_profile',
      {'name': phone, 'preferred_currency': currency, 'pin_hash': 'pin-of-$phone'});
  Future<void> spend(String title, int paise) async {
    final ledger = await db();
    if ((await ledger.query('account')).isEmpty) {
      await ledger.insert('account', {
        'name': 'Bank', 'type': 'Bank', 'balance': 1000.0, 'balance_minor': 100000,
        'initial_balance': 1000.0, 'initial_balance_minor': 100000,
        'icon': 'account_balance', 'color': '1E88E5', 'created_at': '2026-01-01',
      });
    }
    final food = (await ledger.query('category', where: "type = 'expense'", limit: 1)).single['id'];
    await ledger.insert('transaction_log', {
      'account_id': (await ledger.query('account')).first['id'], 'category_id': food, 'title': title,
      'amount': paise / 100, 'amount_minor': paise, 'type': 'expense', 'date': '2026-12-28', 'created_at': '2026-12-28',
    });
  }

  Future<List<Object?>> titles() async =>
      (await (await db()).query('transaction_log', orderBy: 'id')).map((r) => r['title']).toList();

  test('connecting stores the data, and a new phone gets all of it when it connects', () async {
    await profile('INR');
    await spend('Tea', 2050);
    expect(await backup.connect(), DriveOutcome.uploaded);
    expect(backup.status.value.lastBackup, now);

    await use('new');
    await profile('USD'); // what the first-run screen starts with
    expect(await backup.connect(), DriveOutcome.restored);

    expect(await titles(), ['Tea']);
    final ledger = await db();
    expect((await ledger.query('account')).single['balance_minor'], 97950);
    final owner = (await ledger.query('user_profile')).single;
    expect((owner['name'], owner['pin_hash']), ('new', 'pin-of-new'), reason: 'the PIN stays with the phone');
    expect(owner['preferred_currency'], 'INR', reason: 'rupees must not turn into dollars');
    expect(google.files, hasLength(1), reason: 'loading stores nothing');
  });

  test('what changed is stored when the app is opened or left, and nothing is sent without a change', () async {
    await spend('Tea', 2050);
    await backup.connect();
    google.calls.clear();
    expect(await backup.run(leaving: true), DriveOutcome.nothing);
    expect(google.calls, isEmpty);
    expect(await backup.run(), DriveOutcome.nothing);

    await spend('Lunch', 9900);
    expect(await backup.run(leaving: true), DriveOutcome.uploaded);
    expect(google.files, hasLength(1), reason: 'one file a day');

    await use('new');
    expect(await backup.connect(), DriveOutcome.restored);
    expect(await titles(), ['Tea', 'Lunch']);
  });

  test('a day later it is stored again, and only the last days are kept', () async {
    await spend('Tea', 2050);
    await backup.connect();
    for (var day = 0; day < 9; day++) {
      now = now.add(const Duration(days: 1));
      google.now = google.now.add(const Duration(days: 1));
      expect(await backup.run(), DriveOutcome.uploaded);
    }
    expect(google.files, hasLength(DriveBackup.keptFiles));
    expect(google.files.map((f) => f.name), contains('money_manager_backup_2027-01-06.db'));
    expect(google.files.map((f) => f.name), isNot(contains('money_manager_backup_2026-12-28.db')));
  });

  test('other files in the folder are not taken for a backup', () async {
    google.files.add(_File('csv', 'money_manager_backup.csv', null, [1], google.now.add(const Duration(days: 1))));
    await spend('Tea', 2050);
    expect(await backup.connect(), DriveOutcome.uploaded);
    expect(google.files, hasLength(2));
  });

  test('an empty phone never stores its empty data', () async {
    expect(await backup.connect(), DriveOutcome.nothing);
    expect(await backup.run(force: true), DriveOutcome.nothing);
    expect(google.files, isEmpty);
  });

  test('a phone with other data asks first, and stores nothing until it is answered', () async {
    await spend('Old phone', 1000);
    await backup.connect();
    await use('new');
    await spend('New phone', 2000);

    expect(await backup.connect(), DriveOutcome.newerOnDrive);
    expect(await backup.run(force: true), DriveOutcome.newerOnDrive);
    expect(await backup.run(leaving: true), DriveOutcome.newerOnDrive);
    expect(google.files, hasLength(1));
    expect(await titles(), ['New phone']);

    expect(await backup.keepThisPhone(), DriveOutcome.uploaded);
    expect(google.files, hasLength(2), reason: 'the backup of the old phone is still there');

    // The old phone is asked in its turn, and can load the newer data.
    await use('old');
    expect(await backup.run(), DriveOutcome.newerOnDrive);
    expect((await backup.restoreNewest()).success, isTrue);
    expect(await titles(), ['New phone']);
    expect(await backup.run(), isNot(DriveOutcome.newerOnDrive));
  });

  test('without internet nothing is lost, and the next try stores it', () async {
    await spend('Tea', 2050);
    await backup.connect();
    await spend('Lunch', 9900);
    google.offline = true;
    expect(await backup.run(), DriveOutcome.failed);
    expect((backup.status.value.failed, backup.status.value.connected), (true, true));
    expect((await backup.restoreNewest()).success, isFalse);
    expect(await titles(), ['Tea', 'Lunch']);

    google.offline = false;
    expect(await backup.run(), DriveOutcome.uploaded);
    expect(backup.status.value.failed, isFalse);
  });

  test('when Google ends the sign-in, the user is told to connect again', () async {
    await spend('Tea', 2050);
    await backup.connect();
    google.signedIn = false;
    expect(await backup.run(), DriveOutcome.failed);
    expect(backup.status.value.signInNeeded, isTrue);
  });

  test('a damaged backup leaves the phone as it was', () async {
    await spend('Tea', 2050);
    await backup.connect();
    google.files.single.bytes = utf8.encode('SQLite format 3, cut off' * 20);
    final result = await backup.restoreNewest();
    expect(result.success, isFalse);
    expect(result.errorMessage, isNot(contains('Exception')));
    expect(await titles(), ['Tea']);
  });

  test('a phone that is disconnected stores nothing', () async {
    await spend('Tea', 2050);
    await backup.connect();
    await backup.disconnect();
    await spend('Lunch', 9900);
    google.calls.clear();
    expect(await backup.run(force: true), DriveOutcome.nothing);
    expect(google.calls, isEmpty);
    expect(backup.status.value.connected, isFalse);
  });
}

class _File {
  _File(this.id, this.name, this.properties, this.bytes, this.modified);
  final String id;
  final String? name;
  final Object? properties;
  List<int> bytes;
  DateTime modified;
}

/// The few requests the app makes, answered the way Google Drive does.
class _Drive {
  final files = <_File>[];
  final calls = <String>[];
  bool signedIn = false;
  bool offline = false;
  DateTime now = DateTime.utc(2026, 12, 28, 4);
  int _ids = 0;

  Future<http.Response> answer(http.Request request) async {
    calls.add('${request.method} ${request.url.path}');
    if (offline) throw const SocketException('offline');
    now = now.add(const Duration(seconds: 1));
    final id = request.url.pathSegments.last;
    switch (request.method) {
      case 'GET' when id == 'files':
        expect(request.url.queryParameters['spaces'], 'appDataFolder');
        final newestFirst = [...files]..sort((a, b) => b.modified.compareTo(a.modified));
        return _json({
          'files': [
            for (final f in newestFirst)
              {
                'id': f.id, 'name': f.name, 'modifiedTime': f.modified.toIso8601String(),
                if (f.properties != null) 'appProperties': f.properties, // Drive leaves empty fields out
              },
          ],
        });
      case 'GET':
        return http.Response.bytes(files.firstWhere((f) => f.id == id).bytes, 200,
            headers: {'content-type': 'application/octet-stream'});
      case 'DELETE':
        files.removeWhere((f) => f.id == id);
        return http.Response('', 204);
      default: // POST and PATCH: a JSON part, then the file in base64
        final boundary = RegExp('boundary="?([^";]+)').firstMatch(request.headers['content-type']!)![1]!;
        final parts = request.body.split('--$boundary').where((part) => part.contains('\r\n\r\n')).toList();
        String body(String part) => part.substring(part.indexOf('\r\n\r\n') + 4).trim();
        final about = jsonDecode(body(parts[0])) as Map<String, dynamic>;
        final bytes = base64.decode(body(parts[1]));
        if (request.method == 'POST') {
          expect(about['parents'], ['appDataFolder']);
          files.add(_File('f${_ids++}', about['name'] as String?, about['appProperties'], bytes, now));
          return _json({'id': files.last.id});
        }
        final file = files.firstWhere((f) => f.id == id);
        file
          ..bytes = bytes
          ..modified = now;
        return _json({'id': id});
    }
  }

  http.Response _json(Object body) =>
      http.Response(jsonEncode(body), 200, headers: {'content-type': 'application/json; charset=utf-8'});
}
