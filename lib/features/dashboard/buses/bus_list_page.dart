import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../../core/models/models.dart';
import '../../rating/rating_config.dart';
import '../../rating/rating_service.dart';
import '../../rating/speed_severity.dart';
import '../../rating/time_ago.dart';
import '../coaching/coaching_report.dart';
import '../dashboard_service.dart';
import '../export/export_format.dart';
import '../export/file_download.dart';
import '../export/pdf_reports.dart';
import '../export/report_loader.dart';
import '../live_monitoring/live_monitoring_page.dart' show ScoreBadge, busTypeLabel;
import '../theme/dashboard_theme.dart';
import '../widgets/filter_box.dart';
import 'bus_report_dialog.dart';

/// Buses: every bus in the dataset (data.gov.my + our demo buses), used or
/// not, with its safety score and how often it sped in the chosen period.
/// Tap a bus for its coaching report (what to tell the driver, PDF) and its
/// profile (details, QR). Impossible speeds (GPS mistakes) that the admin
/// should check are listed at the top.
class BusListPage extends StatefulWidget {
  const BusListPage({super.key, required this.user});
  final AppUser user;

  @override
  State<BusListPage> createState() => _BusListPageState();
}

/// same bands as the score: under 60, 60-79, 80+, or no rides yet
enum _Safety { any, speeding, caution, safe, notRated }

class _BusListPageState extends State<BusListPage> {
  final _service = DashboardService();
  final _loader = ReportLoader();
  late final Stream<List<Bus>> _buses = _service.streamAllBuses();
  late final Stream<List<Rating>> _ratings = RatingService().streamAllRatings();
  late final Stream<List<Violation>> _impossible =
      RatingService().streamImpossibleSpeeds();

  // speeding events in the chosen period (for the Speeding column and the
  // coaching report). The score itself has its own time weighting.
  int _days = 30;
  List<Violation>? _violations;
  bool _truncated = false;
  String? _violationError;
  static const _limit = 2000;

  String _query = '';
  String? _operator; // null = all operators
  _Safety _safety = _Safety.any;
  int _page = 0;

  static const _pageSize = 25;

  @override
  void initState() {
    super.initState();
    _loadViolations();
  }

  Future<void> _loadViolations() async {
    setState(() {
      _violations = null;
      _violationError = null;
    });
    try {
      final from = DateTime.now().subtract(Duration(days: _days));
      final list = await _service.fetchViolations(from: from, limit: _limit);
      if (!mounted) return;
      setState(() {
        _violations = list;
        _truncated = list.length >= _limit;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _violationError = '$e');
    }
  }

  bool _canSee(Bus b) =>
      widget.user.isAdmin || b.operatorId == widget.user.operatorId;

  void _set(VoidCallback change) => setState(() {
        change();
        _page = 0; // back to page 1 when a filter changes
      });

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<Bus>>(
      stream: _buses,
      builder: (context, busSnap) => StreamBuilder<List<Rating>>(
        stream: _ratings,
        builder: (context, rSnap) {
          if (busSnap.hasError) {
            return Center(child: Text('Could not load buses:\n${busSnap.error}'));
          }
          final allBuses = busSnap.data;
          if (allBuses == null) {
            return const Center(child: CircularProgressIndicator());
          }
          final ratingById = <String, Rating>{
            for (final r in rSnap.data ?? const <Rating>[]) r.busId: r,
          };
          bool inUse(Bus b) => (ratingById[b.id]?.tripsCounted ?? 0) > 0;
          _Safety safetyOf(Bus b) {
            final r = ratingById[b.id];
            if (r == null || r.tripsCounted == 0) return _Safety.notRated;
            if (r.score < 60) return _Safety.speeding;
            if (r.score < 80) return _Safety.caution;
            return _Safety.safe;
          }

          final eventsByBus = <String, List<Violation>>{};
          for (final v in _violations ?? const <Violation>[]) {
            eventsByBus.putIfAbsent(v.busId, () => []).add(v);
          }

          final all = allBuses.where(_canSee).toList();
          final safetyCount = {
            for (final g in _Safety.values)
              g: g == _Safety.any
                  ? all.length
                  : all.where((b) => safetyOf(b) == g).length,
          };
          final busById = {for (final b in all) b.id: b};
          final operators = <String>{
            for (final b in all)
              if (b.operatorName.isNotEmpty) b.operatorName,
          }.toList()
            ..sort();

          final q = _query.trim().toLowerCase();
          final rows = all.where((b) {
            if (_operator != null && b.operatorName != _operator) return false;
            if (_safety != _Safety.any && safetyOf(b) != _safety) return false;
            if (q.isEmpty) return true;
            return b.plateNumber.toLowerCase().contains(q) ||
                b.id.toLowerCase().contains(q) ||
                b.route.toLowerCase().contains(q);
          }).toList()
            // buses in use first (lowest score first), then by plate
            ..sort((a, b) {
              if (inUse(a) != inUse(b)) return inUse(a) ? -1 : 1;
              if (inUse(a) && inUse(b)) {
                final c = ratingById[a.id]!.score.compareTo(ratingById[b.id]!.score);
                if (c != 0) return c;
              }
              return a.plateNumber.compareTo(b.plateNumber);
            });

          final pages = rows.isEmpty ? 1 : (rows.length + _pageSize - 1) ~/ _pageSize;
          final page = _page >= pages ? pages - 1 : _page;
          final shown = rows.skip(page * _pageSize).take(_pageSize).toList();

          BusReport reportFor(Bus b) {
            final r = ratingById[b.id];
            return BusReport(
              busId: b.id,
              bus: b,
              // a rating with no rides yet counts as not rated
              rating: (r?.tripsCounted ?? 0) > 0 ? r : null,
              violations: eventsByBus[b.id] ?? const [],
            );
          }

          return ListView(
            padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
            children: [
              // impossible speeds (GPS mistakes) to check
              _SpeedChecks(
                stream: _impossible,
                busById: busById,
                onOpenBus: (b) => _openBus(reportFor(b), inUse(b)),
              ),
              // filters: search, operator, days
              Wrap(
                spacing: 10,
                runSpacing: 10,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SizedBox(
                    width: 260,
                    child: TextField(
                      decoration: const InputDecoration(
                        prefixIcon: Icon(Icons.search),
                        hintText: 'Search plate or route',
                        isDense: true,
                      ),
                      onChanged: (v) => _set(() => _query = v),
                    ),
                  ),
                  if (widget.user.isAdmin)
                    FilterBox(
                      icon: Icons.business_outlined,
                      active: _operator != null,
                      child: DropdownButton<String>(
                        value: _operator,
                        hint: const Text('All operators'),
                        underline: const SizedBox(),
                        isDense: true,
                        icon: const Icon(Icons.keyboard_arrow_down_rounded),
                        style: filterTextStyle(context),
                        items: [
                          const DropdownMenuItem<String>(
                              value: '', child: Text('All operators')),
                          for (final o in operators)
                            DropdownMenuItem<String>(value: o, child: Text(o)),
                        ],
                        onChanged: (v) => _set(
                            () => _operator = (v == null || v.isEmpty) ? null : v),
                      ),
                    ),
                  FilterBox(
                    icon: Icons.calendar_today_outlined,
                    active: _days != 30,
                    child: DropdownButton<int>(
                      value: _days,
                      underline: const SizedBox(),
                      isDense: true,
                      icon: const Icon(Icons.keyboard_arrow_down_rounded),
                      style: filterTextStyle(context),
                      items: const [
                        DropdownMenuItem(value: 7, child: Text('Last 7 days')),
                        DropdownMenuItem(value: 30, child: Text('Last 30 days')),
                        DropdownMenuItem(value: 90, child: Text('Last 90 days')),
                      ],
                      onChanged: (d) {
                        if (d == null || d == _days) return;
                        _days = d;
                        _loadViolations();
                      },
                    ),
                  ),
                  IconButton(
                    tooltip: 'Refresh',
                    icon: const Icon(Icons.refresh),
                    onPressed: _violations == null && _violationError == null
                        ? null
                        : _loadViolations,
                  ),
                ],
              ),
              const SizedBox(height: 10),
              const SizedBox(height: 4),
              // score bands as cards: tap one to show only those buses, tap
              // it again (or "All buses") to show every bus
              Wrap(
                spacing: 12,
                runSpacing: 10,
                children: [
                  for (final g in _Safety.values)
                    _BandCard(
                      value: '${safetyCount[g]}',
                      label: switch (g) {
                        _Safety.any => 'All buses',
                        _Safety.speeding => 'Needs Caution · under 60',
                        _Safety.caution => 'Moderate Risk · 60-79',
                        _Safety.safe => 'Good Safety Record · 80+',
                        _Safety.notRated => 'Not rated yet',
                      },
                      color: switch (g) {
                        _Safety.any => DashColors.green,
                        _Safety.speeding => DashColors.red,
                        _Safety.caution => DashColors.amber,
                        _Safety.safe => DashColors.emerald,
                        _Safety.notRated => DashColors.muted,
                      },
                      selected: _safety == g,
                      onTap: () => _set(() => _safety =
                          (g == _Safety.any || _safety == g) ? _Safety.any : g),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                _violationError != null
                    ? 'Could not load speeding events: $_violationError'
                    : 'Tap a card to filter, tap a bus for its coaching report and profile. '
                        'Speeding = events in the last $_days days'
                        '${_truncated ? ' (newest $_limit only)' : ''}; '
                        'the score uses its own time weighting.',
                style: TextStyle(
                  color: _violationError != null ? DashColors.red : DashColors.muted,
                  fontSize: 12.5,
                ),
              ),
              const SizedBox(height: 10),
              Card(
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    const _HeaderRow(),
                    const Divider(height: 1),
                    if (shown.isEmpty)
                      const Padding(
                        padding: EdgeInsets.all(32),
                        child: Text('No bus matches.',
                            style: TextStyle(color: DashColors.muted)),
                      )
                    else
                      for (final b in shown) ...[
                        _BusRow(
                          bus: b,
                          rating: ratingById[b.id],
                          events: _violations == null
                              ? null
                              : (eventsByBus[b.id] ?? const <Violation>[]),
                          onQr: () => _showQr(context, b),
                          onOpen: () => _openBus(reportFor(b), inUse(b)),
                        ),
                        const Divider(height: 1),
                      ],
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Text(
                    rows.isEmpty
                        ? ''
                        : '${page * _pageSize + 1}–${page * _pageSize + shown.length} of ${rows.length} buses',
                    style: const TextStyle(color: DashColors.muted, fontSize: 12.5),
                  ),
                  const Spacer(),
                  IconButton(
                    tooltip: 'Previous',
                    onPressed: page > 0 ? () => setState(() => _page = page - 1) : null,
                    icon: const Icon(Icons.chevron_left),
                  ),
                  Text('${page + 1} / $pages'),
                  IconButton(
                    tooltip: 'Next',
                    onPressed: page < pages - 1
                        ? () => setState(() => _page = page + 1)
                        : null,
                    icon: const Icon(Icons.chevron_right),
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }

  /// coaching report + profile pop-up for one bus
  void _openBus(BusReport report, bool inUse) {
    showBusDialog(
      context,
      report: report,
      days: _days,
      inUse: inUse,
      onDownloadPdf: () => _downloadPdf(report),
    );
  }

  /// Coaching PDF for one bus. Reads the database again first, so the file
  /// has the newest events even if this page was opened a while ago.
  Future<void> _downloadPdf(BusReport current) async {
    try {
      final data = await _loader.load(days: _days);
      var report = current;
      for (final r in data.reports) {
        if (r.busId == current.busId) report = r;
      }
      final bytes = await PdfReports.busCoachingReport(
        report: report,
        days: _days,
        generatedAt: DateTime.now(),
      );
      final plate =
          report.plate.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '');
      final name =
          'bussejiwa_coaching_${plate}_${dateStamp(DateTime.now())}_${_days}d.pdf';
      await downloadFile(
        filename: name,
        bytes: bytes,
        mimeType: 'application/pdf',
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Saved $name')));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Download failed: $e')));
    }
  }

  /// big QR to print or screenshot
  void _showQr(BuildContext context, Bus b) {
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(b.plateNumber),
        content: SizedBox(
          width: 280,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('${busTypeLabel(b.busType)} · ${b.operatorName}',
                  textAlign: TextAlign.center),
              const SizedBox(height: 12),
              SizedBox(
                width: 240,
                height: 240,
                child: QrImageView(
                  data: b.id,
                  size: 240,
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
              Text('Bus ID: ${b.id}',
                  style: const TextStyle(fontWeight: FontWeight.w600)),
              const Text('Print and stick inside the bus.',
                  style: TextStyle(color: DashColors.muted, fontSize: 12)),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: b.id));
              ScaffoldMessenger.of(context)
                  .showSnackBar(SnackBar(content: Text('Copied ${b.id}')));
            },
            child: const Text('Copy ID'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }
}

// column widths shared by header and rows (flex)
const _cols = [3, 2, 1, 2, 1];

class _HeaderRow extends StatelessWidget {
  const _HeaderRow();

  @override
  Widget build(BuildContext context) {
    const labels = ['Bus', 'Type', 'Score', 'Speeding', 'QR'];
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          for (var i = 0; i < labels.length; i++)
            Expanded(
              flex: _cols[i],
              child: Text(
                labels[i],
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: DashColors.ink,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _BusRow extends StatelessWidget {
  const _BusRow({
    required this.bus,
    required this.rating,
    required this.events,
    required this.onQr,
    required this.onOpen,
  });

  final Bus bus;
  final Rating? rating;
  final List<Violation>? events; // null while loading
  final VoidCallback onQr;
  final VoidCallback onOpen;

  Widget _cell(int i, Widget child) => Expanded(
      flex: _cols[i], child: Align(alignment: Alignment.centerLeft, child: child));

  @override
  Widget build(BuildContext context) {
    final critical = events?.where((v) => v.severity == Severity.critical).length ?? 0;
    return InkWell(
      onTap: onOpen,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Row(
          children: [
            // plate, operator underneath
            _cell(
              0,
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(bus.plateNumber,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 13.5, fontWeight: FontWeight.w700)),
                  Text(bus.operatorName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 12, color: DashColors.muted)),
                ],
              ),
            ),
            _cell(1, Text(busTypeLabel(bus.busType),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 13))),
            _cell(2, ScoreBadge(rating: rating)),
            // one number for the period, red dot if any were critical
            _cell(
              3,
              events == null
                  ? const Text('…', style: TextStyle(color: DashColors.muted))
                  : Tooltip(
                      message: critical > 0
                          ? '${events!.length} speeding events, $critical critical'
                          : '${events!.length} speeding events',
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '${events!.length}',
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: events!.isEmpty
                                  ? FontWeight.w400
                                  : FontWeight.w700,
                              color: events!.isEmpty
                                  ? DashColors.muted
                                  : DashColors.ink,
                            ),
                          ),
                          if (critical > 0) ...[
                            const SizedBox(width: 6),
                            const CircleAvatar(
                                radius: 4, backgroundColor: DashColors.red),
                          ],
                        ],
                      ),
                    ),
            ),
            _cell(4, IconButton(
              tooltip: 'Show QR',
              icon: const Icon(Icons.qr_code_2_rounded),
              onPressed: onQr,
            )),
          ],
        ),
      ),
    );
  }
}

/// speeds over the maximum a bus can really do (150 km/h): not counted in the
/// score, probably a GPS mistake. Admin checks them here.
class _SpeedChecks extends StatefulWidget {
  const _SpeedChecks({
    required this.stream,
    required this.busById,
    required this.onOpenBus,
  });

  final Stream<List<Violation>> stream;
  final Map<String, Bus> busById;
  final void Function(Bus) onOpenBus;

  @override
  State<_SpeedChecks> createState() => _SpeedChecksState();
}

class _SpeedChecksState extends State<_SpeedChecks> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<Violation>>(
      stream: widget.stream,
      builder: (context, snap) {
        final list = (snap.data ?? const <Violation>[])
            .where((v) => widget.busById.containsKey(v.busId))
            .toList();
        if (list.isEmpty) return const SizedBox.shrink();

        return Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: Card(
            color: DashColors.amber.withValues(alpha: 0.10),
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.report_gmailerrorred_rounded,
                      color: DashColors.amber),
                  title: Text(
                    '${list.length} impossible ${list.length == 1 ? 'speed' : 'speeds'} to check',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  subtitle: Text(
                    'Over ${RatingConfig.standard.maxRealSpeedKmh.toStringAsFixed(0)} km/h, '
                    'faster than a bus can go. Not counted in the score, '
                    'probably a GPS mistake.',
                  ),
                  trailing: Icon(_open ? Icons.expand_less : Icons.expand_more),
                  onTap: () => setState(() => _open = !_open),
                ),
                if (_open)
                  for (final v in list.take(20)) _tile(v),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _tile(Violation v) {
    final bus = widget.busById[v.busId]!;
    final limit = SpeedSeverity.limitShown(v.limitKmh);
    final road = (v.roadName ?? '').trim();
    return ListTile(
      dense: true,
      title: Text(
        '${bus.plateNumber} · ${v.speedKmh.toStringAsFixed(0)} km/h '
        '(limit ${limit.toStringAsFixed(0)})',
      ),
      subtitle: Text([
        if (road.isNotEmpty && road.toLowerCase() != 'unknown road') road,
        timeAgo(v.timestamp),
      ].join(' · ')),
      onTap: () => widget.onOpenBus(bus),
    );
  }
}

/// summary card that filters by score band, same look as the Violations
/// cards; [selected] draws an outline in its colour
class _BandCard extends StatelessWidget {
  const _BandCard({
    required this.value,
    required this.label,
    required this.color,
    required this.selected,
    required this.onTap,
  });

  final String value;
  final String label;
  final Color color;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: selected ? 'Showing $label' : 'Show $label',
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            width: 200,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: color.withValues(alpha: selected ? 0.16 : 0.08),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: selected ? color : Colors.transparent,
                width: 1.5,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(value, style: dashDisplay(size: 20, color: color)),
                Text(label,
                    style: const TextStyle(
                        fontSize: 12, color: DashColors.muted)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
