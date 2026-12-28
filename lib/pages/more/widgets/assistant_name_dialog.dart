import 'package:flutter/material.dart';

import '../../../core/ai/assistant_address.dart';

/// Asks what the assistant is to be called. Returns the name, empty for none, or null when it was closed without an
/// answer. [current] is the name to change; [first] is whether this is the first time it is asked.
Future<String?> askAssistantName(BuildContext context, {String? current, bool first = false}) => showDialog<String>(
      context: context,
      barrierDismissible: !first,
      builder: (_) => _AssistantNameDialog(current: current, first: first),
    );

class _AssistantNameDialog extends StatefulWidget {
  const _AssistantNameDialog({required this.current, required this.first});
  final String? current;
  final bool first;

  @override
  State<_AssistantNameDialog> createState() => _AssistantNameDialogState();
}

class _AssistantNameDialogState extends State<_AssistantNameDialog> {
  late final _name = TextEditingController(text: widget.current);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _save() => Navigator.pop(context, _name.text);

  @override
  Widget build(BuildContext context) => AlertDialog(
        scrollable: true, // large text and the keyboard leave little room
        title: const Text('What would you like to call me?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.first
                ? "I'm your finance advisor. Pick any name you like. You can change it later: tap my name at the top."
                : 'Leave it empty to go back to Finance Advisor.'),
            const SizedBox(height: 16),
            TextField(
              controller: _name,
              autofocus: true,
              maxLength: AssistantAddress.maxLength,
              textCapitalization: TextCapitalization.words,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _save(),
              decoration: const InputDecoration(labelText: 'Name', hintText: 'For example, Maya'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, widget.first ? '' : null),
            child: Text(widget.first ? 'Not now' : 'Cancel'),
          ),
          FilledButton(onPressed: _save, child: const Text('Save')),
        ],
      );
}
