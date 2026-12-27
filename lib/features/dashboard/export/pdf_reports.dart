import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../../core/models/models.dart';
import '../coaching/coaching_report.dart';
import 'export_format.dart';

/// The built-in PDF font only has Latin characters, so anything else is
/// replaced (for example the arrow in a route name becomes "->").
String pdfSafe(String s) {
  const map = {
    '→': '->',
    '←': '<-',
    '–': '-',
    '—': '-',
    '‘': "'",
    '’': "'",
    '“': '"',
    '”': '"',
    '…': '...',
    '•': '-',
    '·': '-',
  };
  final b = StringBuffer();
  for (final r in s.runes) {
    final ch = String.fromCharCode(r);
    if (map.containsKey(ch)) {
      b.write(map[ch]);
    } else if (r < 256) {
      b.write(ch);
    } else {
      b.write('?');
    }
  }
  return b.toString();
}

// ------------------------------------------------------------------ colours
// formal look: black text, grey lines, light grey table headers only

final _ink = PdfColors.black;
final _muted = PdfColor.fromHex('#555555');
final _line = PdfColor.fromHex('#9E9E9E');
final _headFill = PdfColor.fromHex('#EEEEEE');

const _months = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];
String _niceDate(DateTime t) => '${t.day} ${_months[t.month - 1]} ${t.year}';
String _niceDateTime(DateTime t) =>
    '${_niceDate(t)}, ${t.hour.toString().padLeft(2, '0')}:'
    '${t.minute.toString().padLeft(2, '0')}';

String _scoreText(Rating? r) => r == null
    ? 'Not rated yet'
    : '${r.score.toStringAsFixed(1)}${r.isProvisional ? '*' : ''}';

String _overText(double kmh) => '+${kmh.round()} km/h';

// ------------------------------------------------------------ small pieces

pw.Widget _t(
  String s, {
  double size = 9.5,
  bool bold = false,
  PdfColor? color,
  pw.TextAlign? align,
}) =>
    pw.Text(
      pdfSafe(s),
      textAlign: align,
      style: pw.TextStyle(
        fontSize: size,
        fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
        color: color ?? _ink,
        lineSpacing: 1.5,
      ),
    );

/// report title + a line under it, like a letterhead
pw.Widget _header(String title) {
  return pw.Container(
    padding: const pw.EdgeInsets.only(bottom: 6),
    decoration: pw.BoxDecoration(
      border: pw.Border(bottom: pw.BorderSide(color: _ink, width: 1.2)),
    ),
    child: pw.Row(
      crossAxisAlignment: pw.CrossAxisAlignment.end,
      children: [
        pw.Expanded(
          child: pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              _t('BUSSEJIWA', size: 9, bold: true, color: _muted),
              pw.SizedBox(height: 2),
              _t(title.toUpperCase(), size: 16, bold: true),
            ],
          ),
        ),
        _t('Bus Safety Monitoring System', size: 8.5, color: _muted),
      ],
    ),
  );
}

/// numbered section heading, e.g. "1. Summary"
pw.Widget _section(String title, {String? note}) {
  return pw.Padding(
    padding: const pw.EdgeInsets.only(top: 16, bottom: 6),
    child: pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        _t(title, size: 11.5, bold: true),
        if (note != null) _t(note, size: 8.5, color: _muted),
      ],
    ),
  );
}

/// two-column table: label on the left, value on the right
pw.Widget _kvTable(List<(String, String)> rows) {
  return pw.Table(
    border: pw.TableBorder.all(color: _line, width: 0.6),
    columnWidths: const {
      0: pw.FixedColumnWidth(170),
      1: pw.FlexColumnWidth(),
    },
    children: [
      for (final r in rows)
        pw.TableRow(
          children: [
            pw.Container(
              color: _headFill,
              padding: const pw.EdgeInsets.symmetric(horizontal: 7, vertical: 4),
              child: _t(r.$1, size: 9, bold: true),
            ),
            pw.Padding(
              padding: const pw.EdgeInsets.symmetric(horizontal: 7, vertical: 4),
              child: _t(r.$2, size: 9),
            ),
          ],
        ),
    ],
  );
}

/// normal grid table with a grey header row (header repeats on new pages)
pw.Widget _table({
  required List<String> headers,
  required List<List<String>> rows,
  required Map<int, pw.TableColumnWidth> widths,
  Set<int> numeric = const {},
}) {
  pw.Widget cell(int i, String s, {bool head = false}) => pw.Padding(
        padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        child: _t(
          s,
          size: 8.5,
          bold: head,
          align: numeric.contains(i) ? pw.TextAlign.right : pw.TextAlign.left,
        ),
      );

  return pw.Table(
    columnWidths: widths,
    border: pw.TableBorder.all(color: _line, width: 0.6),
    children: [
      pw.TableRow(
        repeat: true,
        decoration: pw.BoxDecoration(color: _headFill),
        verticalAlignment: pw.TableCellVerticalAlignment.middle,
        children: [
          for (var i = 0; i < headers.length; i++) cell(i, headers[i], head: true),
        ],
      ),
      for (final row in rows)
        pw.TableRow(
          verticalAlignment: pw.TableCellVerticalAlignment.middle,
          children: [for (var i = 0; i < row.length; i++) cell(i, row[i])],
        ),
    ],
  );
}

/// plain numbered list: 1. ... 2. ...
pw.Widget _numbered(List<String> lines) => pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < lines.length; i++)
          pw.Padding(
            padding: const pw.EdgeInsets.only(bottom: 3),
            child: pw.Row(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.SizedBox(width: 18, child: _t('${i + 1}.', size: 9)),
                pw.Expanded(child: _t(lines[i], size: 9)),
              ],
            ),
          ),
      ],
    );

pw.Widget _footer(pw.Context ctx, String label, DateTime generatedAt) {
  return pw.Container(
    margin: const pw.EdgeInsets.only(top: 12),
    padding: const pw.EdgeInsets.only(top: 5),
    decoration: pw.BoxDecoration(
      border: pw.Border(top: pw.BorderSide(color: _line, width: 0.6)),
    ),
    child: pw.Row(
      children: [
        _t('BusSejiwa  |  $label  |  Generated ${_niceDateTime(generatedAt)}',
            size: 7.5, color: _muted),
        pw.Spacer(),
        _t('Page ${ctx.pageNumber} of ${ctx.pagesCount}',
            size: 7.5, color: _muted),
      ],
    ),
  );
}

const _notes = [
  'Safety score runs from 0 to 100, where 100 means the bus never speeds. '
      'Good Safety Record: 80 and above. Moderate Risk: 60 to 79. '
      'Needs Caution: below 60.',
  'A score marked * is provisional, because fewer than '
      '${Rating.minTripsForRating} rides were counted.',
  'Speeding levels: Warning = above the limit, Danger = 20% or more above, '
      'Critical = 50% or more above.',
  'Speeding is recorded by passengers\' phones on board. This report is about '
      'buses and operators, not individual drivers.',
];

class PdfReports {
  // ------------------------------------------------- compliance summary

  /// Summary, buses that need attention, operator ranking (only when the
  /// report covers more than one operator) and every bus.
  static Future<Uint8List> complianceSummary({
    required List<BusReport> reports,
    required int days,
    required DateTime generatedAt,
    required String scopeLabel,
  }) async {
    final doc = pw.Document(title: 'BusSejiwa Compliance Summary');
    final from = generatedAt.subtract(Duration(days: days));
    final operators = summarizeOperators(reports);
    final multiOperator = operators.length > 1;

    final events = reports.fold<int>(0, (a, r) => a + r.total);
    final critical =
        reports.fold<int>(0, (a, r) => a + r.countOf(Severity.critical));
    final danger =
        reports.fold<int>(0, (a, r) => a + r.countOf(Severity.danger));
    final warning =
        reports.fold<int>(0, (a, r) => a + r.countOf(Severity.warning));

    var good = 0, moderate = 0, needs = 0, unrated = 0;
    var scoreSum = 0.0;
    for (final r in reports) {
      final rt = r.rating;
      if (rt == null) {
        unrated++;
        continue;
      }
      scoreSum += rt.score;
      if (rt.score >= 80) {
        good++;
      } else if (rt.score >= 60) {
        moderate++;
      } else {
        needs++;
      }
    }
    final rated = reports.length - unrated;
    final avgScore = rated == 0 ? null : scoreSum / rated;

    // buses in use first (most events first), then the rest by plate
    final sortedBuses = [...reports]..sort((a, b) {
        final c = b.total.compareTo(a.total);
        if (c != 0) return c;
        if ((a.rating == null) != (b.rating == null)) {
          return a.rating == null ? 1 : -1;
        }
        return a.plate.compareTo(b.plate);
      });
    final attention = sortedBuses
        .where((r) =>
            (r.rating != null && r.rating!.score < 60) ||
            r.countOf(Severity.critical) > 0)
        .take(12)
        .toList();

    // section numbers move up when the operator table is skipped
    var n = 0;
    String sec(String name) => '${++n}. $name';

    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.fromLTRB(40, 36, 40, 28),
        footer: (ctx) => _footer(ctx, 'Compliance Summary', generatedAt),
        build: (ctx) => [
          _header('Compliance Summary Report'),
          pw.SizedBox(height: 10),
          _kvTable([
            ('Scope', scopeLabel),
            (
              'Report period',
              'Last $days days (${_niceDate(from)} - ${_niceDate(generatedAt)})',
            ),
            ('Date generated', _niceDateTime(generatedAt)),
            (
              'Coverage',
              multiOperator
                  ? '${operators.length} operators, ${reports.length} buses'
                  : '${reports.length} buses',
            ),
          ]),

          // 1. summary
          _section(sec('Summary')),
          _kvTable([
            ('Buses covered', '${reports.length}'),
            ('Buses rated', '$rated (not rated yet: $unrated)'),
            (
              'Average safety score',
              avgScore == null
                  ? '-'
                  : '${avgScore.toStringAsFixed(1)} / 100 (${scoreTier(avgScore)})',
            ),
            (
              'Buses by safety score',
              'Good Safety Record: $good   |   Moderate Risk: $moderate   |   '
                  'Needs Caution: $needs',
            ),
            ('Total speeding events', '$events'),
            (
              'Events by level',
              'Critical: $critical   |   Danger: $danger   |   Warning: $warning',
            ),
          ]),

          // 2. what to act on first
          _section(
            sec('Buses That Need Attention'),
            note: 'Buses with a safety score below 60, or with at least one '
                'critical event.',
          ),
          if (attention.isEmpty)
            _t('No bus needs attention in this period.', size: 9)
          else
            _table(
              headers: [
                'No.',
                'Bus',
                'Safety score',
                'Events',
                'Critical',
                'Worst over',
                'Recommended action',
              ],
              numeric: {0, 3, 4},
              widths: {
                0: const pw.FixedColumnWidth(26),
                1: const pw.FlexColumnWidth(2.2),
                2: const pw.FlexColumnWidth(1.6),
                3: const pw.FlexColumnWidth(1),
                4: const pw.FlexColumnWidth(1),
                5: const pw.FlexColumnWidth(1.3),
                6: const pw.FlexColumnWidth(3.6),
              },
              rows: [
                for (var i = 0; i < attention.length; i++)
                  [
                    '${i + 1}',
                    multiOperator && attention[i].operatorName.isNotEmpty
                        ? '${attention[i].plate}\n${attention[i].operatorName}'
                        : attention[i].plate,
                    _scoreText(attention[i].rating),
                    '${attention[i].total}',
                    '${attention[i].countOf(Severity.critical)}',
                    attention[i].total == 0
                        ? '-'
                        : _overText(attention[i].maxExcess),
                    attention[i].recommendations(days).take(2).join(' '),
                  ],
              ],
            ),

          // 3. operators (only when there is more than one)
          if (multiOperator)
            // a plain Column cannot split across pages, so the heading and
            // the (short) table stay together
            pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                _section(
                  sec('Operator Ranking'),
                  note: 'Highest average safety score first. Unrated buses '
                      'are not counted in the average.',
                ),
                _table(
                  headers: [
                    'Rank',
                    'Operator',
                    'Buses',
                    'Avg score',
                    'Events',
                    'Critical',
                    'Danger',
                    'Warning',
                    'Avg over',
                  ],
                  numeric: {0, 2, 3, 4, 5, 6, 7},
                  widths: {
                    0: const pw.FixedColumnWidth(30),
                    1: const pw.FlexColumnWidth(3),
                    2: const pw.FlexColumnWidth(1),
                    3: const pw.FlexColumnWidth(1.3),
                    4: const pw.FlexColumnWidth(1),
                    5: const pw.FlexColumnWidth(1),
                    6: const pw.FlexColumnWidth(1),
                    7: const pw.FlexColumnWidth(1),
                    8: const pw.FlexColumnWidth(1.3),
                  },
                  rows: [
                    for (var i = 0; i < operators.length; i++)
                      [
                        '${i + 1}',
                        operators[i].name,
                        '${operators[i].buses}',
                        operators[i].avgScore == null
                            ? '-'
                            : operators[i].avgScore!.toStringAsFixed(1),
                        '${operators[i].events}',
                        '${operators[i].critical}',
                        '${operators[i].danger}',
                        '${operators[i].warning}',
                        operators[i].events == 0
                            ? '-'
                            : _overText(operators[i].avgExcess),
                      ],
                  ],
                ),
              ],
            ),

          // 4. the full list
          _section(
            sec('All Buses'),
            note: 'Most speeding events first. Buses nobody has ridden yet '
                'are listed as "Not rated yet".',
          ),
          _table(
            headers: [
              'No.',
              'Bus',
              if (multiOperator) 'Operator',
              'Safety score',
              'Rating',
              'Events',
              'Critical',
              'Danger',
              'Warning',
            ],
            numeric: multiOperator ? {0, 6, 7, 8, 9} : {0, 5, 6, 7, 8},
            widths: {
              0: const pw.FixedColumnWidth(26),
              1: const pw.FlexColumnWidth(1.5),
              if (multiOperator) 2: const pw.FlexColumnWidth(2.4),
              (multiOperator ? 3 : 2): const pw.FlexColumnWidth(1.3),
              (multiOperator ? 4 : 3): const pw.FlexColumnWidth(2),
              (multiOperator ? 5 : 4): const pw.FlexColumnWidth(1),
              (multiOperator ? 6 : 5): const pw.FlexColumnWidth(1),
              (multiOperator ? 7 : 6): const pw.FlexColumnWidth(1),
              (multiOperator ? 8 : 7): const pw.FlexColumnWidth(1),
            },
            rows: [
              for (var i = 0; i < sortedBuses.length; i++)
                [
                  '${i + 1}',
                  sortedBuses[i].plate,
                  if (multiOperator) sortedBuses[i].operatorName,
                  sortedBuses[i].rating == null
                      ? '-'
                      : _scoreText(sortedBuses[i].rating),
                  sortedBuses[i].rating == null
                      ? 'Not rated yet'
                      : scoreTier(sortedBuses[i].rating!.score),
                  '${sortedBuses[i].total}',
                  '${sortedBuses[i].countOf(Severity.critical)}',
                  '${sortedBuses[i].countOf(Severity.danger)}',
                  '${sortedBuses[i].countOf(Severity.warning)}',
                ],
            ],
          ),

          // notes
          _section(sec('Notes')),
          _numbered(_notes),
        ],
      ),
    );
    return doc.save();
  }

  // --------------------------------------------------- one-bus coaching

  static Future<Uint8List> busCoachingReport({
    required BusReport report,
    required int days,
    required DateTime generatedAt,
  }) async {
    final r = report;
    final doc = pw.Document(title: 'BusSejiwa Coaching Report ${r.plate}');
    final rating = r.rating;
    final from = generatedAt.subtract(Duration(days: days));

    final hours = r.byHour;
    final hourOrder = List<int>.generate(24, (i) => i)
      ..sort((a, b) => hours[b].compareTo(hours[a]));
    final peak = [
      for (final h in hourOrder.take(3))
        if (hours[h] > 0) h,
    ];

    final penalties =
        (rating?.penalties.entries ?? const <MapEntry<String, double>>[])
            .where((e) => e.value > 0)
            .toList()
          ..sort((a, b) => b.value.compareTo(a.value));
    final totalLost = penalties.fold<double>(0, (a, e) => a + e.value);
    final trend = rating?.trend ?? const <RatingPoint>[];
    final trendShown =
        trend.length > 12 ? trend.sublist(trend.length - 12) : trend;

    String duration(int sec) {
      if (sec <= 0) return '0 s';
      if (sec < 120) return '$sec s';
      return '${(sec / 60).round()} min';
    }

    var n = 0;
    String sec(String name) => '${++n}. $name';

    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.fromLTRB(40, 36, 40, 28),
        footer: (ctx) =>
            _footer(ctx, 'Coaching Report ${r.plate}', generatedAt),
        build: (ctx) => [
          _header('Driver Coaching Report'),
          pw.SizedBox(height: 10),
          _kvTable([
            ('Bus plate number', r.plate),
            ('Operator', r.operatorName.isEmpty ? '-' : r.operatorName),
            ('Route', (r.bus?.route ?? '').isEmpty ? '-' : r.bus!.route),
            (
              'Report period',
              'Last $days days (${_niceDate(from)} - ${_niceDate(generatedAt)})',
            ),
            ('Date generated', _niceDateTime(generatedAt)),
          ]),

          // 1. score
          _section(sec('Safety Score')),
          _kvTable([
            (
              'Safety score',
              rating == null
                  ? 'Not rated yet'
                  : '${_scoreText(rating)} / 100',
            ),
            ('Rating', rating == null ? '-' : scoreTier(rating.score)),
            (
              'Rides counted',
              rating == null
                  ? '0'
                  : '${rating.tripsCounted}'
                      '${rating.isProvisional ? ' (provisional, may still change)' : ''}',
            ),
          ]),

          // 2. speeding figures
          _section(sec('Speeding Summary')),
          _kvTable([
            ('Total speeding events', '${r.total}'),
            (
              'Events by level',
              'Critical: ${r.countOf(Severity.critical)}   |   '
                  'Danger: ${r.countOf(Severity.danger)}   |   '
                  'Warning: ${r.countOf(Severity.warning)}',
            ),
            (
              'Worst over the limit',
              r.total == 0 ? '-' : _overText(r.maxExcess),
            ),
            (
              'Average over the limit',
              r.total == 0 ? '-' : _overText(r.avgExcess),
            ),
            ('Top speed', r.total == 0 ? '-' : '${r.maxSpeed.round()} km/h'),
            ('Total time over the limit', duration(r.totalDurationSec)),
          ]),

          // 3. where the points went
          if (penalties.isNotEmpty) ...[
            _section(
              sec('Points Deducted'),
              note: 'Points taken off the full score of 100, largest first.',
            ),
            _table(
              headers: ['No.', 'Factor', 'Points deducted'],
              numeric: {0, 2},
              widths: {
                0: const pw.FixedColumnWidth(26),
                1: const pw.FlexColumnWidth(3),
                2: const pw.FlexColumnWidth(1.4),
              },
              rows: [
                for (var i = 0; i < penalties.length; i++)
                  [
                    '${i + 1}',
                    penaltyLabel(penalties[i].key),
                    '-${penalties[i].value.toStringAsFixed(1)}',
                  ],
                ['', 'Total deducted', '-${totalLost.toStringAsFixed(1)}'],
              ],
            ),
          ],

          // 4. history
          if (trendShown.length >= 2) ...[
            _section(sec('Safety Score History')),
            _table(
              headers: ['Date', 'Safety score', 'Rating'],
              numeric: {1},
              widths: {
                0: const pw.FlexColumnWidth(2),
                1: const pw.FlexColumnWidth(1.4),
                2: const pw.FlexColumnWidth(2.4),
              },
              rows: [
                for (final p in trendShown)
                  [
                    _niceDate(p.date),
                    p.score.toStringAsFixed(1),
                    scoreTier(p.score.toDouble()),
                  ],
              ],
            ),
          ],

          // 5. when / where
          if (r.total > 0 && (peak.isNotEmpty || r.topRoads.isNotEmpty)) ...[
            _section(sec('Time and Location of Events')),
            pw.Row(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Expanded(
                  child: _table(
                    headers: ['Hour of day', 'Events'],
                    numeric: {1},
                    widths: {
                      0: const pw.FlexColumnWidth(2),
                      1: const pw.FlexColumnWidth(1),
                    },
                    rows: [
                      for (final h in peak)
                        ['${h.toString().padLeft(2, '0')}:00', '${hours[h]}'],
                    ],
                  ),
                ),
                pw.SizedBox(width: 12),
                pw.Expanded(
                  child: r.topRoads.isEmpty
                      ? _t('Road names not recorded.', size: 9, color: _muted)
                      : _table(
                          headers: ['Road', 'Events'],
                          numeric: {1},
                          widths: {
                            0: const pw.FlexColumnWidth(3),
                            1: const pw.FlexColumnWidth(1),
                          },
                          rows: [
                            for (final e in r.topRoads) [e.key, '${e.value}'],
                          ],
                        ),
                ),
              ],
            ),
          ],

          // 6. advice
          _section(sec('Recommended Actions')),
          _numbered(r.recommendations(days)),

          // 7. notes
          _section(sec('Notes')),
          _numbered(_notes),

          // sign-off
          pw.SizedBox(height: 24),
          pw.Row(
            children: [
              pw.Expanded(child: _signLine('Reviewed by (Fleet Manager)')),
              pw.SizedBox(width: 30),
              pw.Expanded(child: _signLine('Acknowledged by (Driver)')),
            ],
          ),
        ],
      ),
    );
    return doc.save();
  }

  /// blank line for a signature, with name/date under it
  static pw.Widget _signLine(String label) => pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.SizedBox(height: 28),
          pw.Container(height: 0.8, color: _ink),
          pw.SizedBox(height: 3),
          _t(label, size: 8.5),
          _t('Name:', size: 8.5, color: _muted),
          _t('Date:', size: 8.5, color: _muted),
        ],
      );
}