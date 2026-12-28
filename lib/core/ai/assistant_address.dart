import '../agent/planner.dart';

/// How the assistant is called by its name, and how it says it.
abstract final class AssistantAddress {
  /// As the user counts characters, which the text field does.
  static const maxLength = 20;

  /// [name] on one line, without control characters other than the two joiners that Indian scripts and emoji need.
  static String clean(String name) =>
      name.replaceAll(RegExp(r'(?:(?![\u200C\u200D])[\s\p{C}])+', unicode: true), ' ').trim();

  static String intro(String? name) => name == null ? "I'm your finance advisor" : "I'm $name, your finance advisor";

  static const _hello = r'hi|hey|hello|good (?:morning|afternoon|evening)';
  static const _greeting = '(?:$_hello|ok|okay|dear|thanks|thank you)';
  // Not "i" or "my" ("May I spend ...", "Will my ..."), nor "is" or "has" ("Rent is how much?", "Maya has to pay me").
  static const _asks = r"(?:how|what|what's|whats|which|when|where|why|who|am|did|do|does|can|could|should|"
      r'will|would|have|show|tell|give|list|compare|find|explain|help|please)';

  /// [text] without [name] where it only calls the assistant ("Hey Maya, how much ...", "... this month, Maya?"), as
  /// the name would be read as a shop, a category or a month there. Anywhere else it stays: "paid Maya 500" is about
  /// somebody. Text that is nothing but the call stays as it is.
  // shortcut: a name that is also a shop or category, first in a list ("Rent, food total"), is taken as a call; ask
  // for another name in the dialog if users run into it.
  static String withoutName(String text, String? name) {
    if (name == null) return text;
    final called = RegExp.escape(name);
    // "May, June and July" and "ok May expenses" are about the month.
    final month = RulePlanner.namesMonth(name);
    final start = RegExp(
        month
            ? '^\\s*(?:(?:$_hello)[\\s,]+$called\\s*[,:;!]+\\s*|(?:$_greeting[\\s,]+)?$called[\\s,:;.!-]+(?=$_asks\\b))'
            : '^\\s*(?:$_greeting[\\s,]+$called(?![\\p{L}\\p{N}])[\\s,:;.!-]*|$called\\s*[,:;!]+\\s*|$called\\s+(?=$_asks\\b))',
        caseSensitive: false, unicode: true);
    final end = RegExp(
        '(?:,\\s*|(?<=\\b(?:(?:this|last) (?:month|week${month ? '' : '|year'})|today|yesterday|please))\\s+)'
        '$called\\s*([?!.]*)\\s*\$',
        caseSensitive: false, unicode: true);
    var rest = text.replaceFirst(start, '');
    final last = end.firstMatch(rest);
    // "In April, May?" lists two months.
    if (last != null && !(month && RulePlanner.namesMonth(rest.substring(0, last.start)))) {
      rest = '${rest.substring(0, last.start)}${last[1]}';
    }
    rest = rest.trim();
    return RegExp(r'[\p{L}\p{N}]', unicode: true).hasMatch(rest) ? rest : text;
  }

  static final _asksName = RegExp(r"\b(?:what(?:'s|’s|s| is) your name\b|who are you\s*[?!.]*$)", caseSensitive: false);

  /// Whether [text] only calls the assistant or asks who it is, which needs no records.
  static bool onlyCalls(String text, String? name) =>
      _asksName.hasMatch(text) ||
      name != null &&
          RegExp('^\\s*(?:(?:$_hello)[\\s,]+)${RulePlanner.namesMonth(name) ? '' : '?'}${RegExp.escape(name)}\\s*[?!.,]*\\s*\$', caseSensitive: false, unicode: true)
              .hasMatch(text);
}
