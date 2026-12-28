/// The chat screen's text rules, free of Flutter so that they can be tested on their own.
library;

final _confidence = RegExp(r'\n+(?=Confidence: (?:High|Medium|Low) \(\d+%\))');
final _timing = RegExp(r'\n+(?=[^\n]* · tries \d)');

/// A saved answer as its own words and the small lines kept after them: the confidence, which model
/// answered and, in test builds, the timing. Answers are saved as one text, so older ones split the same way.
({String body, String notes}) splitAnswer(String saved) {
  final at = _confidence.allMatches(saved).lastOrNull ?? _timing.firstMatch(saved);
  return at == null
      ? (body: saved.trim(), notes: '')
      : (body: saved.substring(0, at.start).trim(), notes: saved.substring(at.end).trim());
}

final _listItem = RegExp(r'^\s*(?:([-*•])|(\d{1,2}[.)]))\s+(\S.*)$');

/// [body] as paragraphs ([marker] null) and list items, whose marker is a bullet or their own number.
List<({String? marker, String text})> answerBlocks(String body) {
  final blocks = <({String? marker, String text})>[];
  var open = false; // the next plain line still belongs to the last block
  for (final line in body.split('\n')) {
    if (line.trim().isEmpty) {
      open = false;
      continue;
    }
    if (_listItem.firstMatch(line) case final item?) {
      blocks.add((marker: item[2] ?? '•', text: item[3]!.trim()));
      open = true;
    } else if (open && (blocks.last.marker == null || line.startsWith(' '))) {
      final last = blocks.removeLast();
      blocks.add((marker: last.marker, text: '${last.text}${last.marker == null ? '\n' : ' '}${line.trim()}'));
    } else {
      blocks.add((marker: null, text: line.trim()));
      open = true;
    }
  }
  return blocks;
}

final _figure = RegExp(r'^- \*\*(.+?)\*\*: (.*)$', multiLine: true);

/// The label and value of each "- **Label**: value" line, the way the month's figures are written.
List<({String label, String value})> figureLines(String text) => [
      for (final m in _figure.allMatches(text)) (label: m[1]!, value: m[2]!.replaceAll('**', '').trim()),
    ];

/// The heading a chat last used at [updated] is listed under.
String chatGroup(DateTime updated, DateTime now) {
  // UTC days, so a clock change cannot make a day 23 hours long.
  final days = DateTime.utc(now.year, now.month, now.day)
      .difference(DateTime.utc(updated.year, updated.month, updated.day))
      .inDays;
  return days <= 0
      ? 'Today'
      : days == 1
          ? 'Yesterday'
          : days <= 7
              ? 'Previous 7 days'
              : 'Older';
}

/// Whether opening the screen goes on with a chat last used at [updated] rather than starting a new one.
bool resumesChat(DateTime updated, DateTime now) => now.difference(updated) < const Duration(hours: 12);

String greetingAt(DateTime now) => now.hour >= 5 && now.hour < 12
    ? 'Good morning'
    : now.hour >= 12 && now.hour < 17
        ? 'Good afternoon'
        : 'Good evening';
