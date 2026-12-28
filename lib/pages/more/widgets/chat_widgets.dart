import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import '../../../core/ai/assistant_address.dart';
import '../../../theme/app_theme.dart';
import '../../../widgets/common/glassmorphism_card.dart';
import '../../../widgets/common/icon_tile.dart';
import '../../../widgets/common/page_hero.dart';
import 'chat_text.dart';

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
Widget assistantText(String text, TextStyle? style) {
  final parts = text.split('**');
  if (parts.length.isEven) parts[parts.length - 2] += '**${parts.removeLast()}'; // a stray marker stays as typed
  if (parts.length == 1) return Text(text, style: style);
  return Text.rich(
    TextSpan(style: style, children: [
      for (var i = 0; i < parts.length; i++)
        TextSpan(text: parts[i], style: i.isOdd ? const TextStyle(fontWeight: FontWeight.w600) : null),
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
    final style = Theme.of(context).textTheme.bodyLarge;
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
                        ? 8
                        : 12),
            child: block.marker == null
                ? assistantText(block.text, style)
                : Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(block.marker!, style: style?.copyWith(color: AppPalette.of(context).gold)),
                      const SizedBox(width: 8),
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
    final text = Theme.of(context).textTheme;
    final muted = AppPalette.of(context).muted;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        MergeSemantics(
          child: Semantics(
            expanded: _open,
            child: TextButton.icon(
              style: TextButton.styleFrom(
                foregroundColor: muted,
                iconColor: muted,
                minimumSize: const Size(48, 48),
                padding: const EdgeInsets.only(right: 12),
                textStyle: text.labelMedium,
              ),
              onPressed: _toggle,
              iconAlignment: IconAlignment.end,
              icon: Icon(_open ? Icons.expand_less : Icons.expand_more, size: 20),
              label: const Text('Details'),
            ),
          ),
        ),
        if (_open) Text(widget.text, style: text.bodySmall),
      ],
    );
  }
}

/// The small mark that starts an answer of the advisor.
class AdvisorMark extends StatelessWidget {
  const AdvisorMark({super.key, this.size = 32});
  final double size;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(child: IconTile(Icons.insights_rounded, size: size));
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
    final text = Theme.of(context).textTheme;
    final muted = text.bodyMedium?.copyWith(color: AppPalette.of(context).muted);
    final figures = this.figures;
    return SingleChildScrollView(
      clipBehavior: Clip.none, // so the hero is also painted behind the app bar
      child: Column(
        children: [
          PageHero(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const AdvisorMark(size: 48),
                const SizedBox(height: 16),
                Semantics(header: true, child: Text(greetingAt(DateTime.now()), style: text.headlineMedium)),
                const SizedBox(height: 4),
                Text(
                    '${AssistantAddress.intro(name)}. '
                    'Ask me anything about your spending, accounts, budgets and savings.',
                    style: muted),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Column(
              children: [
                if (figures != null) ...[
                  GlassmorphismCard(
                    width: double.infinity,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('${figures.period} so far', style: text.titleSmall),
                        for (final line in figures.lines)
                          Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: chatEnds(
                              Text(line.label, style: muted),
                              Text(line.value, style: text.titleSmall),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 24),
                ],
                for (final question in questions)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size.fromHeight(48),
                        alignment: Alignment.centerLeft,
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                      ),
                      onPressed: () => onAsk(question),
                      child: Text(question),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The question box with its round button, which sends, or stops the AI while [onStop] is set. It stands on a bar of
/// glass at the foot of the screen, under [suggestions].
class ChatComposer extends StatelessWidget {
  const ChatComposer(
      {super.key,
      required this.controller,
      required this.onSend,
      required this.enabled,
      this.onStop,
      this.suggestions});
  final TextEditingController controller;
  final void Function(String text) onSend;

  /// Whether a question can be sent now; one can be typed at any time.
  final bool enabled;
  final VoidCallback? onStop;
  final Widget? suggestions;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: palette.canvas.withValues(alpha: 0.72),
            border: Border(top: BorderSide(color: palette.line)),
          ),
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (suggestions != null) suggestions!,
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: palette.field,
                      borderRadius: BorderRadius.circular(24),
                      border: Border.all(color: palette.line),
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
                            decoration: const InputDecoration(
                              hintText: 'Ask about your money…',
                              contentPadding: EdgeInsets.fromLTRB(16, 12, 8, 12),
                              filled: false,
                              border: InputBorder.none,
                              enabledBorder: InputBorder.none,
                              focusedBorder: InputBorder.none,
                            ),
                          ),
                        ),
                        Padding(
                          // In the middle of the last line, also when large text makes that line higher.
                          padding: EdgeInsets.only(
                              bottom: math.max(0, MediaQuery.textScalerOf(context).scale(16) * 0.75 - 12)),
                          child: IconButton.filled(
                            tooltip: onStop == null ? 'Send' : 'Stop',
                            // Said here, or the theme's icon colour paints it white on gold.
                            style: IconButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.onPrimary),
                            icon: Icon(onStop == null ? Icons.arrow_upward_rounded : Icons.stop_rounded),
                            onPressed: onStop ?? (enabled ? () => onSend(controller.text) : null),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
