import 'package:material_ui/material_ui.dart';

import '../../../core/models/models.dart';
import '../../../core/services/firestore_service.dart';
import '../dashboard_service.dart';
import '../theme/dashboard_theme.dart';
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

      // only buses in use: rated by passenger trips, or with speeding events
      final ids = <String>{
        ...violations.map((v) => v.busId),
        ...ratings.entries
            .where((e) => e.value.tripsCounted > 0)
            .map((e) => e.key),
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
        // skip scores for buses that were deleted
        for (final id in ids.where(_buses.containsKey))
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
    return 'Speeds a lot';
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
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
      children: [
        _buildControls(),
        const SizedBox(height: 8),
        Text(
          'From speeding recorded by passengers\' phones.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        if (_maybeTruncated)
          const Padding(
            padding: EdgeInsets.only(top: 4),
            child: Text(
              'Showing the newest 1000 events.',
            ),
          ),
        const SizedBox(height: 12),
        if (rows.isEmpty)
          const Padding(
            padding: EdgeInsets.all(24),
            child: Center(
              child: Text('No bus used yet. A bus shows here after a passenger rides it.'),
            ),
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
          tooltip: 'Refresh',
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

    // table fills the card width, height fits the rows (max ~7 rows, then scroll)
    final height = (58.0 + rows.length * 52).clamp(110.0, 420.0);
    return Card(
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        height: height,
        child: LayoutBuilder(
          builder: (context, c) => SingleChildScrollView(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: ConstrainedBox(
              constraints: BoxConstraints(minWidth: c.maxWidth),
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
                    ],
                  ),
              ],
            ),
            ),
          ),
          ),
        ),
      ),
    );
  }

  Widget _buildDetail(BusReport r) {
    final rating = r.rating;
    final bus = r.bus;
    final sub = [
      if ((bus?.operatorName ?? '').isNotEmpty) bus!.operatorName,
      if ((bus?.route ?? '').isNotEmpty) bus!.route,
    ].join(' · ');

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
          lines: r.recommendations(_days),
          provisional: rating?.isProvisional ?? false,
        ),
      ],
    );

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // header
            Row(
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
                        style: const TextStyle(
                            color: DashColors.muted, fontSize: 13),
                      ),
                    ],
                  ),
                ),
                if (rating != null)
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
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
                          style: const TextStyle(
                              color: Colors.white, fontSize: 11),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 18),
            // 4 numbers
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
        ),
      ),
    );
  }
}

// -------------------------------------------------------------- helpers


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
    // Biggest penalty first. Bars are relative to the biggest one.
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

// ------------------------------------------------------------ small parts

Widget _title(String t) => Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Text(t,
          style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
    );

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