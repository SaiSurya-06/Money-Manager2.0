/// Spreadsheets run a text cell that starts with = + - @ (or a tab or return) as
/// a formula. One leading apostrophe makes it plain text; [csvUntext] removes
/// exactly that apostrophe, so any text survives an export and re-import (#110).
/// Numbers are not text and stay as they are.
String csvText(String value) =>
    _risky.hasMatch(value) && double.tryParse(value) == null ? "'$value" : value;

String csvUntext(String value) =>
    _escaped.hasMatch(value) ? value.substring(1) : value;

final _risky = RegExp(r"^'*[=+\-@\t\r]");
final _escaped = RegExp(r"^'+[=+\-@\t\r]");
