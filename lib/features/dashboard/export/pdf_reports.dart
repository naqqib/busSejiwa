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
// same family as the dashboard theme

final _teal = PdfColor.fromHex('#1F6E5C');
final _tealDark = PdfColor.fromHex('#0B2E26');
final _tint = PdfColor.fromHex('#E6F7F1');
final _paper = PdfColor.fromHex('#F4F7F6');
final _line = PdfColor.fromHex('#E3EBE8');
final _ink = PdfColor.fromHex('#0B2E26');
final _muted = PdfColor.fromHex('#6B7D77');
final _onTeal = PdfColor.fromHex('#CFE7E0');

final _good = PdfColor.fromHex('#16A34A');
final _goodTint = PdfColor.fromHex('#E8F6EE');
final _moderate = PdfColor.fromHex('#D97706');
final _moderateTint = PdfColor.fromHex('#FEF5E7');
final _caution = PdfColor.fromHex('#DC2626');
final _cautionTint = PdfColor.fromHex('#FDECEC');
final _unrated = PdfColor.fromHex('#9AA8A3');

final _warning = PdfColor.fromHex('#F59E0B');
final _danger = PdfColor.fromHex('#F97316');
final _critical = PdfColor.fromHex('#EF4444');

PdfColor _bandColor(double score) =>
    score >= 80 ? _good : (score >= 60 ? _moderate : _caution);

PdfColor _bandTint(double score) =>
    score >= 80 ? _goodTint : (score >= 60 ? _moderateTint : _cautionTint);

PdfColor _sevColor(Severity s) => switch (s) {
      Severity.warning => _warning,
      Severity.danger => _danger,
      Severity.critical => _critical,
    };

String _sevLabel(Severity s) => switch (s) {
      Severity.warning => 'Warning',
      Severity.danger => 'Danger',
      Severity.critical => 'Critical',
    };

const _months = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];
String _niceDate(DateTime t) => '${t.day} ${_months[t.month - 1]} ${t.year}';
String _niceDateTime(DateTime t) =>
    '${_niceDate(t)}, ${t.hour.toString().padLeft(2, '0')}:'
    '${t.minute.toString().padLeft(2, '0')}';

// ------------------------------------------------------------ small pieces

pw.Widget _t(
  String s, {
  double size = 9.5,
  bool bold = false,
  PdfColor? color,
  pw.TextAlign? align,
  double? lineSpacing,
}) =>
    pw.Text(
      pdfSafe(s),
      textAlign: align,
      style: pw.TextStyle(
        fontSize: size,
        fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
        color: color ?? _ink,
        lineSpacing: lineSpacing,
      ),
    );

/// teal title band at the top of the first page
pw.Widget _banner({
  required String kicker,
  required String title,
  String? subtitle,
  required List<String> meta,
}) {
  return pw.Container(
    padding: const pw.EdgeInsets.fromLTRB(20, 18, 20, 18),
    decoration: pw.BoxDecoration(
      color: _teal,
      borderRadius: pw.BorderRadius.circular(10),
    ),
    child: pw.Row(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Expanded(
          child: pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              _t(kicker.toUpperCase(), size: 8, bold: true, color: _onTeal),
              pw.SizedBox(height: 4),
              _t(title, size: 22, bold: true, color: PdfColors.white),
              if (subtitle != null && subtitle.isNotEmpty) ...[
                pw.SizedBox(height: 3),
                _t(subtitle, size: 10.5, color: _onTeal),
              ],
            ],
          ),
        ),
        pw.SizedBox(width: 16),
        pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.end,
          children: [
            for (final m in meta)
              pw.Padding(
                padding: const pw.EdgeInsets.only(bottom: 2),
                child: _t(m, size: 9, color: PdfColors.white),
              ),
          ],
        ),
      ],
    ),
  );
}

/// heading with a short teal bar in front
pw.Widget _section(String title, {String? note}) {
  return pw.Padding(
    padding: const pw.EdgeInsets.only(top: 20, bottom: 8),
    child: pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Row(
          children: [
            pw.Container(width: 3, height: 13, color: _teal),
            pw.SizedBox(width: 7),
            _t(title, size: 13, bold: true),
          ],
        ),
        if (note != null) ...[
          pw.SizedBox(height: 3),
          pw.Padding(
            padding: const pw.EdgeInsets.only(left: 10),
            child: _t(note, size: 8.5, color: _muted),
          ),
        ],
      ],
    ),
  );
}

/// one figure in a row of figures
typedef _Kpi = (String value, String label, PdfColor? color);

/// row of figures, equal widths, gaps only between them
pw.Widget _kpiRow(List<_Kpi> items) => pw.Row(
      children: [
        for (var i = 0; i < items.length; i++) ...[
          if (i > 0) pw.SizedBox(width: 8),
          _kpi(items[i].$1, items[i].$2, color: items[i].$3),
        ],
      ],
    );

pw.Widget _kpi(String value, String label, {PdfColor? color}) {
  return pw.Expanded(
    child: pw.Container(
      padding: const pw.EdgeInsets.fromLTRB(12, 10, 10, 10),
      decoration: pw.BoxDecoration(
        color: _paper,
        borderRadius: pw.BorderRadius.circular(8),
      ),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          _t(value, size: 17, bold: true, color: color ?? _ink),
          pw.SizedBox(height: 2),
          _t(label, size: 8, color: _muted),
        ],
      ),
    ),
  );
}

/// soft green box with plain-language help
pw.Widget _infoBox(String title, List<String> lines) {
  return pw.Container(
    width: double.infinity,
    margin: const pw.EdgeInsets.only(top: 14),
    padding: const pw.EdgeInsets.all(12),
    decoration: pw.BoxDecoration(
      color: _tint,
      borderRadius: pw.BorderRadius.circular(8),
    ),
    child: pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        _t(title, size: 9.5, bold: true, color: _tealDark),
        pw.SizedBox(height: 4),
        for (final l in lines)
          pw.Padding(
            padding: const pw.EdgeInsets.only(top: 2),
            child: _t(l, size: 8.5, color: _tealDark, lineSpacing: 1.5),
          ),
      ],
    ),
  );
}

/// horizontal bar split into coloured parts, with a legend underneath
pw.Widget _stackBar(List<(int, PdfColor, String)> parts) {
  final nonZero = parts.where((p) => p.$1 > 0).toList();
  return pw.Column(
    crossAxisAlignment: pw.CrossAxisAlignment.start,
    children: [
      pw.ClipRRect(
        horizontalRadius: 5,
        verticalRadius: 5,
        child: pw.Container(
          height: 10,
          color: _line,
          child: nonZero.isEmpty
              ? pw.SizedBox()
              : pw.Row(
                  children: [
                    for (final p in nonZero)
                      pw.Expanded(
                        flex: p.$1,
                        child: pw.Container(color: p.$2),
                      ),
                  ],
                ),
        ),
      ),
      pw.SizedBox(height: 7),
      pw.Wrap(
        spacing: 12,
        runSpacing: 4,
        children: [
          for (final p in parts)
            pw.Row(
              mainAxisSize: pw.MainAxisSize.min,
              children: [
                pw.Container(
                  width: 7,
                  height: 7,
                  decoration: pw.BoxDecoration(
                    color: p.$2,
                    shape: pw.BoxShape.circle,
                  ),
                ),
                pw.SizedBox(width: 4),
                _t('${p.$3} ', size: 8.5, color: _muted),
                _t('${p.$1}', size: 8.5, bold: true),
              ],
            ),
        ],
      ),
    ],
  );
}

/// white panel with a small title, for side-by-side blocks
pw.Widget _panel(String title, pw.Widget child) {
  return pw.Container(
    padding: const pw.EdgeInsets.all(12),
    decoration: pw.BoxDecoration(
      border: pw.Border.all(color: _line, width: 1),
      borderRadius: pw.BorderRadius.circular(8),
    ),
    child: pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        _t(title, size: 9.5, bold: true),
        pw.SizedBox(height: 9),
        child,
      ],
    ),
  );
}

/// coloured score number, with the band name beside it when [withName]
pw.Widget _scoreCell(Rating? rating, {bool withName = true}) {
  if (rating == null) {
    return _t('Not rated yet', size: 8.5, color: _muted);
  }
  final s = rating.score;
  return pw.Row(
    mainAxisSize: pw.MainAxisSize.min,
    children: [
      pw.Container(
        padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: pw.BoxDecoration(
          color: _bandColor(s),
          borderRadius: pw.BorderRadius.circular(4),
        ),
        child: _t(
          '${s.round()}${rating.isProvisional ? '*' : ''}',
          size: 8.5,
          bold: true,
          color: PdfColors.white,
        ),
      ),
      if (withName) ...[
        pw.SizedBox(width: 5),
        _t(scoreTier(s), size: 8, color: _muted),
      ],
    ],
  );
}

/// table with a teal header, light zebra rows and lines between rows
pw.Widget _table({
  required List<String> headers,
  required List<List<pw.Widget>> rows,
  required Map<int, pw.TableColumnWidth> widths,
  Set<int> numeric = const {},
}) {
  pw.Widget head(int i) => pw.Padding(
        padding: const pw.EdgeInsets.symmetric(horizontal: 7, vertical: 6),
        child: _t(
          headers[i],
          size: 8,
          bold: true,
          color: PdfColors.white,
          align: numeric.contains(i) ? pw.TextAlign.right : pw.TextAlign.left,
        ),
      );
  pw.Widget cell(int i, pw.Widget w) => pw.Padding(
        padding: const pw.EdgeInsets.symmetric(horizontal: 7, vertical: 5),
        child: numeric.contains(i)
            ? pw.Align(alignment: pw.Alignment.centerRight, child: w)
            : w,
      );

  return pw.Table(
    columnWidths: widths,
    border: pw.TableBorder(
      horizontalInside: pw.BorderSide(color: _line, width: 0.6),
      bottom: pw.BorderSide(color: _line, width: 0.6),
    ),
    children: [
      pw.TableRow(
        repeat: true,
        decoration: pw.BoxDecoration(color: _teal),
        verticalAlignment: pw.TableCellVerticalAlignment.middle,
        children: [for (var i = 0; i < headers.length; i++) head(i)],
      ),
      for (var r = 0; r < rows.length; r++)
        pw.TableRow(
          decoration: pw.BoxDecoration(
            color: r.isOdd ? _paper : PdfColors.white,
          ),
          verticalAlignment: pw.TableCellVerticalAlignment.middle,
          children: [
            for (var i = 0; i < rows[r].length; i++) cell(i, rows[r][i]),
          ],
        ),
    ],
  );
}

pw.Widget _num(int n, {PdfColor? color}) => _t(
      '$n',
      size: 9,
      bold: n > 0 && color != null,
      color: n == 0 ? _muted : (color ?? _ink),
    );

pw.Widget _footer(pw.Context ctx, String label) {
  return pw.Container(
    margin: const pw.EdgeInsets.only(top: 12),
    padding: const pw.EdgeInsets.only(top: 6),
    decoration: pw.BoxDecoration(
      border: pw.Border(top: pw.BorderSide(color: _line, width: 0.8)),
    ),
    child: pw.Row(
      children: [
        _t('BusSejiwa  |  $label', size: 7.5, color: _muted),
        pw.Spacer(),
        _t('Page ${ctx.pageNumber} of ${ctx.pagesCount}',
            size: 7.5, color: _muted),
      ],
    ),
  );
}

pw.Widget _bullets(List<String> lines, {PdfColor? color}) => pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        for (final l in lines)
          pw.Padding(
            padding: const pw.EdgeInsets.only(top: 3),
            child: pw.Row(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Container(
                  width: 4,
                  height: 4,
                  margin: const pw.EdgeInsets.only(top: 4, right: 7),
                  decoration: pw.BoxDecoration(
                    color: color ?? _teal,
                    shape: pw.BoxShape.circle,
                  ),
                ),
                pw.Expanded(child: _t(l, size: 9, lineSpacing: 1.5)),
              ],
            ),
          ),
      ],
    );

const _bandHelp =
    'Safety score runs 0-100 (100 = never speeds): Good Safety Record 80+, '
    'Moderate Risk 60-79, Needs Caution under 60. '
    '* = provisional, fewer than ${Rating.minTripsForRating} rides counted.';
const _levelHelp =
    'Speeding levels: Warning = over the limit, Danger = 20%+ over, '
    'Critical = 50%+ over.';
const _sourceHelp =
    'Speeding is recorded by passengers\' phones on board. The report is '
    'about buses and operators, not individual drivers.';

class PdfReports {
  // ------------------------------------------------- compliance summary

  /// Overview, buses that need attention, operator ranking (only when the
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

    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.fromLTRB(32, 32, 32, 24),
        footer: (ctx) => _footer(ctx, 'Compliance summary  |  $scopeLabel'),
        build: (ctx) => [
          _banner(
            kicker: 'BusSejiwa compliance summary',
            title: scopeLabel,
            subtitle: multiOperator
                ? '${operators.length} operators, ${reports.length} buses'
                : '${reports.length} buses',
            meta: [
              'Last $days days',
              '${_niceDate(from)} - ${_niceDate(generatedAt)}',
              'Generated ${_niceDateTime(generatedAt)}',
            ],
          ),
          pw.SizedBox(height: 14),

          // headline figures
          _kpiRow([
            ('${reports.length}', 'Buses covered', null),
            ('$rated', 'Buses rated', null),
            (
              avgScore == null ? '-' : avgScore.toStringAsFixed(1),
              'Average safety score',
              avgScore == null ? null : _bandColor(avgScore),
            ),
            ('$events', 'Speeding events', null),
            ('$critical', 'Critical events', critical > 0 ? _critical : null),
          ]),
          pw.SizedBox(height: 12),

          // bands and levels side by side
          pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Expanded(
                child: _panel(
                  'Buses by safety score',
                  _stackBar([
                    (good, _good, 'Good Safety Record'),
                    (moderate, _moderate, 'Moderate Risk'),
                    (needs, _caution, 'Needs Caution'),
                    (unrated, _unrated, 'Not rated yet'),
                  ]),
                ),
              ),
              pw.SizedBox(width: 10),
              pw.Expanded(
                child: _panel(
                  'Speeding events by level',
                  _stackBar([
                    (critical, _critical, 'Critical'),
                    (danger, _danger, 'Danger'),
                    (warning, _warning, 'Warning'),
                  ]),
                ),
              ),
            ],
          ),
          _infoBox('How to read this report',
              [_bandHelp, _levelHelp, _sourceHelp]),

          // what to act on first
          _section(
            'Buses that need attention',
            note: 'Safety score under 60, or at least one critical event.',
          ),
          if (attention.isEmpty)
            pw.Container(
              padding: const pw.EdgeInsets.all(12),
              decoration: pw.BoxDecoration(
                color: _goodTint,
                borderRadius: pw.BorderRadius.circular(8),
              ),
              child: _t('No bus needs attention in this period.',
                  size: 9.5, color: _good, bold: true),
            )
          else
            for (final r in attention) _attentionCard(r, days, multiOperator),

          // operators (only meaningful with more than one)
          if (multiOperator)
            // a plain Column cannot split across pages, so the heading and
            // the (short) ranking always stay together
            pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
            _section(
              'Operator ranking',
              note: 'Highest average safety score first. Unrated buses are '
                  'not counted in the average.',
            ),
            _table(
              headers: [
                '#',
                'Operator',
                'Buses',
                'Avg score',
                'Events',
                'Critical',
                'Danger',
                'Warning',
                'Avg over',
              ],
              numeric: {0, 2, 4, 5, 6, 7, 8},
              widths: {
                0: const pw.FixedColumnWidth(22),
                1: const pw.FlexColumnWidth(3),
                2: const pw.FlexColumnWidth(1),
                3: const pw.FlexColumnWidth(1.6),
                4: const pw.FlexColumnWidth(1),
                5: const pw.FlexColumnWidth(1),
                6: const pw.FlexColumnWidth(1),
                7: const pw.FlexColumnWidth(1),
                8: const pw.FlexColumnWidth(1.3),
              },
              rows: [
                for (var i = 0; i < operators.length; i++)
                  [
                    _t('${i + 1}', size: 9, color: _muted),
                    _t(operators[i].name, size: 9, bold: true),
                    _num(operators[i].buses),
                    operators[i].avgScore == null
                        ? _t('Not rated yet', size: 8.5, color: _muted)
                        : _t(
                            operators[i].avgScore!.toStringAsFixed(1),
                            size: 9,
                            bold: true,
                            color: _bandColor(operators[i].avgScore!),
                          ),
                    _num(operators[i].events),
                    _num(operators[i].critical, color: _critical),
                    _num(operators[i].danger, color: _danger),
                    _num(operators[i].warning, color: _warning),
                    _t(
                      operators[i].events == 0
                          ? '-'
                          : '+${operators[i].avgExcess.round()} km/h',
                      size: 9,
                    ),
                  ],
              ],
            ),
              ],
            ),

          // the full list
          _section(
            'All buses',
            note: 'Most speeding events first. Buses nobody has ridden yet '
                'are listed as "Not rated yet".',
          ),
          _table(
            headers: [
              'Bus',
              'Safety score',
              'Events',
              'Critical',
              'Danger',
              'Warning',
              'Avg over',
            ],
            numeric: {2, 3, 4, 5, 6},
            widths: {
              0: const pw.FlexColumnWidth(2.6),
              1: const pw.FlexColumnWidth(2.6),
              2: const pw.FlexColumnWidth(1),
              3: const pw.FlexColumnWidth(1),
              4: const pw.FlexColumnWidth(1),
              5: const pw.FlexColumnWidth(1),
              6: const pw.FlexColumnWidth(1.3),
            },
            rows: [
              for (final r in sortedBuses)
                [
                  pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      _t(r.plate, size: 9, bold: true),
                      if (multiOperator && r.operatorName.isNotEmpty)
                        _t(r.operatorName, size: 7.5, color: _muted),
                    ],
                  ),
                  _scoreCell(r.rating),
                  _num(r.total),
                  _num(r.countOf(Severity.critical), color: _critical),
                  _num(r.countOf(Severity.danger), color: _danger),
                  _num(r.countOf(Severity.warning), color: _warning),
                  _t(r.total == 0 ? '-' : '+${r.avgExcess.round()} km/h',
                      size: 9, color: r.total == 0 ? _muted : _ink),
                ],
            ],
          ),
        ],
      ),
    );
    return doc.save();
  }

  /// one bus in "Buses that need attention": red edge, figures, first advice
  static pw.Widget _attentionCard(BusReport r, int days, bool showOperator) {
    final rating = r.rating;
    final lowScore = rating != null && rating.score < 60;
    // red = score under 60, orange = good score but at least one critical event
    final edge = lowScore ? _caution : _danger;
    final reason = lowScore ? 'Score under 60' : 'Critical speeding';
    final facts = [
      '${r.total} speeding ${r.total == 1 ? 'event' : 'events'}',
      if (r.countOf(Severity.critical) > 0)
        '${r.countOf(Severity.critical)} critical',
      if (r.total > 0) 'worst +${r.maxExcess.round()} km/h',
      if (r.total > 0) 'top speed ${r.maxSpeed.round()} km/h',
    ];
    return pw.Container(
      margin: const pw.EdgeInsets.only(bottom: 8),
      padding: const pw.EdgeInsets.fromLTRB(12, 9, 12, 10),
      decoration: pw.BoxDecoration(
        color: _paper,
        border: pw.Border(left: pw.BorderSide(color: edge, width: 3)),
      ),
      child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Row(
            children: [
              _t(r.plate, size: 11, bold: true),
              if (showOperator && r.operatorName.isNotEmpty) ...[
                pw.SizedBox(width: 8),
                _t(r.operatorName, size: 9, color: _muted),
              ],
              pw.SizedBox(width: 8),
              pw.Container(
                padding:
                    const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: pw.BoxDecoration(
                  border: pw.Border.all(color: edge, width: 0.8),
                  borderRadius: pw.BorderRadius.circular(8),
                ),
                child: _t(reason, size: 7.5, bold: true, color: edge),
              ),
              pw.Spacer(),
              _scoreCell(rating),
            ],
          ),
          pw.SizedBox(height: 3),
          _t(facts.join('   |   '), size: 8.5, color: _muted),
          pw.SizedBox(height: 2),
          _bullets(r.recommendations(days).take(2).toList(), color: edge),
        ],
      ),
    );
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
    final trend = rating?.trend ?? const <RatingPoint>[];
    final trendShown =
        trend.length > 12 ? trend.sublist(trend.length - 12) : trend;

    String duration(int sec) {
      if (sec <= 0) return '0 s';
      if (sec < 120) return '$sec s';
      return '${(sec / 60).round()} min';
    }

    final subtitle = [
      if (r.operatorName.isNotEmpty) r.operatorName,
      if ((r.bus?.route ?? '').isNotEmpty) r.bus!.route,
    ].join('  |  ');

    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.fromLTRB(32, 32, 32, 24),
        footer: (ctx) => _footer(ctx, 'Coaching report  |  ${r.plate}'),
        build: (ctx) => [
          _banner(
            kicker: 'BusSejiwa coaching report',
            title: r.plate,
            subtitle: subtitle,
            meta: [
              'Last $days days',
              '${_niceDate(from)} - ${_niceDate(generatedAt)}',
              'Generated ${_niceDateTime(generatedAt)}',
            ],
          ),
          pw.SizedBox(height: 14),

          // the score, big
          pw.Container(
            padding: const pw.EdgeInsets.all(14),
            decoration: pw.BoxDecoration(
              color: rating == null ? _paper : _bandTint(rating.score),
              borderRadius: pw.BorderRadius.circular(10),
            ),
            child: pw.Row(
              children: [
                pw.Container(
                  width: 76,
                  height: 76,
                  alignment: pw.Alignment.center,
                  decoration: pw.BoxDecoration(
                    color: rating == null
                        ? _unrated
                        : _bandColor(rating.score),
                    shape: pw.BoxShape.circle,
                  ),
                  child: pw.Column(
                    mainAxisSize: pw.MainAxisSize.min,
                    children: [
                      _t(
                        rating == null ? '-' : rating.score.toStringAsFixed(0),
                        size: 26,
                        bold: true,
                        color: PdfColors.white,
                      ),
                      _t('of 100', size: 7.5, color: PdfColors.white),
                    ],
                  ),
                ),
                pw.SizedBox(width: 16),
                pw.Expanded(
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      _t('Safety score', size: 8.5, color: _muted),
                      pw.SizedBox(height: 2),
                      _t(
                        rating == null
                            ? 'Not rated yet'
                            : scoreTier(rating.score),
                        size: 17,
                        bold: true,
                        color: rating == null
                            ? _muted
                            : _bandColor(rating.score),
                      ),
                      pw.SizedBox(height: 4),
                      _t(
                        rating == null
                            ? 'Nobody has ridden this bus yet, so it has no score.'
                            : 'Based on ${rating.tripsCounted} '
                                '${rating.tripsCounted == 1 ? 'ride' : 'rides'}'
                                '${rating.isProvisional ? ' (provisional, may still change)' : ''}. '
                                '100 means the bus never speeds.',
                        size: 9,
                        color: _ink,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          pw.SizedBox(height: 12),

          _kpiRow([
            ('${r.total}', 'Speeding events', null),
            (
              r.total == 0 ? '-' : '+${r.maxExcess.round()} km/h',
              'Worst over the limit',
              r.total == 0 ? null : _danger,
            ),
            (
              r.total == 0 ? '-' : '${r.maxSpeed.round()} km/h',
              'Top speed',
              r.total == 0 ? null : _critical,
            ),
            (duration(r.totalDurationSec), 'Time over the limit', null),
          ]),

          if (r.total > 0) ...[
            _section('How serious the speeding was'),
            _stackBar([
              for (final s in Severity.values.reversed)
                (r.countOf(s), _sevColor(s), _sevLabel(s)),
            ]),
          ],

          if (penalties.isNotEmpty) ...[
            _section(
              'What costs the most points',
              note: 'Points taken off the score of 100, biggest first.',
            ),
            _penaltyBars(penalties),
          ],

          if (trendShown.length >= 2) ...[
            _section('Safety score over time'),
            _trendBars(trendShown),
          ],

          if (r.total > 0 && (peak.isNotEmpty || r.topRoads.isNotEmpty)) ...[
            _section('When and where it happens'),
            pw.Row(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Expanded(
                  child: _panel(
                    'Busiest hours',
                    pw.Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final h in peak)
                          _chip('${h.toString().padLeft(2, '0')}:00',
                              '${hours[h]}'),
                      ],
                    ),
                  ),
                ),
                pw.SizedBox(width: 10),
                pw.Expanded(
                  child: _panel(
                    'Roads with the most events',
                    r.topRoads.isEmpty
                        ? _t('Road names not recorded.',
                            size: 8.5, color: _muted)
                        : pw.Column(
                            crossAxisAlignment: pw.CrossAxisAlignment.start,
                            children: [
                              for (final e in r.topRoads)
                                pw.Padding(
                                  padding:
                                      const pw.EdgeInsets.only(bottom: 4),
                                  child: pw.Row(
                                    children: [
                                      pw.Expanded(
                                          child: _t(e.key, size: 9)),
                                      _t('${e.value}',
                                          size: 9, bold: true),
                                    ],
                                  ),
                                ),
                            ],
                          ),
                  ),
                ),
              ],
            ),
          ],

          // advice
          pw.Container(
            margin: const pw.EdgeInsets.only(top: 20),
            padding: const pw.EdgeInsets.all(14),
            decoration: pw.BoxDecoration(
              color: _tint,
              borderRadius: pw.BorderRadius.circular(10),
            ),
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                _t('What to tell the driver', size: 12, bold: true,
                    color: _tealDark),
                pw.SizedBox(height: 4),
                _bullets(r.recommendations(days)),
              ],
            ),
          ),
          _infoBox('How to read this report', [_bandHelp, _levelHelp, _sourceHelp]),
        ],
      ),
    );
    return doc.save();
  }

  static pw.Widget _chip(String label, String count) => pw.Container(
        padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: pw.BoxDecoration(
          color: _paper,
          borderRadius: pw.BorderRadius.circular(10),
        ),
        child: pw.Row(
          mainAxisSize: pw.MainAxisSize.min,
          children: [
            _t(label, size: 9),
            pw.SizedBox(width: 5),
            _t(count, size: 9, bold: true, color: _teal),
          ],
        ),
      );

  static pw.Widget _penaltyBars(List<MapEntry<String, double>> penalties) {
    final max = penalties.first.value;
    return pw.Column(
      children: [
        for (final e in penalties) _penaltyRow(e, max),
      ],
    );
  }

  static pw.Widget _penaltyRow(MapEntry<String, double> e, double max) {
    // bar length out of 1000 parts, at least 1 so it always shows
    var filled = (e.value / max * 1000).round();
    if (filled < 1) filled = 1;
    if (filled > 1000) filled = 1000;
    final rest = 1000 - filled;
    return pw.Padding(
            padding: const pw.EdgeInsets.only(bottom: 6),
            child: pw.Row(
              children: [
                pw.SizedBox(width: 150, child: _t(penaltyLabel(e.key), size: 9)),
                pw.Expanded(
                  child: pw.ClipRRect(
                    horizontalRadius: 4,
                    verticalRadius: 4,
                    child: pw.Container(
                      height: 8,
                      color: _line,
                      child: pw.Row(
                        children: [
                          pw.Expanded(
                            flex: filled,
                            child: pw.Container(color: _danger),
                          ),
                          if (rest > 0)
                            pw.Expanded(flex: rest, child: pw.SizedBox()),
                        ],
                      ),
                    ),
                  ),
                ),
                pw.SizedBox(
                  width: 50,
                  child: _t('-${e.value.toStringAsFixed(1)}',
                      size: 9, bold: true, align: pw.TextAlign.right),
                ),
              ],
            ),
          );
  }

  /// small column chart: one bar per score point, coloured by band
  static pw.Widget _trendBars(List<RatingPoint> points) {
    const chartHeight = 70.0;
    return pw.Container(
      padding: const pw.EdgeInsets.fromLTRB(10, 10, 10, 6),
      decoration: pw.BoxDecoration(
        border: pw.Border.all(color: _line, width: 1),
        borderRadius: pw.BorderRadius.circular(8),
      ),
      child: pw.Row(
        crossAxisAlignment: pw.CrossAxisAlignment.end,
        children: [
          for (final p in points)
            pw.Expanded(
              child: pw.Padding(
                padding: const pw.EdgeInsets.symmetric(horizontal: 3),
                child: pw.Column(
                  mainAxisSize: pw.MainAxisSize.min,
                  children: [
                    _t(p.score.toStringAsFixed(0), size: 7.5, bold: true),
                    pw.SizedBox(height: 2),
                    pw.Container(
                      height: 4 + (chartHeight - 4) * (p.score.clamp(0, 100) / 100),
                      decoration: pw.BoxDecoration(
                        color: _bandColor(p.score.toDouble()),
                        borderRadius: pw.BorderRadius.circular(2),
                      ),
                    ),
                    pw.SizedBox(height: 3),
                    _t('${p.date.day} ${_months[p.date.month - 1]}',
                        size: 6.5, color: _muted),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
