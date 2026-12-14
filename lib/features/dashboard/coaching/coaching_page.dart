import 'package:material_ui/material_ui.dart';

import '../../../core/models/models.dart';
import '../../../core/services/firestore_service.dart';
import '../../rating/rating_config.dart';
import '../dashboard_service.dart';
import '../widgets/severity_style.dart';
import 'coaching_report.dart';

/// Coaching Reports (proposal 5.1): per-bus summary of speeding behaviour with
/// the safety score, what costs the most points, and plain-language advice
/// for the operator. Reports are about buses/operators, not named drivers.
class CoachingPage extends StatefulWidget {
  const CoachingPage({super.key, required this.user});
  final AppUser user;

  @override
  State<CoachingPage> createState() => _CoachingPageState();
}

class _CoachingPageState extends State<CoachingPage> {
  static const _limit = 1000;

  final _service = DashboardService();
  final _db = FirestoreService();

  final Map<String, Bus> _buses = {};
  final Set<String> _lookedUp = {};

  List<BusReport> _reports = [];
  bool _loading = true;
  String? _error;
  bool _maybeTruncated = false;
  DateTime _generatedAt = DateTime.now();

  int _days = 30;
  String? _operatorId; // admin only
  String? _selectedBusId;
  int _sortColumn = 3;
  bool _ascending = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final from = DateTime.now().subtract(Duration(days: _days));
      final violations = await _service.fetchViolations(from: from, limit: _limit);
      final ratingList = await _db.getAllRatings();
      final ratings = {for (final r in ratingList) r.busId: r};

      final ids = <String>{
        ...violations.map((v) => v.busId),
        ...ratings.keys,
      }..removeWhere((id) => id.isEmpty);

      final missing = ids.where((id) => !_lookedUp.contains(id)).toList();
      _lookedUp.addAll(missing);
      final fetched = await Future.wait(missing.map(_db.getBusById));
      for (var i = 0; i < missing.length; i++) {
        final bus = fetched[i];
        if (bus != null) _buses[missing[i]] = bus;
      }

      final byBus = <String, List<Violation>>{};
      for (final v in violations) {
        byBus.putIfAbsent(v.busId, () => []).add(v);
      }

      final reports = [
        for (final id in ids)
          BusReport(
            busId: id,
            bus: _buses[id],
            rating: ratings[id],
            violations: byBus[id] ?? const [],
          ),
      ];

      if (!mounted) return;
      setState(() {
        _reports = reports;
        _maybeTruncated = violations.length >= _limit;
        _generatedAt = DateTime.now();
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '$e';
        _loading = false;
      });
    }
  }

  // ---------------------------------------------------------------- data

  List<BusReport> get _visible {
    final list = _reports.where((r) {
      final bus = r.bus;
      if (!widget.user.isAdmin) {
        return bus != null && bus.operatorId == widget.user.operatorId;
      }
      if (_operatorId != null) return bus?.operatorId == _operatorId;
      return true;
    }).toList();

    int cmp(BusReport a, BusReport b) {
      switch (_sortColumn) {
        case 0:
          return a.plate.compareTo(b.plate);
        case 1:
          return a.operatorName.compareTo(b.operatorName);
        case 2:
          return (a.rating?.score ?? -1).compareTo(b.rating?.score ?? -1);
        case 3:
          return a.total.compareTo(b.total);
        case 4:
          return a.countOf(Severity.critical).compareTo(b.countOf(Severity.critical));
        case 5:
          return a.countOf(Severity.danger).compareTo(b.countOf(Severity.danger));
        case 6:
          return a.countOf(Severity.warning).compareTo(b.countOf(Severity.warning));
        case 7:
          return a.highRiskCount.compareTo(b.highRiskCount);
        default:
          return a.avgExcess.compareTo(b.avgExcess);
      }
    }

    list.sort((a, b) => _ascending ? cmp(a, b) : cmp(b, a));
    return list;
  }

  Color _scoreColor(double score) {
    if (score >= 80) return Colors.green.shade700;
    if (score >= 60) return Colors.amber.shade800;
    return Colors.red;
  }

  String _tier(double score) {
    if (score >= 80) return 'Safe';
    if (score >= 60) return 'Caution';
    return 'High risk';
  }

  // --------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return Center(child: Text('Could not load the report data:\n$_error'));
    }

    final rows = _visible;
    BusReport? selected;
    for (final r in rows) {
      if (r.busId == _selectedBusId) selected = r;
    }
    selected ??= rows.isEmpty ? null : rows.first;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _buildControls(),
        const SizedBox(height: 8),
        Text(
          'Reports describe buses and operators, not individual drivers. '
          'Based on speeding events recorded by passengers\' phones.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        if (_maybeTruncated)
          const Padding(
            padding: EdgeInsets.only(top: 4),
            child: Text(
              'More than 1000 events in this period: the newest 1000 are used.',
            ),
          ),
        const SizedBox(height: 12),
        if (rows.isEmpty)
          const Padding(
            padding: EdgeInsets.all(24),
            child: Center(child: Text('No buses to report on for this period.')),
          )
        else ...[
          _buildOverview(rows, selected!),
          const SizedBox(height: 16),
          _buildDetail(selected),
        ],
      ],
    );
  }

  Widget _buildControls() {
    final operators = <String, String>{};
    for (final b in _buses.values) {
      if (b.operatorId.isNotEmpty) operators[b.operatorId] = b.operatorName;
    }
    return Wrap(
      spacing: 12,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text('Coaching Reports',
            style: Theme.of(context).textTheme.titleLarge),
        DropdownButton<int>(
          value: _days,
          items: const [
            DropdownMenuItem(value: 7, child: Text('Last 7 days')),
            DropdownMenuItem(value: 30, child: Text('Last 30 days')),
            DropdownMenuItem(value: 90, child: Text('Last 90 days')),
          ],
          onChanged: (d) {
            if (d == null) return;
            _days = d;
            _load();
          },
        ),
        if (widget.user.isAdmin)
          DropdownButton<String?>(
            value: operators.containsKey(_operatorId) ? _operatorId : null,
            items: [
              const DropdownMenuItem<String?>(
                value: null,
                child: Text('All operators'),
              ),
              for (final e in operators.entries)
                DropdownMenuItem<String?>(
                  value: e.key,
                  child: Text(e.value.isEmpty ? e.key : e.value),
                ),
            ],
            onChanged: (v) => setState(() {
              _operatorId = v;
              _selectedBusId = null;
            }),
          ),
        IconButton(
          tooltip: 'Reload from database',
          icon: const Icon(Icons.refresh),
          onPressed: _load,
        ),
      ],
    );
  }

  Widget _buildOverview(List<BusReport> rows, BusReport selected) {
    DataColumn col(String label, int i, {bool numeric = false}) => DataColumn(
          label: Text(label),
          numeric: numeric,
          onSort: (c, asc) => setState(() {
            _sortColumn = c;
            _ascending = asc;
          }),
        );

    return Card(
      child: SizedBox(
        height: 300,
        child: SingleChildScrollView(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: DataTable(
              showCheckboxColumn: false,
              sortColumnIndex: _sortColumn,
              sortAscending: _ascending,
              columns: [
                col('Bus', 0),
                col('Operator', 1),
                col('Score', 2, numeric: true),
                col('Events', 3, numeric: true),
                col('Critical', 4, numeric: true),
                col('Danger', 5, numeric: true),
                col('Warning', 6, numeric: true),
                col('High-risk', 7, numeric: true),
                col('Avg excess', 8, numeric: true),
              ],
              rows: [
                for (final r in rows)
                  DataRow(
                    selected: r.busId == selected.busId,
                    onSelectChanged: (_) =>
                        setState(() => _selectedBusId = r.busId),
                    cells: [
                      DataCell(Text(r.plate)),
                      DataCell(Text(r.operatorName)),
                      DataCell(
                        r.rating == null
                            ? const Text('N/A')
                            : Text(
                                '${r.rating!.score.round()}'
                                '${r.rating!.isProvisional ? '*' : ''}',
                                style: TextStyle(
                                  color: _scoreColor(r.rating!.score),
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                      ),
                      DataCell(Text('${r.total}')),
                      DataCell(Text('${r.countOf(Severity.critical)}')),
                      DataCell(Text('${r.countOf(Severity.danger)}')),
                      DataCell(Text('${r.countOf(Severity.warning)}')),
                      DataCell(Text('${r.highRiskCount}')),
                      DataCell(Text(r.total == 0
                          ? '-'
                          : '+${r.avgExcess.round()} km/h')),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildDetail(BusReport r) {
    final rating = r.rating;
    final theme = Theme.of(context);
    final bus = r.bus;

    Widget metric(String label, String value) => SizedBox(
          width: 150,
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(value, style: theme.textTheme.headlineSmall),
                  Text(label, style: theme.textTheme.bodySmall),
                ],
              ),
            ),
          ),
        );

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(r.plate, style: theme.textTheme.headlineSmall),
                ),
                if (rating != null)
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    decoration: BoxDecoration(
                      color: _scoreColor(rating.score),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Text(
                      '${rating.score.round()} · ${_tier(rating.score)}'
                      '${rating.isProvisional ? ' (provisional)' : ''}',
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
              ],
            ),
            if ((bus?.operatorName ?? '').isNotEmpty) Text(bus!.operatorName),
            if ((bus?.route ?? '').isNotEmpty) Text(bus!.route),
            Text(
              'Last $_days days · generated ${_stamp(_generatedAt)}',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                metric('Speeding events', '${r.total}'),
                metric('In high-risk zones', '${r.highRiskCount}'),
                metric('Average excess',
                    r.total == 0 ? '-' : '+${r.avgExcess.round()} km/h'),
                metric('Worst excess',
                    r.total == 0 ? '-' : '+${r.maxExcess.round()} km/h'),
                metric('Top speed',
                    r.total == 0 ? '-' : '${r.maxSpeed.round()} km/h'),
                metric('Time over limit', _duration(r.totalDurationSec)),
              ],
            ),
            if (r.total > 0) ...[
              const SizedBox(height: 12),
              Text('Severity', style: theme.textTheme.titleSmall),
              const SizedBox(height: 6),
              _SeverityBar(report: r),
            ],
            if (rating != null && rating.penalties.isNotEmpty) ...[
              const SizedBox(height: 16),
              Text('What costs the most points',
                  style: theme.textTheme.titleSmall),
              const SizedBox(height: 6),
              _PenaltyBars(penalties: rating.penalties),
            ],
            if (rating != null && rating.trend.length >= 2) ...[
              const SizedBox(height: 16),
              Text('Safety score trend', style: theme.textTheme.titleSmall),
              const SizedBox(height: 6),
              SizedBox(
                height: 120,
                child: CustomPaint(
                  painter: _TrendPainter(
                    points: rating.trend,
                    color: theme.colorScheme.primary,
                    gridColor: Colors.grey.shade300,
                  ),
                  size: Size.infinite,
                ),
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(_stamp(rating.trend.first.date).substring(0, 10),
                      style: theme.textTheme.bodySmall),
                  Text('score 0-100', style: theme.textTheme.bodySmall),
                  Text(_stamp(rating.trend.last.date).substring(0, 10),
                      style: theme.textTheme.bodySmall),
                ],
              ),
            ],
            if (r.total > 0) ...[
              const SizedBox(height: 16),
              Text('When it happens (hour of day)',
                  style: theme.textTheme.titleSmall),
              const SizedBox(height: 6),
              _HourBars(counts: r.byHour),
              if (r.topRoads.isNotEmpty) ...[
                const SizedBox(height: 16),
                Text('Where it happens most', style: theme.textTheme.titleSmall),
                const SizedBox(height: 6),
                for (final e in r.topRoads) Text('${e.key}: ${e.value} events'),
              ],
            ],
            const SizedBox(height: 16),
            Text('Recommendations', style: theme.textTheme.titleSmall),
            const SizedBox(height: 6),
            for (final line in r.recommendations(_days))
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('•  '),
                    Expanded(child: Text(line)),
                  ],
                ),
              ),
            if (rating == null)
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: Text('This bus has no safety score yet.'),
              ),
            const SizedBox(height: 8),
            Text(
              '* provisional: fewer than ${Rating.minTripsForRating} rated trips.',
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}

// -------------------------------------------------------------- helpers

String _two(int n) => n.toString().padLeft(2, '0');
String _stamp(DateTime t) =>
    '${t.year}-${_two(t.month)}-${_two(t.day)} ${_two(t.hour)}:${_two(t.minute)}';

String _duration(int sec) {
  if (sec <= 0) return '0 s';
  if (sec < 120) return '$sec s';
  return '${(sec / 60).round()} min';
}

class _SeverityBar extends StatelessWidget {
  const _SeverityBar({required this.report});
  final BusReport report;

  @override
  Widget build(BuildContext context) {
    final parts = <Widget>[];
    for (final s in Severity.values) {
      final n = report.countOf(s);
      if (n == 0) continue;
      parts.add(Expanded(
        flex: n,
        child: Container(
          height: 22,
          alignment: Alignment.center,
          color: severityColor(s),
          child: Text(
            '${s.name} $n',
            style: const TextStyle(color: Colors.white, fontSize: 11),
          ),
        ),
      ));
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: Row(children: parts),
    );
  }
}

class _PenaltyBars extends StatelessWidget {
  const _PenaltyBars({required this.penalties});
  final Map<String, double> penalties;

  static const _labels = {
    PenaltyKey.frequency: 'Speeding frequency',
    PenaltyKey.duration: 'Time over the limit',
    PenaltyKey.magnitude: 'How far over the limit',
    PenaltyKey.harshEvents: 'Harsh braking / acceleration',
    PenaltyKey.highRiskZone: 'Speeding in high-risk zones',
  };

  double _cap(String key) {
    const c = RatingConfig.standard;
    switch (key) {
      case PenaltyKey.frequency:
        return c.frequencyCap;
      case PenaltyKey.duration:
        return c.durationCap;
      case PenaltyKey.magnitude:
        return c.magnitudeCap;
      case PenaltyKey.harshEvents:
        return c.harshCap;
      case PenaltyKey.highRiskZone:
        return c.highRiskCap;
      default:
        return 25;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        for (final key in PenaltyKey.all)
          if (penalties.containsKey(key))
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                children: [
                  SizedBox(width: 210, child: Text(_labels[key] ?? key)),
                  Expanded(
                    child: LinearProgressIndicator(
                      value: (_cap(key) <= 0
                              ? 0.0
                              : penalties[key]! / _cap(key))
                          .clamp(0.0, 1.0),
                      minHeight: 10,
                    ),
                  ),
                  SizedBox(
                    width: 90,
                    child: Text(
                      '  -${penalties[key]!.toStringAsFixed(1)} pts',
                    ),
                  ),
                ],
              ),
            ),
      ],
    );
  }
}

class _HourBars extends StatelessWidget {
  const _HourBars({required this.counts});
  final List<int> counts;

  @override
  Widget build(BuildContext context) {
    final maxCount = counts.fold<int>(0, (a, b) => b > a ? b : a);
    return Column(
      children: [
        SizedBox(
          height: 80,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (var h = 0; h < 24; h++)
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 1),
                    child: Tooltip(
                      message: '${_two(h)}:00  ${counts[h]} event(s)',
                      child: Container(
                        height: maxCount == 0 ? 1 : 1 + 79 * counts[h] / maxCount,
                        color: (h >= 22 || h < 5)
                            ? Colors.indigo.shade300
                            : Colors.teal.shade300,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 2),
        const Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('00', style: TextStyle(fontSize: 10)),
            Text('06', style: TextStyle(fontSize: 10)),
            Text('12', style: TextStyle(fontSize: 10)),
            Text('18', style: TextStyle(fontSize: 10)),
            Text('23', style: TextStyle(fontSize: 10)),
          ],
        ),
      ],
    );
  }
}

class _TrendPainter extends CustomPainter {
  _TrendPainter({
    required this.points,
    required this.color,
    required this.gridColor,
  });

  final List<RatingPoint> points;
  final Color color;
  final Color gridColor;

  @override
  void paint(Canvas canvas, Size size) {
    final grid = Paint()
      ..color = gridColor
      ..strokeWidth = 1;
    for (final v in [0.0, 50.0, 100.0]) {
      final y = size.height - v / 100 * size.height;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
    }
    if (points.length < 2) return;

    final line = Paint()
      ..color = color
      ..strokeWidth = 2.5
      ..style = PaintingStyle.stroke;
    final dot = Paint()..color = color;

    final path = Path();
    for (var i = 0; i < points.length; i++) {
      final x = size.width * i / (points.length - 1);
      final y = size.height - points[i].score.clamp(0, 100) / 100 * size.height;
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
      canvas.drawCircle(Offset(x, y), 3.5, dot);
    }
    canvas.drawPath(path, line);
  }

  @override
  bool shouldRepaint(covariant _TrendPainter old) =>
      old.points != points || old.color != color;
}
