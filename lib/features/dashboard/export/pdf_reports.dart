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

class PdfReports {
  // ------------------------------------------------------------ helpers

  static pw.Widget _text(String s, {double size = 10, bool bold = false}) {
    return pw.Text(
      pdfSafe(s),
      style: pw.TextStyle(
        fontSize: size,
        fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
      ),
    );
  }

  static pw.Widget _cell(String s, {bool bold = false}) => pw.Padding(
        padding: const pw.EdgeInsets.all(4),
        child: _text(s, size: 8.5, bold: bold),
      );

  static pw.Widget _table(List<String> headers, List<List<String>> rows) {
    return pw.Table(
      border: pw.TableBorder.all(color: PdfColors.grey400, width: 0.5),
      children: [
        pw.TableRow(
          decoration: pw.BoxDecoration(color: PdfColors.grey300),
          children: [for (final h in headers) _cell(h, bold: true)],
        ),
        for (final r in rows)
          pw.TableRow(children: [for (final c in r) _cell(c)]),
      ],
    );
  }

  static pw.Widget _footer(pw.Context ctx) => pw.Align(
        alignment: pw.Alignment.centerRight,
        child: pw.Text(
          'BusSejiwa - Page ${ctx.pageNumber} / ${ctx.pagesCount}',
          style: pw.TextStyle(fontSize: 8),
        ),
      );

  static pw.Widget _h(String s) => pw.Padding(
        padding: const pw.EdgeInsets.only(top: 14, bottom: 6),
        child: _text(s, size: 13, bold: true),
      );

  static String _score(BusReport r) => r.rating == null
      ? 'N/A'
      : '${r.rating!.score.round()}${r.rating!.isProvisional ? '*' : ''}';

  static pw.Widget _severityBar(BusReport r) {
    final parts = <pw.Widget>[];
    const colors = {
      Severity.warning: PdfColors.amber,
      Severity.danger: PdfColors.orange,
      Severity.critical: PdfColors.red,
    };
    for (final s in Severity.values) {
      final n = r.countOf(s);
      if (n == 0) continue;
      parts.add(pw.Expanded(
        flex: n,
        child: pw.Container(
          height: 16,
          alignment: pw.Alignment.center,
          color: colors[s],
          child: pw.Text(
            '${s.name} $n',
            style: pw.TextStyle(fontSize: 8, color: PdfColors.white),
          ),
        ),
      ));
    }
    return pw.Row(children: parts);
  }

  // ------------------------------------------------- compliance summary

  /// Operator ranking + every bus + the buses that need attention.
  static Future<Uint8List> complianceSummary({
    required List<BusReport> reports,
    required int days,
    required DateTime generatedAt,
    required String scopeLabel,
  }) async {
    final doc = pw.Document(title: 'BusSejiwa Compliance Summary');
    final from = generatedAt.subtract(Duration(days: days));

    final events = reports.fold<int>(0, (a, r) => a + r.total);
    final critical =
        reports.fold<int>(0, (a, r) => a + r.countOf(Severity.critical));
    final danger =
        reports.fold<int>(0, (a, r) => a + r.countOf(Severity.danger));
    final warning =
        reports.fold<int>(0, (a, r) => a + r.countOf(Severity.warning));
    final highRisk = reports.fold<int>(0, (a, r) => a + r.highRiskCount);
    final excessSum = reports.fold<double>(
        0, (a, r) => a + r.violations.fold<double>(0, (x, v) => x + v.excessKmh));

    var safe = 0, caution = 0, high = 0, unrated = 0;
    for (final r in reports) {
      if (r.rating == null) {
        unrated++;
      } else if (r.rating!.score >= 80) {
        safe++;
      } else if (r.rating!.score >= 60) {
        caution++;
      } else {
        high++;
      }
    }

    final sortedBuses = [...reports]..sort((a, b) => b.total.compareTo(a.total));
    final attention = sortedBuses
        .where((r) =>
            (r.rating != null && r.rating!.score < 60) ||
            r.countOf(Severity.critical) > 0)
        .take(15)
        .toList();

    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(32),
        footer: _footer,
        build: (ctx) => [
          _text('BusSejiwa Compliance Summary', size: 20, bold: true),
          pw.SizedBox(height: 4),
          _text('Scope: $scopeLabel'),
          _text('Period: last $days days (${dateStamp(from)} to '
              '${dateStamp(generatedAt)})'),
          _text('Generated: ${dateTimeStamp(generatedAt)}'),
          pw.SizedBox(height: 4),
          _text(
            'This report covers buses and operators, not individual drivers. '
            'Events are speeding events recorded by passengers\' phones.',
            size: 8.5,
          ),
          _h('Overview'),
          _table(
            ['Measure', 'Value'],
            [
              ['Buses covered', '${reports.length}'],
              ['Speeding events', '$events'],
              ['Critical / danger / warning', '$critical / $danger / $warning'],
              ['Events in high-risk zones', '$highRisk'],
              [
                'Average excess over the limit',
                events == 0 ? '-' : '+${(excessSum / events).round()} km/h',
              ],
              [
                'Buses by tier (safe / caution / high risk / unrated)',
                '$safe / $caution / $high / $unrated',
              ],
            ],
          ),
          _h('Operator ranking (highest average safety score first)'),
          _table(
            [
              'Operator',
              'Buses',
              'Avg score',
              'Events',
              'Critical',
              'Danger',
              'Warning',
              'High-risk',
              'Avg excess',
            ],
            [
              for (final s in summarizeOperators(reports))
                [
                  s.name,
                  '${s.buses}',
                  s.avgScore == null ? 'N/A' : s.avgScore!.toStringAsFixed(1),
                  '${s.events}',
                  '${s.critical}',
                  '${s.danger}',
                  '${s.warning}',
                  '${s.highRisk}',
                  s.events == 0 ? '-' : '+${s.avgExcess.round()} km/h',
                ],
            ],
          ),
          _h('Buses'),
          _table(
            [
              'Bus',
              'Operator',
              'Score',
              'Events',
              'Critical',
              'Danger',
              'Warning',
              'High-risk',
              'Avg excess',
            ],
            [
              for (final r in sortedBuses)
                [
                  r.plate,
                  r.operatorName,
                  _score(r),
                  '${r.total}',
                  '${r.countOf(Severity.critical)}',
                  '${r.countOf(Severity.danger)}',
                  '${r.countOf(Severity.warning)}',
                  '${r.highRiskCount}',
                  r.total == 0 ? '-' : '+${r.avgExcess.round()} km/h',
                ],
            ],
          ),
          _text('* provisional score (fewer than ${Rating.minTripsForRating} '
              'rated trips)', size: 8),
          if (attention.isNotEmpty) ...[
            _h('Buses needing attention'),
            _text('Safety score below 60 or at least one critical event.',
                size: 9),
            pw.SizedBox(height: 6),
            for (final r in attention)
              pw.Padding(
                padding: const pw.EdgeInsets.only(bottom: 8),
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    _text(
                      '${r.plate} - ${r.operatorName} - score ${_score(r)} - '
                      '${r.total} events (${r.countOf(Severity.critical)} '
                      'critical)',
                      bold: true,
                      size: 9.5,
                    ),
                    for (final line in r.recommendations(days).take(2))
                      _text('- $line', size: 9),
                  ],
                ),
              ),
          ],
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
        if (hours[h] > 0)
          '${h.toString().padLeft(2, '0')}:00 (${hours[h]})',
    ];

    final penalties = (rating?.penalties.entries ?? const <MapEntry<String, double>>[])
        .where((e) => e.value > 0)
        .toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final trend = rating?.trend ?? const <RatingPoint>[];

    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(32),
        footer: _footer,
        build: (ctx) => [
          _text('BusSejiwa Coaching Report', size: 20, bold: true),
          pw.SizedBox(height: 4),
          _text('${r.plate}  ${r.operatorName}', size: 13, bold: true),
          if ((r.bus?.route ?? '').isNotEmpty) _text(r.bus!.route),
          _text('Period: last $days days (${dateStamp(from)} to '
              '${dateStamp(generatedAt)})'),
          _text('Generated: ${dateTimeStamp(generatedAt)}'),
          pw.SizedBox(height: 4),
          _text(
            'This report is about the bus, not an individual driver.',
            size: 8.5,
          ),
          _h('Safety score'),
          _text(
            rating == null
                ? 'No safety score yet for this bus.'
                : '${rating.score.round()} / 100 - ${scoreTier(rating.score)}'
                    '${rating.isProvisional ? ' (provisional: fewer than ${Rating.minTripsForRating} rated trips)' : ''}'
                    ' - ${rating.tripsCounted} trips counted',
          ),
          _h('Summary'),
          _table(
            ['Measure', 'Value'],
            [
              ['Speeding events', '${r.total}'],
              ['Events in high-risk zones', '${r.highRiskCount}'],
              [
                'Average excess over the limit',
                r.total == 0 ? '-' : '+${r.avgExcess.round()} km/h',
              ],
              [
                'Worst excess over the limit',
                r.total == 0 ? '-' : '+${r.maxExcess.round()} km/h',
              ],
              [
                'Top speed recorded',
                r.total == 0 ? '-' : '${r.maxSpeed.round()} km/h',
              ],
              ['Time over the limit', '${r.totalDurationSec} s'],
            ],
          ),
          if (r.total > 0) ...[
            pw.SizedBox(height: 8),
            _text('Severity', bold: true),
            pw.SizedBox(height: 4),
            _severityBar(r),
          ],
          if (penalties.isNotEmpty) ...[
            _h('What costs the most points'),
            _table(
              ['Behaviour', 'Points lost'],
              [
                for (final e in penalties)
                  [penaltyLabel(e.key), '-${e.value.toStringAsFixed(1)}'],
              ],
            ),
          ],
          if (trend.length >= 2) ...[
            _h('Safety score trend'),
            _table(
              ['Date', 'Score'],
              [
                for (final p in trend)
                  [dateStamp(p.date), p.score.toStringAsFixed(1)],
              ],
            ),
          ],
          if (r.total > 0) ...[
            _h('When and where'),
            _text(peak.isEmpty
                ? 'No time pattern.'
                : 'Busiest hours (events): ${peak.join(', ')}'),
            if (r.topRoads.isNotEmpty) ...[
              pw.SizedBox(height: 4),
              _text('Roads with most events:'),
              for (final e in r.topRoads) _text('- ${e.key}: ${e.value} events'),
            ],
          ],
          _h('Recommendations'),
          for (final line in r.recommendations(days))
            pw.Padding(
              padding: const pw.EdgeInsets.only(bottom: 4),
              child: _text('- $line'),
            ),
        ],
      ),
    );
    return doc.save();
  }
}
