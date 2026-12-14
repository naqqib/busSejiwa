import 'dart:convert';

/// Builds CSV text. Strings that start with = + - @ are prefixed with ' so a
/// spreadsheet does not run them as formulas (CSV injection). Numbers are
/// written as they are.
String toCsv(List<String> headers, List<List<Object?>> rows) {
  final b = StringBuffer();
  b.write('${headers.map(_cell).join(',')}\r\n');
  for (final row in rows) {
    b.write('${row.map(_cell).join(',')}\r\n');
  }
  return b.toString();
}

String _cell(Object? value) {
  if (value == null) return '';
  var s = value.toString();
  if (value is String && s.isNotEmpty && '=+-@\t\r'.contains(s[0])) {
    s = "'$s";
  }
  if (s.contains(',') || s.contains('"') || s.contains('\n') || s.contains('\r')) {
    s = '"${s.replaceAll('"', '""')}"';
  }
  return s;
}

/// UTF-8 with a byte-order mark so Excel shows non-English text correctly.
List<int> csvBytes(String csv) => [0xEF, 0xBB, 0xBF, ...utf8.encode(csv)];
