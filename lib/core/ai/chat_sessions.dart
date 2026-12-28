import 'package:sqflite/sqflite.dart';

typedef ChatSession = ({int id, String title, DateTime updatedAt});

/// The assistant's saved conversations. Pass the open ledger to every call and never keep it:
/// a restore replaces the database, and session ids from before it no longer hold.
class ChatSessions {
  static const _titleLength = 40;

  /// Creates what is missing and gives messages without a session a home. Call it at every open
  /// of the chat: a restored older backup has neither the table nor the column. There is no
  /// foreign key on purpose, so chat rows can never fail the reference check of a backup or restore.
  static Future<void> ensure(Database db) => db.transaction((txn) async {
        await txn.execute('''
          CREATE TABLE IF NOT EXISTS chatbot_message (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            text TEXT NOT NULL,
            is_me INTEGER NOT NULL,
            timestamp TEXT NOT NULL,
            chart_type TEXT
          )
        ''');
        await txn.execute('''
          CREATE TABLE IF NOT EXISTS chat_session (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            title TEXT NOT NULL,
            created_at TEXT NOT NULL,
            updated_at TEXT NOT NULL
          )
        ''');
        final columns = await txn.rawQuery('PRAGMA table_info(chatbot_message)');
        if (!columns.any((c) => c['name'] == 'session_id')) {
          await txn.execute('ALTER TABLE chatbot_message ADD COLUMN session_id INTEGER');
        }
        await txn.execute('CREATE INDEX IF NOT EXISTS idx_chatbot_message_session '
            'ON chatbot_message (session_id, id)');

        final loose = (await txn.rawQuery('SELECT MIN(timestamp) AS first, MAX(timestamp) AS last '
                'FROM chatbot_message WHERE session_id IS NULL'))
            .single;
        if (loose['first'] == null) return;
        final newest = await txn.query('chat_session',
            columns: ['id'], orderBy: 'updated_at DESC, id DESC', limit: 1);
        final home = newest.isNotEmpty
            ? newest.single['id']
            : await txn.insert('chat_session', {
                'title': 'Earlier chat',
                'created_at': loose['first'],
                'updated_at': loose['last'],
              });
        await txn.update('chatbot_message', {'session_id': home}, where: 'session_id IS NULL');
      });

  /// Newest first. [search] looks in the titles and in the user's own questions.
  static Future<List<ChatSession>> list(DatabaseExecutor db, {String search = ''}) async {
    final wanted = search.trim();
    // instr, not LIKE: % and _ are ordinary characters in a search.
    // shortcut: lower() folds A-Z only, use a folded column if accented letters must match either case.
    final rows = await db.query('chat_session',
        where: wanted.isEmpty
            ? null
            : 'instr(lower(title), lower(?)) > 0 OR id IN (SELECT session_id FROM chatbot_message '
                'WHERE is_me = 1 AND instr(lower(text), lower(?)) > 0)',
        whereArgs: wanted.isEmpty ? null : [wanted, wanted],
        orderBy: 'updated_at DESC, id DESC');
    return [
      for (final row in rows)
        (
          id: row['id'] as int,
          title: row['title'] as String,
          updatedAt: DateTime.parse(row['updated_at'] as String),
        ),
    ];
  }

  /// Call it when the first question is sent, not when an empty chat is opened.
  static Future<int> create(DatabaseExecutor db, String title) {
    final now = DateTime.now().toIso8601String();
    return db.insert('chat_session', {'title': title, 'created_at': now, 'updated_at': now});
  }

  /// A blank [title] keeps the present one.
  static Future<void> rename(DatabaseExecutor db, int sessionId, String title) async {
    final name = title.trim();
    if (name.isEmpty) return;
    await db.update('chat_session', {'title': name}, where: 'id = ?', whereArgs: [sessionId]);
  }

  static Future<void> delete(Database db, int sessionId) => db.transaction((txn) async {
        await txn.delete('chatbot_message', where: 'session_id = ?', whereArgs: [sessionId]);
        await txn.delete('chat_session', where: 'id = ?', whereArgs: [sessionId]);
      });

  static Future<void> deleteAll(Database db) => db.transaction((txn) async {
        await txn.delete('chatbot_message');
        await txn.delete('chat_session');
      });

  /// Saves a message, moves its session to the top and returns the message id. Throws a [StateError]
  /// when the session is gone, so an answer that arrives after a delete leaves no hidden row behind.
  static Future<int> addMessage(Database db, int sessionId,
          {required String text, required bool isMe, String? chartType}) =>
      db.transaction((txn) async {
        final now = DateTime.now().toIso8601String();
        final found = await txn.update('chat_session', {'updated_at': now},
            where: 'id = ?', whereArgs: [sessionId]);
        if (found == 0) throw StateError('The chat session no longer exists.');
        return txn.insert('chatbot_message', {
          'session_id': sessionId,
          'text': text,
          'is_me': isMe ? 1 : 0,
          'timestamp': now,
          'chart_type': chartType,
        });
      });

  /// One page of chatbot_message rows, newest first. Ask for one more than is shown to learn
  /// whether there are earlier ones, then pass the oldest shown id as [beforeId].
  static Future<List<Map<String, Object?>>> messages(DatabaseExecutor db, int sessionId,
          {int? beforeId, required int limit}) =>
      db.query('chatbot_message',
          where: beforeId == null ? 'session_id = ?' : 'session_id = ? AND id < ?',
          whereArgs: [sessionId, if (beforeId != null) beforeId],
          orderBy: 'id DESC',
          limit: limit);

  /// A one-line title from the first question.
  static String titleFrom(String question) {
    var title = question.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (title.isEmpty) return 'New chat';
    if (title.runes.length > _titleLength) {
      // One character more, so a word that ends exactly at the limit is kept whole.
      final start = String.fromCharCodes(title.runes.take(_titleLength + 1));
      final space = start.lastIndexOf(' ');
      // A long link after one short word is cut too, or only that word would be left.
      // shortcut: a joined emoji inside one very long word may be cut, use package:characters if it matters.
      final cut = space >= _titleLength ~/ 2
          ? start.substring(0, space)
          : String.fromCharCodes(title.runes.take(_titleLength));
      title = '${cut.replaceFirst(RegExp(r'[\s,;:.-]+$'), '')}…';
    }
    // The first letter may follow an emoji or a quote, but "5k rent" keeps its k.
    return title.replaceFirstMapped(RegExp(r'^[^\p{L}\p{N}]*\p{L}', unicode: true),
        (match) => match[0]!.toUpperCase());
  }
}
