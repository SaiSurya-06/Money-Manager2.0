import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:money_manager/core/ai/chat_sessions.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Chat sessions storage. Invented INR data only.
void main() {
  late Database db;

  setUpAll(sqfliteFfiInit);

  Future<Database> open(String path) => databaseFactoryFfi.openDatabase(path,
      options: OpenDatabaseOptions(singleInstance: false));

  setUp(() async => db = await open(inMemoryDatabasePath));
  tearDown(() => db.close());

  /// The table as chatbot_page.dart created it before sessions existed.
  Future<void> oldTable(Database db) => db.execute('''
        CREATE TABLE IF NOT EXISTS chatbot_message (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          text TEXT NOT NULL,
          is_me INTEGER NOT NULL,
          timestamp TEXT NOT NULL,
          chart_type TEXT
        )
      ''');

  Future<void> oldRow(Database db, String text, String timestamp, {bool isMe = true, String? chart}) =>
      db.insert('chatbot_message',
          {'text': text, 'is_me': isMe ? 1 : 0, 'timestamp': timestamp, 'chart_type': chart});

  Future<List<Object?>> texts(int session, {int? beforeId, int limit = 61}) async => [
        for (final row in await ChatSessions.messages(db, session, beforeId: beforeId, limit: limit))
          row['text']
      ];

  Future<void> ask(int session, String text) =>
      ChatSessions.addMessage(db, session, text: text, isMe: true);

  Future<List<String>> titles([String search = '']) async =>
      [for (final session in await ChatSessions.list(db, search: search)) session.title];

  group('ensure', () {
    test('a fresh database gets the tables, the column and the index, and no session', () async {
      await ChatSessions.ensure(db);
      await ChatSessions.ensure(db);
      expect(await ChatSessions.list(db), isEmpty);
      final columns = await db.rawQuery('PRAGMA table_info(chatbot_message)');
      expect(columns.where((c) => c['name'] == 'session_id').length, 1);
      final index = await db.rawQuery('PRAGMA index_info(idx_chatbot_message_session)');
      expect([for (final c in index) c['name']], ['session_id', 'id']);
    });

    test('old history moves unchanged into one session with its own dates', () async {
      await oldTable(db);
      await oldRow(db, 'UAT how much on food', '2026-11-02T10:00:00.000', chart: 'pie');
      await oldRow(db, 'UAT an answer', '2026-11-05T10:00:00.000', isMe: false);
      final before = await db.query('chatbot_message', orderBy: 'id');

      await ChatSessions.ensure(db);
      await ChatSessions.ensure(db);

      final session = (await ChatSessions.list(db)).single;
      expect(session.title, 'Earlier chat');
      expect(session.updatedAt, DateTime(2026, 11, 5, 10));
      expect((await db.query('chat_session')).single['created_at'], '2026-11-02T10:00:00.000');
      expect(await db.query('chatbot_message', orderBy: 'id'),
          [for (final row in before) {...row, 'session_id': session.id}]);
    });

    test('rows without a session join the newest session, not a second "Earlier chat"', () async {
      await ChatSessions.ensure(db);
      final a = await ChatSessions.create(db, 'UAT A');
      final b = await ChatSessions.create(db, 'UAT B');
      await db.update('chat_session', {'updated_at': '2026-01-01T00:00:00.000'},
          where: 'id = ?', whereArgs: [b]);
      await oldRow(db, 'UAT loose', '2026-12-01T10:00:00.000');
      await ChatSessions.ensure(db);
      expect(await texts(a), ['UAT loose']);
      expect(await texts(b), isEmpty);
      expect((await titles()).length, 2);
    });

    test('two calls at once are safe', () async {
      await oldTable(db);
      await oldRow(db, 'UAT q', '2026-11-02T10:00:00.000');
      await Future.wait([ChatSessions.ensure(db), ChatSessions.ensure(db)]);
      expect(await titles(), ['Earlier chat']);
    });

    test('a copied database file keeps sessions and passes the backup checks', () async {
      final dir = await Directory.systemTemp.createTemp('chat_sessions_');
      try {
        await ChatSessions.ensure(db);
        final id = await ChatSessions.create(db, 'UAT kept');
        await ask(id, 'UAT question');
        final path = '${dir.path}/copy.db';
        await db.execute('VACUUM INTO ?', [path]);
        await db.close();
        db = await open(path);
        expect((await db.rawQuery('PRAGMA quick_check')).single.values.single, 'ok');
        expect(await db.rawQuery('PRAGMA foreign_key_check'), isEmpty);
        await ChatSessions.ensure(db);
        expect((await ChatSessions.list(db)).single.id, id);
        expect(await texts(id), ['UAT question']);
      } finally {
        await db.close();
        await dir.delete(recursive: true);
      }
    });
  });

  group('messages', () {
    setUp(() => ChatSessions.ensure(db));

    test('pages of 60 reach every message once and stay inside the session', () async {
      final a = await ChatSessions.create(db, 'UAT A');
      final b = await ChatSessions.create(db, 'UAT B');
      for (var i = 0; i < 130; i++) {
        await ask(a, 'a$i');
        if (i.isEven) await ask(b, 'b$i');
      }
      final seen = <Object?>[];
      final sizes = <int>[];
      int? before;
      while (true) {
        final rows = await ChatSessions.messages(db, a, beforeId: before, limit: 61);
        final shown = rows.take(60).toList();
        sizes.add(shown.length);
        seen.addAll(shown.map((row) => row['text']));
        if (rows.length <= 60) break;
        before = shown.last['id'] as int;
      }
      expect(sizes, [60, 60, 10]);
      expect(seen, [for (var i = 129; i >= 0; i--) 'a$i']);
      expect((await texts(b, limit: 200)).length, 65);
    });

    test('a message is stored whole and moves its session to the top', () async {
      final a = await ChatSessions.create(db, 'UAT A');
      await ChatSessions.create(db, 'UAT B');
      await db.update('chat_session', {'updated_at': '2026-01-01T00:00:00.000'});
      expect(await titles(), ['UAT B', 'UAT A']);
      final id = await ChatSessions.addMessage(db, a, text: 'UAT answer', isMe: false, chartType: 'bar');
      expect(await titles(), ['UAT A', 'UAT B']);
      final row = (await ChatSessions.messages(db, a, limit: 1)).single;
      expect([row['id'], row['session_id'], row['text'], row['is_me'], row['chart_type']],
          [id, a, 'UAT answer', 0, 'bar']);
      expect(DateTime.parse(row['timestamp'] as String), (await ChatSessions.list(db)).first.updatedAt);
    });

    test('delete removes one session with its messages, and a late answer is refused', () async {
      final a = await ChatSessions.create(db, 'UAT A');
      final b = await ChatSessions.create(db, 'UAT B');
      await ask(a, 'a');
      await ask(b, 'b');
      await ChatSessions.delete(db, a);
      expect(await titles(), ['UAT B']);
      await expectLater(ask(a, 'late'), throwsStateError);
      expect([for (final row in await db.query('chatbot_message')) row['text']], ['b']);
      expect(await ChatSessions.create(db, 'UAT C'), greaterThan(b), reason: 'ids are not used again');
    });

    test('deleteAll leaves nothing, and ensure does not bring a session back', () async {
      await ask(await ChatSessions.create(db, 'UAT A'), 'a');
      await ChatSessions.deleteAll(db);
      await ChatSessions.ensure(db);
      expect(await db.query('chatbot_message'), isEmpty);
      expect(await titles(), isEmpty);
    });
  });

  group('list', () {
    setUp(() => ChatSessions.ensure(db));

    test('rename changes one title, and a blank name keeps it', () async {
      final a = await ChatSessions.create(db, 'UAT A');
      await ChatSessions.create(db, 'UAT B');
      await ChatSessions.rename(db, a, '  UAT Trip  ');
      await ChatSessions.rename(db, a, ' \n ');
      expect(await titles(), ['UAT B', 'UAT Trip']);
    });

    test('search reads titles and questions, not answers, with % _ and quotes as plain text', () async {
      final a = await ChatSessions.create(db, 'UAT 50% off');
      final b = await ChatSessions.create(db, 'UAT file_name');
      await ask(a, "Is Ravi's RENT due?");
      await ask(a, 'rent again');
      await ChatSessions.addMessage(db, b, text: 'The rent is paid', isMe: false);
      expect(await titles('rent'), ['UAT 50% off']);
      expect(await titles("ravi's"), ['UAT 50% off']);
      expect(await titles('%'), ['UAT 50% off']);
      expect(await titles('_'), ['UAT file_name']);
      expect(await titles(r'\'), isEmpty);
      expect(await titles(' uat '), ['UAT file_name', 'UAT 50% off']);
      expect((await titles('  ')).length, 2);
    });
  });

  test('titleFrom gives a short single-line title', () {
    const title = ChatSessions.titleFrom;
    expect(title('  how much\n\tdid i   spend? '), 'How much did i spend?');
    expect(title(''), 'New chat');
    expect(title(' \n '), 'New chat');
    expect(title('how much did i spend on food and travel in november'),
        'How much did i spend on food and travel…');
    expect(title('can i afford a new phone this month, or should i wait'), 'Can i afford a new phone this month, or…');
    expect(title('can i afford a new phone in this month, or wait'), 'Can i afford a new phone in this month…');
    expect(title('${'a' * 40} b'), 'A${'a' * 39}…', reason: 'a word that ends at the limit stays whole');
    expect(title('a' * 40), 'A${'a' * 39}');
    expect(title('x' * 90), 'X${'x' * 39}…');
    expect(title('see ${'x' * 90}'), 'See ${'x' * 36}…');
    expect(title('\u{1F4B8}' * 50), '${'\u{1F4B8}' * 40}…', reason: 'no emoji is cut in half');
    expect(title('\u{1F4B8} rent due?'), '\u{1F4B8} Rent due?');
    expect(title('5k rent ok?'), '5k rent ok?');
    expect(title('ఈ నెల ఖర్చు ఎంత?'), 'ఈ నెల ఖర్చు ఎంత?');
  });
}
