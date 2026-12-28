import 'package:flutter/material.dart';
import 'package:sqflite/sqflite.dart' show Database;

import '../../../core/ai/chat_sessions.dart';
import '../../../core/database/database.dart';
import '../../../core/utils/app_logger.dart';
import '../../../theme/app_theme.dart';
import '../../../widgets/common/toast_notification.dart';
import 'chat_text.dart';

/// The saved chats. The Scaffold builds it anew each time it opens, so the list is read fresh.
class ChatHistoryDrawer extends StatefulWidget {
  const ChatHistoryDrawer({super.key, required this.current, required this.onOpen, required this.onNew});

  /// The chat on the screen; null for a new one.
  final int? current;
  final void Function(int sessionId) onOpen;
  final VoidCallback onNew;

  @override
  State<ChatHistoryDrawer> createState() => _ChatHistoryDrawerState();
}

class _ChatHistoryDrawerState extends State<ChatHistoryDrawer> {
  String _search = '';
  List<ChatSession>? _sessions;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final search = _search;
    List<ChatSession>? found;
    try {
      found = await ChatSessions.list(await AppDatabase.instance.database, search: search);
    } catch (e) {
      AppLogger.w('Saved chats could not be listed: ${e.runtimeType}', tag: 'ChatHistoryDrawer');
    }
    // A slower, earlier search does not replace the newest one.
    if (!mounted || search != _search) return;
    setState(() {
      _sessions = found ?? _sessions;
      _failed = found == null;
    });
  }

  /// Runs [work] on the saved chats, then lists them again.
  Future<void> _change(Future<void> Function(Database db) work) async {
    try {
      await work(await AppDatabase.instance.database);
    } catch (e) {
      AppLogger.w('Saved chats could not be changed: ${e.runtimeType}', tag: 'ChatHistoryDrawer');
      if (mounted) ToastNotification.show(context, "That couldn't be saved. Please try again.", isError: true);
    }
    if (mounted) await _load();
  }

  Future<bool> _sure(String title, String text, String action) async =>
      await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          scrollable: true,
          title: Text(title),
          content: Text(text),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              style: TextButton.styleFrom(foregroundColor: AppPalette.of(dialogContext).expense),
              child: Text(action),
            ),
          ],
        ),
      ) ??
      false;

  Future<void> _rename(ChatSession session) async {
    var title = session.title;
    final renamed = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        scrollable: true,
        title: const Text('Rename chat'),
        content: TextFormField(
          initialValue: title,
          autofocus: true,
          maxLength: 80,
          decoration: const InputDecoration(labelText: 'Name'),
          onChanged: (value) => title = value,
          onFieldSubmitted: (value) => Navigator.pop(dialogContext, value),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Cancel')),
          ElevatedButton(onPressed: () => Navigator.pop(dialogContext, title), child: const Text('Save')),
        ],
      ),
    );
    if (renamed == null || !mounted) return;
    await _change((db) => ChatSessions.rename(db, session.id, renamed));
  }

  Future<void> _delete(ChatSession session) async {
    if (!await _sure('Delete this chat?', '"${session.title}" and its answers will be deleted. This cannot be undone.',
            'Delete') ||
        !mounted) {
      return;
    }
    // The screen leaves the chat before it is deleted, so no question can be saved to it meanwhile.
    if (session.id == widget.current) widget.onNew();
    await _change((db) => ChatSessions.delete(db, session.id));
  }

  Future<void> _clearAll() async {
    if (!await _sure('Clear conversation history?',
            'Every saved question and answer will be deleted. This cannot be undone.', 'Clear') ||
        !mounted) {
      return;
    }
    widget.onNew();
    await _change(ChatSessions.deleteAll);
  }

  void _leaveFor(VoidCallback next) {
    Scaffold.of(context).closeDrawer();
    next();
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final palette = AppPalette.of(context);
    final now = DateTime.now();
    final sessions = _sessions;
    // A heading before the first chat of each group.
    final rows = <Object>[];
    String? group;
    for (final session in sessions ?? const <ChatSession>[]) {
      final its = chatGroup(session.updatedAt, now);
      if (its != group) rows.add(group = its);
      rows.add(session);
    }
    final note = _failed
        ? "I couldn't read your saved chats just now."
        : sessions == null
            ? null
            : sessions.isEmpty
                ? (_search.trim().isEmpty ? 'Your chats will be kept here.' : 'No chat matches that.')
                : null;

    return Drawer(
      child: SafeArea(
        child: Column(
          children: [
            ListTile(
              leading: Icon(Icons.edit_square, color: palette.gold),
              title: const Text('New chat'),
              onTap: () => _leaveFor(widget.onNew),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: TextField(
                textInputAction: TextInputAction.search,
                decoration: const InputDecoration(hintText: 'Search chats', prefixIcon: Icon(Icons.search)),
                onChanged: (value) {
                  _search = value;
                  _load();
                },
              ),
            ),
            if (note != null)
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(note, style: text.bodyMedium?.copyWith(color: palette.muted)),
              ),
            Expanded(
              child: ListView.builder(
                // While searching, the last chats can be scrolled out from behind the keyboard, which then closes.
                padding: EdgeInsets.fromLTRB(8, 0, 8, MediaQuery.viewInsetsOf(context).bottom),
                keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                itemCount: rows.length,
                itemBuilder: (context, i) {
                  final row = rows[i];
                  if (row is String) {
                    return Padding(
                      padding: const EdgeInsets.fromLTRB(8, 16, 8, 4),
                      child: Semantics(
                        header: true,
                        child: Text(row, style: text.labelMedium),
                      ),
                    );
                  }
                  final session = row as ChatSession;
                  return ListTile(
                    contentPadding: const EdgeInsets.only(left: 8),
                    selected: session.id == widget.current,
                    titleTextStyle: text.bodyMedium,
                    title: Text(session.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                    onTap: () => _leaveFor(() => widget.onOpen(session.id)),
                    trailing: PopupMenuButton<void Function()>(
                      tooltip: 'Chat options',
                      icon: Icon(Icons.more_vert, color: palette.muted),
                      onSelected: (action) => action(),
                      itemBuilder: (_) => [
                        PopupMenuItem(value: () => _rename(session), child: const Text('Rename')),
                        PopupMenuItem(
                          value: () => _delete(session),
                          child: Text('Delete', style: TextStyle(color: palette.expense)),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
            const Divider(height: 1),
            ListTile(
              leading: const Icon(Icons.delete_sweep),
              title: const Text('Clear all chats'),
              iconColor: palette.expense,
              textColor: palette.expense,
              enabled: sessions != null && (sessions.isNotEmpty || _search.isNotEmpty),
              onTap: _clearAll,
            ),
          ],
        ),
      ),
    );
  }
}
