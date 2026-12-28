import 'package:flutter/material.dart';

import '../../../core/ai/assistant_address.dart';
import '../../../theme/app_theme.dart';
import 'chat_text.dart';

/// Small print in the chat, readable on the light and the dark background.
Color chatMuted(BuildContext context) => Theme.of(context).brightness == Brightness.dark
    ? AppColors.darkOnSurfaceMut
    : AppColors.lightOnSurfaceMut;

/// [left] and [right] at the two ends of a line, or under each other when they do not fit side by side.
Widget chatEnds(Widget left, Widget right) => SizedBox(
      width: double.infinity,
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 12,
        children: [left, right],
      ),
    );

/// Assistant text with **marked** parts in bold, the way answers mark key figures.
Widget assistantText(String text, TextStyle style) {
  final parts = text.split('**');
  if (parts.length.isEven) parts[parts.length - 2] += '**${parts.removeLast()}'; // a stray marker stays as typed
  if (parts.length == 1) return Text(text, style: style);
  return Text.rich(
    TextSpan(style: style, children: [
      for (var i = 0; i < parts.length; i++)
        TextSpan(text: parts[i], style: i.isOdd ? const TextStyle(fontWeight: FontWeight.bold) : null),
    ]),
    // One plain label, so a screen reader reads the whole text, not nothing or its pieces.
    semanticsLabel: parts.join(),
  );
}

/// An answer as readable text: paragraphs, laid out lists, and its small lines behind a button underneath.
class ChatAnswerText extends StatelessWidget {
  const ChatAnswerText(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(fontSize: 15, height: 1.5, color: Theme.of(context).colorScheme.onSurface);
    final (:body, :notes) = splitAnswer(text);
    final blocks = answerBlocks(body);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final (i, block) in blocks.indexed)
          Padding(
            padding: EdgeInsets.only(
                top: i == 0
                    ? 0
                    : block.marker != null && blocks[i - 1].marker != null
                        ? 6
                        : 12),
            child: block.marker == null
                ? assistantText(block.text, style)
                : Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(block.marker!, style: style),
                      const SizedBox(width: 10),
                      Expanded(child: assistantText(block.text, style)),
                    ],
                  ),
          ),
        if (notes.isNotEmpty) ChatDetails(notes, key: ValueKey(notes)),
      ],
    );
  }
}

/// What an answer rests on (its confidence, which model answered), hidden until its button is tapped.
class ChatDetails extends StatefulWidget {
  const ChatDetails(this.text, {super.key});
  final String text;

  @override
  State<ChatDetails> createState() => _ChatDetailsState();
}

class _ChatDetailsState extends State<ChatDetails> {
  bool _open = false;

  void _toggle() {
    setState(() => _open = !_open);
    if (!_open) return;
    // Under the newest answer the lines would open below the edge of the screen.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      Scrollable.ensureVisible(context,
          duration: const Duration(milliseconds: 200), alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd);
    });
  }

  @override
  Widget build(BuildContext context) {
    final muted = chatMuted(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        MergeSemantics(
          child: Semantics(
            expanded: _open,
            child: TextButton.icon(
              style: TextButton.styleFrom(
                foregroundColor: muted,
                minimumSize: const Size(48, 48),
                padding: const EdgeInsets.only(right: 12),
              ),
              onPressed: _toggle,
              iconAlignment: IconAlignment.end,
              icon: Icon(_open ? Icons.expand_less : Icons.expand_more, size: 20),
              label: const Text('Details', style: TextStyle(fontSize: 12)),
            ),
          ),
        ),
        if (_open) Text(widget.text, style: TextStyle(fontSize: 12, height: 1.4, color: muted)),
      ],
    );
  }
}

/// The small mark that starts an answer of the advisor.
class AdvisorMark extends StatelessWidget {
  const AdvisorMark({super.key, this.size = 26});
  final double size;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ExcludeSemantics(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(color: colors.primaryContainer, shape: BoxShape.circle),
        child: Icon(Icons.insights_rounded, size: size * 0.6, color: colors.onPrimaryContainer),
      ),
    );
  }
}

/// An empty chat: a greeting, this month's figures when they could be read, and questions to start with.
class ChatGreeting extends StatelessWidget {
  const ChatGreeting({super.key, this.name, required this.figures, required this.questions, required this.onAsk});
  final String? name;
  final ({String period, List<({String label, String value})> lines})? figures;
  final List<String> questions;
  final void Function(String question) onAsk;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final figures = this.figures;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 28, 20, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const AdvisorMark(size: 44),
          const SizedBox(height: 16),
          Semantics(
            header: true,
            child: Text(greetingAt(DateTime.now()),
                style: TextStyle(fontSize: 26, fontWeight: FontWeight.w600, color: colors.onSurface)),
          ),
          const SizedBox(height: 6),
          Text('${AssistantAddress.intro(name)}. Ask me anything about your spending, accounts, budgets and savings.',
              style: TextStyle(fontSize: 15, height: 1.5, color: chatMuted(context))),
          if (figures != null) ...[
            const SizedBox(height: 20),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: colors.surface,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: colors.outline),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('${figures.period} so far',
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: chatMuted(context))),
                  for (final line in figures.lines)
                    Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: chatEnds(
                        Text(line.label, style: TextStyle(fontSize: 14, color: chatMuted(context))),
                        Text(line.value,
                            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: colors.onSurface)),
                      ),
                    ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 20),
          for (final question in questions)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: OutlinedButton(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                  alignment: Alignment.centerLeft,
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  foregroundColor: colors.onSurface,
                  side: BorderSide(color: colors.outline),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                ),
                onPressed: () => onAsk(question),
                child: Text(question),
              ),
            ),
        ],
      ),
    );
  }
}

/// The question box with its round button, which sends, or stops the AI while [onStop] is set.
class ChatComposer extends StatelessWidget {
  const ChatComposer({super.key, required this.controller, required this.onSend, required this.enabled, this.onStop});
  final TextEditingController controller;
  final void Function(String text) onSend;

  /// Whether a question can be sent now; one can be typed at any time.
  final bool enabled;
  final VoidCallback? onStop;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.surface,
          borderRadius: BorderRadius.circular(28),
          border: Border.all(color: colors.outline),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: TextField(
                controller: controller,
                onSubmitted: onSend,
                // A long question wraps over up to four lines; the keyboard keeps its send key.
                minLines: 1,
                maxLines: 4,
                keyboardType: TextInputType.text,
                textInputAction: TextInputAction.send,
                style: const TextStyle(fontSize: 15, height: 1.4),
                decoration: InputDecoration(
                  hintText: 'Ask about your money…',
                  hintStyle: TextStyle(fontSize: 15, height: 1.4, color: chatMuted(context)),
                  contentPadding: const EdgeInsets.fromLTRB(20, 15, 8, 15),
                  filled: false,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(3),
              child: IconButton.filled(
                tooltip: onStop == null ? 'Send' : 'Stop',
                style: IconButton.styleFrom(
                  minimumSize: const Size.square(44),
                  backgroundColor: colors.primary,
                  foregroundColor: colors.onPrimary,
                ),
                icon: Icon(onStop == null ? Icons.arrow_upward_rounded : Icons.stop_rounded, size: 22),
                onPressed: onStop ?? (enabled ? () => onSend(controller.text) : null),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
