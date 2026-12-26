import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../../core/models/models.dart';
import '../../lookup/bus_profile_screen.dart';
import '../coaching/coaching_report.dart';
import '../live_monitoring/live_monitoring_page.dart' show busTypeLabel;
import '../theme/dashboard_theme.dart';
import '../widgets/severity_style.dart';

/// Pop-up for one bus from the Buses page, with two tabs:
///  - Coaching report: what the bus did wrong in the period and what to tell
///    the driver (proposal 5.1 "coaching reports"), with a PDF download
///  - Profile: bus details, QR and a link to the full bus profile
Future<void> showBusDialog(
  BuildContext context, {
  required BusReport report,
  required int days,
  required bool inUse,
  required Future<void> Function() onDownloadPdf,
}) {
  return showDialog<void>(
    context: context,
    builder: (dialogContext) => Dialog(
      insetPadding: const EdgeInsets.all(24),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1100),
        child: _BusDialog(
          report: report,
          days: days,
          inUse: inUse,
          onDownloadPdf: onDownloadPdf,
          onClose: () => Navigator.of(dialogContext).pop(),
        ),
      ),
    ),
  );
}

class _BusDialog extends StatefulWidget {
  const _BusDialog({
    required this.report,
    required this.days,
    required this.inUse,
    required this.onDownloadPdf,
    required this.onClose,
  });

  final BusReport report;
  final int days;
  final bool inUse;
  final Future<void> Function() onDownloadPdf;
  final VoidCallback onClose;

  @override
  State<_BusDialog> createState() => _BusDialogState();
}

class _BusDialogState extends State<_BusDialog>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 2, vsync: this)
    ..addListener(() {
      if (mounted) setState(() {});
    });

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.report;
    final rating = r.rating;
    final bus = r.bus;
    final sub = [
      if ((bus?.operatorName ?? '').isNotEmpty) bus!.operatorName,
      if ((bus?.route ?? '').isNotEmpty) bus!.route,
    ].join(' · ');

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // header
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 12, 0),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: DashColors.greenTint,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(Icons.directions_bus_rounded,
                    color: DashColors.green),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(r.plate, style: dashDisplay(size: 22)),
                    Text(
                      sub,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style:
                          const TextStyle(color: DashColors.muted, fontSize: 13),
                    ),
                  ],
                ),
              ),
              if (rating != null) _ScorePill(rating: rating),
              const SizedBox(width: 12),
              _PdfButton(onPressed: widget.onDownloadPdf),
              const SizedBox(width: 4),
              IconButton(
                tooltip: 'Close',
                icon: const Icon(Icons.close_rounded),
                onPressed: widget.onClose,
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: TabBar(
            controller: _tabs,
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            labelColor: DashColors.green,
            unselectedLabelColor: DashColors.muted,
            indicatorColor: DashColors.green,
            labelStyle: const TextStyle(fontWeight: FontWeight.w700),
            tabs: const [
              Tab(text: 'Coaching report'),
              Tab(text: 'Profile'),
            ],
          ),
        ),
        const Divider(height: 1),
        Flexible(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: _tabs.index == 0
                ? _CoachingView(report: r, days: widget.days)
                : _ProfileView(report: r, inUse: widget.inUse),
          ),
        ),
      ],
    );
  }
}

// ------------------------------------------------------------ coaching tab

class _CoachingView extends StatelessWidget {
  const _CoachingView({required this.report, required this.days});
  final BusReport report;
  final int days;

  @override
  Widget build(BuildContext context) {
    final r = report;
    final rating = r.rating;

    final left = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (r.total > 0) ...[
          _title('Severity'),
          _SeverityBar(report: r),
          const SizedBox(height: 20),
        ],
        if (rating != null && rating.penalties.isNotEmpty) ...[
          _title('What costs the most points'),
          _PenaltyBars(penalties: rating.penalties),
        ],
        if (r.total == 0 && rating == null)
          const Text(
            'Nobody has ridden this bus yet, so there is nothing to coach.',
            style: TextStyle(color: DashColors.muted),
          ),
      ],
    );

    final right = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (r.topRoads.isNotEmpty) ...[
          _title('Where it happens most'),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final e in r.topRoads) _RoadChip(road: e.key, count: e.value),
            ],
          ),
          const SizedBox(height: 20),
        ],
        _AdviceBox(
          lines: r.recommendations(days),
          provisional: rating?.isProvisional ?? false,
        ),
      ],
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Last $days days',
            style: const TextStyle(color: DashColors.muted, fontSize: 12.5)),
        const SizedBox(height: 10),
        Row(
          children: [
            _Tile(
              icon: Icons.warning_amber_rounded,
              color: DashColors.amber,
              value: '${r.total}',
              label: 'Speeding events',
            ),
            _Tile(
              icon: Icons.trending_up_rounded,
              color: DashColors.orange,
              value: r.total == 0 ? '-' : '+${r.maxExcess.round()} km/h',
              label: 'Worst excess',
            ),
            _Tile(
              icon: Icons.speed_rounded,
              color: DashColors.red,
              value: r.total == 0 ? '-' : '${r.maxSpeed.round()} km/h',
              label: 'Top speed',
            ),
            _Tile(
              icon: Icons.timer_outlined,
              color: DashColors.green,
              value: _duration(r.totalDurationSec),
              label: 'Time over limit',
              last: true,
            ),
          ],
        ),
        const SizedBox(height: 22),
        // wide: two columns, narrow: stacked
        LayoutBuilder(
          builder: (context, c) => c.maxWidth < 800
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [left, const SizedBox(height: 20), right],
                )
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(flex: 3, child: left),
                    const SizedBox(width: 32),
                    Expanded(flex: 2, child: right),
                  ],
                ),
        ),
      ],
    );
  }
}

// ------------------------------------------------------------- profile tab

class _ProfileView extends StatelessWidget {
  const _ProfileView({required this.report, required this.inUse});
  final BusReport report;
  final bool inUse;

  @override
  Widget build(BuildContext context) {
    final bus = report.bus;
    final rating = report.rating;

    Widget row(String k, String v) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 130,
                child: Text(k,
                    style: const TextStyle(
                        color: DashColors.muted, fontWeight: FontWeight.w600)),
              ),
              Expanded(child: Text(v.isEmpty ? '-' : v)),
            ],
          ),
        );

    final details = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        row('Plate', report.plate),
        row('Operator', bus?.operatorName ?? ''),
        if (bus != null) row('Type', busTypeLabel(bus.busType)),
        row('Route', bus?.route ?? ''),
        row('Status', inUse ? 'In use' : 'Not used yet'),
        row(
          'Safety score',
          rating == null
              ? 'Not rated yet'
              : '${rating.score.toStringAsFixed(1)} · ${_tier(rating.score)}'
                  '${rating.isProvisional ? ' (provisional)' : ''}',
        ),
        if (rating != null) row('Rides counted', '${rating.tripsCounted}'),
        row('Bus ID', report.busId),
        const SizedBox(height: 14),
        if (bus != null)
          FilledButton.icon(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => BusProfileScreen(bus: bus),
              ),
            ),
            icon: const Icon(Icons.open_in_new_rounded),
            label: const Text('Open full bus profile'),
          ),
        const SizedBox(height: 6),
        const Text(
          'The same profile passengers see: score explanation and history.',
          style: TextStyle(color: DashColors.muted, fontSize: 12.5),
        ),
      ],
    );

    final qr = Column(
      children: [
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            border: Border.all(color: DashColors.line),
            borderRadius: BorderRadius.circular(14),
          ),
          child: QrImageView(
            data: report.busId,
            size: 180,
            eyeStyle: const QrEyeStyle(
              eyeShape: QrEyeShape.square,
              color: DashColors.greenDark,
            ),
            dataModuleStyle: const QrDataModuleStyle(
              dataModuleShape: QrDataModuleShape.square,
              color: DashColors.greenDark,
            ),
          ),
        ),
        const SizedBox(height: 8),
        const Text('Print and stick inside the bus.',
            style: TextStyle(color: DashColors.muted, fontSize: 12)),
        TextButton.icon(
          onPressed: () {
            Clipboard.setData(ClipboardData(text: report.busId));
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text('Copied ${report.busId}')),
            );
          },
          icon: const Icon(Icons.copy_rounded, size: 16),
          label: const Text('Copy bus ID'),
        ),
      ],
    );

    return LayoutBuilder(
      builder: (context, c) => c.maxWidth < 700
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [details, const SizedBox(height: 20), Center(child: qr)],
            )
          : Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: details),
                const SizedBox(width: 32),
                qr,
              ],
            ),
    );
  }
}

// ------------------------------------------------------------ small parts

Color _scoreColor(double score) {
  if (score >= 80) return Colors.green.shade700;
  if (score >= 60) return Colors.amber.shade800;
  return Colors.red;
}

String _tier(double score) {
  // same names as the phone app
  if (score >= 80) return 'Good Safety Record';
  if (score >= 60) return 'Moderate Risk';
  return 'Needs Caution';
}

String _duration(int sec) {
  if (sec <= 0) return '0 s';
  if (sec < 120) return '$sec s';
  return '${(sec / 60).round()} min';
}

Widget _title(String t) => Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Text(t,
          style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
    );

class _ScorePill extends StatelessWidget {
  const _ScorePill({required this.rating});
  final Rating rating;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: _scoreColor(rating.score),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        children: [
          Text(
            '${rating.score.round()}${rating.isProvisional ? '*' : ''}',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 20,
              fontWeight: FontWeight.w800,
            ),
          ),
          Text(
            _tier(rating.score),
            style: const TextStyle(color: Colors.white, fontSize: 11),
          ),
        ],
      ),
    );
  }
}

/// "Download PDF" with its own spinner
class _PdfButton extends StatefulWidget {
  const _PdfButton({required this.onPressed});
  final Future<void> Function() onPressed;

  @override
  State<_PdfButton> createState() => _PdfButtonState();
}

class _PdfButtonState extends State<_PdfButton> {
  bool _busy = false;

  Future<void> _tap() async {
    setState(() => _busy = true);
    try {
      await widget.onPressed();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return OutlinedButton.icon(
      onPressed: _busy ? null : _tap,
      icon: _busy
          ? const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.picture_as_pdf_outlined),
      label: Text(_busy ? 'Preparing…' : 'Download PDF'),
    );
  }
}

class _SeverityBar extends StatelessWidget {
  const _SeverityBar({required this.report});
  final BusReport report;

  @override
  Widget build(BuildContext context) {
    final parts = <Widget>[];
    final legend = <Widget>[];
    for (final s in Severity.values) {
      final n = report.countOf(s);
      if (n == 0) continue;
      parts.add(Expanded(
        flex: n,
        child: Container(height: 12, color: severityColor(s)),
      ));
      legend.add(Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          CircleAvatar(radius: 4, backgroundColor: severityColor(s)),
          const SizedBox(width: 6),
          Text('${severityLabel(s)} $n', style: const TextStyle(fontSize: 12.5)),
        ],
      ));
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(99),
          child: Row(children: parts),
        ),
        const SizedBox(height: 8),
        Wrap(spacing: 16, children: legend),
      ],
    );
  }
}

class _PenaltyBars extends StatelessWidget {
  const _PenaltyBars({required this.penalties});
  final Map<String, double> penalties;

  static const _labels = {
    'frequency': 'Speeding frequency',
    'duration': 'Time over the limit',
    'magnitude': 'How far over the limit',
  };

  /// Readable label even if the rating code renames or adds a penalty,
  /// for example "nightSpeeding" becomes "Night speeding".
  static String _label(String key) {
    final known = _labels[key];
    if (known != null) return known;
    final spaced = key.replaceAllMapped(
      RegExp(r'([a-z])([A-Z])'),
      (m) => '${m[1]} ${m[2]}',
    );
    if (spaced.isEmpty) return key;
    return spaced[0].toUpperCase() + spaced.substring(1).toLowerCase();
  }

  @override
  Widget build(BuildContext context) {
    final entries = penalties.entries.where((e) => e.value > 0).toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    if (entries.isEmpty) {
      return const Text('No points were lost to penalties.');
    }
    final maxValue = entries.first.value;

    return Column(
      children: [
        for (final e in entries)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Row(
              children: [
                SizedBox(width: 170, child: Text(_label(e.key))),
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(99),
                    child: LinearProgressIndicator(
                      value: (e.value / maxValue).clamp(0.0, 1.0),
                      minHeight: 8,
                      color: DashColors.orange,
                      backgroundColor: DashColors.orange.withValues(alpha: 0.12),
                    ),
                  ),
                ),
                SizedBox(
                  width: 70,
                  child: Text(
                    '-${e.value.toStringAsFixed(1)}',
                    textAlign: TextAlign.right,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// one of the 4 number boxes
class _Tile extends StatelessWidget {
  const _Tile({
    required this.icon,
    required this.color,
    required this.value,
    required this.label,
    this.last = false,
  });

  final IconData icon;
  final Color color;
  final String value;
  final String label;
  final bool last;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Container(
        margin: EdgeInsets.only(right: last ? 0 : 12),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.07),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: const BoxDecoration(
                color: Colors.white,
                shape: BoxShape.circle,
              ),
              child: Icon(icon, size: 19, color: color),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(value,
                      style: dashDisplay(size: 19, weight: FontWeight.w700)),
                  Text(label,
                      style: const TextStyle(
                          fontSize: 12, color: DashColors.muted)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RoadChip extends StatelessWidget {
  const _RoadChip({required this.road, required this.count});
  final String road;
  final int count;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        border: Border.all(color: DashColors.line),
        borderRadius: BorderRadius.circular(99),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.place_outlined, size: 15, color: DashColors.muted),
          const SizedBox(width: 4),
          Text(road, style: const TextStyle(fontSize: 12.5)),
          const SizedBox(width: 6),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
            decoration: BoxDecoration(
              color: DashColors.greenTint,
              borderRadius: BorderRadius.circular(99),
            ),
            child: Text('$count',
                style: const TextStyle(
                    fontSize: 11.5, fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
  }
}

/// "What to tell the driver" box
class _AdviceBox extends StatelessWidget {
  const _AdviceBox({required this.lines, required this.provisional});
  final List<String> lines;
  final bool provisional;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: DashColors.greenTint,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.lightbulb_outline_rounded,
                  size: 18, color: DashColors.green),
              SizedBox(width: 8),
              Text('What to tell the driver',
                  style: TextStyle(fontWeight: FontWeight.w700)),
            ],
          ),
          const SizedBox(height: 8),
          for (final line in lines)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('•  '),
                  Expanded(child: Text(line)),
                ],
              ),
            ),
          if (provisional) ...[
            const SizedBox(height: 8),
            const Text('* fewer than 3 trips, score may change',
                style: TextStyle(fontSize: 11.5, color: DashColors.muted)),
          ],
        ],
      ),
    );
  }
}
