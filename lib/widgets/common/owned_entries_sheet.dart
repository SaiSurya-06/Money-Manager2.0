import 'package:flutter/material.dart';

import '../../core/utils/currency_formatter.dart';
import '../../theme/app_theme.dart';
import 'toast_notification.dart';

/// The contributions, withdrawals or payments recorded for one goal or debt,
/// each with an Undo that restores the balances in one step.
class OwnedEntriesSheet extends StatefulWidget {
  final String title;
  final String currency;
  final String undoQuestion;
  final Future<List<Map<String, Object?>>> Function() load;

  /// Returns null when the entry was undone, else the message to show.
  final Future<String?> Function(int entryId) undo;

  const OwnedEntriesSheet({
    super.key,
    required this.title,
    required this.currency,
    required this.undoQuestion,
    required this.load,
    required this.undo,
  });

  @override
  State<OwnedEntriesSheet> createState() => _OwnedEntriesSheetState();
}

class _OwnedEntriesSheetState extends State<OwnedEntriesSheet> {
  List<Map<String, Object?>>? _entries;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final entries = await widget.load();
    if (mounted) setState(() => _entries = entries);
  }

  String _label(Map<String, Object?> e) {
    switch (e['entry_kind']) {
      case 'goal_contribution':
        return 'Contribution';
      case 'goal_withdrawal':
        return 'Withdrawal';
      default:
        return 'Payment';
    }
  }

  Future<void> _undo(Map<String, Object?> entry) async {
    if (_busy) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Undo entry'),
        content: Text(widget.undoQuestion),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.expenseDark, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('Undo'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    final failure = await widget.undo(entry['id'] as int);
    if (!mounted) return;
    setState(() => _busy = false);
    ToastNotification.show(context, failure ?? 'Entry undone.', isError: failure != null);
    await _reload();
  }

  @override
  Widget build(BuildContext context) {
    final entries = _entries;
    final text = Theme.of(context).textTheme;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(width: double.infinity, child: Text(widget.title, style: text.titleLarge)),
            const SizedBox(height: 16),
            if (entries == null)
              const Center(child: CircularProgressIndicator())
            else if (entries.isEmpty)
              Text('Nothing recorded yet.', style: text.bodyMedium?.copyWith(color: AppPalette.of(context).muted))
            else
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final e in entries)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text('${_label(e)}  ${CurrencyFormatter.format((e['amount_minor'] as int) / 100, widget.currency)}'),
                        subtitle: Text('${e['date']}'),
                        trailing: IconButton(
                          tooltip: 'Undo',
                          icon: const Icon(Icons.undo),
                          onPressed: _busy ? null : () => _undo(e),
                        ),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
