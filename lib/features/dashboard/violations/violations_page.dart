import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/models/models.dart';
import '../../../core/services/firestore_service.dart';
import '../dashboard_service.dart';
import '../theme/dashboard_theme.dart';
import '../widgets/filter_box.dart';
import '../widgets/severity_style.dart';
import '../widgets/speed_limit_sign.dart';

enum _Range { today, last7, last30, all, custom }

const _rangeLabels = {
  _Range.today: 'Today',
  _Range.last7: 'Last 7 days',
  _Range.last30: 'Last 30 days',
  _Range.all: 'All time',
  _Range.custom: 'Custom range...',
};

/// Violation Log Review (proposal 5.1): browse, filter and sort every
/// recorded speeding event, and open one to see where it happened.
///
/// Reads are kept low for the free plan: one query for the chosen date range
/// (newest 500, "Load more" adds 500), then filtering, sorting and paging are
/// done in the app, so no extra Firestore index is needed.
class ViolationsPage extends StatefulWidget {
  const ViolationsPage({super.key, required this.user});
  final AppUser user;

  @override
  State<ViolationsPage> createState() => _ViolationsPageState();
}

class _ViolationsPageState extends State<ViolationsPage> {
  static const _pageSize = 20;
  static const _batch = 500;

  final _service = DashboardService();
  final _db = FirestoreService();

  // data
  List<Violation> _all = [];
  final Map<String, Bus> _buses = {};
  final Set<String> _lookedUp = {};
  bool _loading = true;
  String? _error;
  int _limit = _batch;

  // filters
  _Range _range = _Range.last30;
  DateTimeRange? _custom;
  Severity? _severity; // null = all levels; picked by tapping a summary card
  String _search = '';
  String? _operatorId;

  // sorting and paging
  int _sortColumn = 0;
  bool _ascending = false;
  int _page = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  // ------------------------------------------------------------------ data

  DateTime? _from() {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    switch (_range) {
      case _Range.today:
        return today;
      case _Range.last7:
        return today.subtract(const Duration(days: 6));
      case _Range.last30:
        return today.subtract(const Duration(days: 29));
      case _Range.all:
        return null;
      case _Range.custom:
        return _custom?.start;
    }
  }

  DateTime? _to() {
    if (_range != _Range.custom || _custom == null) return null;
    final e = _custom!.end;
    return DateTime(e.year, e.month, e.day).add(const Duration(days: 1));
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final list = await _service.fetchViolations(
        from: _from(),
        to: _to(),
        limit: _limit,
      );
      final missing = list
          .map((v) => v.busId)
          .where((id) => id.isNotEmpty && !_lookedUp.contains(id))
          .toSet()
          .toList();
      _lookedUp.addAll(missing);
      final fetched = await Future.wait(missing.map(_db.getBusById));
      for (var i = 0; i < missing.length; i++) {
        final bus = fetched[i];
        if (bus != null) _buses[missing[i]] = bus;
      }
      if (!mounted) return;
      setState(() {
        _all = list;
        _page = 0;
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

  Future<void> _changeRange(_Range r) async {
    if (r == _Range.custom) {
      final now = DateTime.now();
      final picked = await showDateRangePicker(
        context: context,
        firstDate: DateTime(2026, 1, 1),
        lastDate: now.add(const Duration(days: 1)),
        initialDateRange: _custom,
      );
      if (picked == null) return;
      _custom = picked;
    }
    _range = r;
    _limit = _batch;
    await _load();
  }

  // --------------------------------------------------------------- filters

  String _plate(Violation v) => _buses[v.busId]?.plateNumber ?? v.busId;
  String _operatorName(Violation v) => _buses[v.busId]?.operatorName ?? '';

  /// every filter except the level, so the level cards can show their counts
  List<Violation> get _filteredAllLevels {
    final q = _search.trim().toLowerCase();
    final list = _all.where((v) {
      final bus = _buses[v.busId];
      if (!widget.user.isAdmin) {
        if (bus == null || bus.operatorId != widget.user.operatorId) {
          return false;
        }
      } else if (_operatorId != null && bus?.operatorId != _operatorId) {
        return false;
      }
      if (q.isNotEmpty) {
        final hit = _plate(v).toLowerCase().contains(q) ||
            v.busId.toLowerCase().contains(q) ||
            (v.roadName ?? '').toLowerCase().contains(q);
        if (!hit) return false;
      }
      return true;
    }).toList();

    int cmp(Violation a, Violation b) {
      switch (_sortColumn) {
        case 0:
          return a.timestamp.compareTo(b.timestamp);
        case 1:
          return _plate(a).compareTo(_plate(b));
        case 2:
          return _operatorName(a).compareTo(_operatorName(b));
        case 3:
          return (a.roadName ?? '').compareTo(b.roadName ?? '');
        case 4:
          return a.speedKmh.compareTo(b.speedKmh);
        case 5:
          return a.limitKmh.compareTo(b.limitKmh);
        case 6:
          return a.excessKmh.compareTo(b.excessKmh);
        case 7:
          return a.durationSec.compareTo(b.durationSec);
        default:
          return a.severity.index.compareTo(b.severity.index);
      }
    }

    list.sort((a, b) => _ascending ? cmp(a, b) : cmp(b, a));
    return list;
  }

  void _resetPage(VoidCallback change) => setState(() {
        change();
        _page = 0;
      });

  // ----------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildFilterBar(),
          const SizedBox(height: 14),
          Expanded(child: _buildBody()),
        ],
      ),
    );
  }

  Widget _buildFilterBar() {
    final operators = <String, String>{};
    for (final b in _buses.values) {
      if (b.operatorId.isNotEmpty) operators[b.operatorId] = b.operatorName;
    }

    return Wrap(
      spacing: 10,
      runSpacing: 10,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        SizedBox(
          width: 260,
          child: TextField(
            decoration: const InputDecoration(
              isDense: true,
              prefixIcon: Icon(Icons.search),
              hintText: 'Search plate or road',
            ),
            onChanged: (t) => _resetPage(() => _search = t),
          ),
        ),
        if (widget.user.isAdmin)
          FilterBox(
            icon: Icons.business_outlined,
            active: _operatorId != null,
            child: DropdownButton<String?>(
              value: operators.containsKey(_operatorId) ? _operatorId : null,
              hint: const Text('All operators'),
              underline: const SizedBox(),
              isDense: true,
              icon: const Icon(Icons.keyboard_arrow_down_rounded),
              style: filterTextStyle(context),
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
              onChanged: (v) => _resetPage(() => _operatorId = v),
            ),
          ),
        FilterBox(
          icon: Icons.calendar_today_outlined,
          active: _range != _Range.last30,
          child: DropdownButton<_Range>(
            value: _range,
            underline: const SizedBox(),
            isDense: true,
            icon: const Icon(Icons.keyboard_arrow_down_rounded),
            style: filterTextStyle(context),
            items: [
              for (final r in _Range.values)
                DropdownMenuItem(value: r, child: Text(_rangeLabels[r]!)),
            ],
            onChanged: (r) {
              if (r != null) _changeRange(r);
            },
          ),
        ),
        if (_range == _Range.custom && _custom != null)
          Text('${_day(_custom!.start)} to ${_day(_custom!.end)}'),
        IconButton(
          tooltip: 'Refresh',
          icon: const Icon(Icons.refresh),
          onPressed: _loading ? null : _load,
        ),
      ],
    );
  }

  // which sort key each column uses (keys match the sort switch above)
  static const _keys = [0, 1, 3, 4, 6, 7, 8];

  Widget _buildBody() {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return Center(child: Text('Could not load violations:\n$_error'));
    }

    final allLevels = _filteredAllLevels;
    final rows = _severity == null
        ? allLevels
        : allLevels.where((v) => v.severity == _severity).toList();
    final buses = rows.map((v) => v.busId).toSet().length;

    // tap a level card to show only that level; tap it again, or tap
    // "Speeding events", to show every level
    final summary = Wrap(
      spacing: 12,
      runSpacing: 10,
      children: [
        _Stat(value: '$buses', label: 'Buses Involved', color: DashColors.muted),
        _Stat(
          value: '${allLevels.length}',
          label: 'Speeding events',
          color: DashColors.green,
          selected: _severity == null,
          onTap: () => _resetPage(() => _severity = null),
        ),
        for (final sev in Severity.values.reversed)
          _Stat(
            value: '${allLevels.where((v) => v.severity == sev).length}',
            label: severityLabel(sev),
            color: severityColor(sev),
            selected: _severity == sev,
            onTap: () => _resetPage(
              () => _severity = _severity == sev ? null : sev,
            ),
          ),
      ],
    );

    if (rows.isEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          summary,
          const Expanded(
            child: Center(
              child: Text('No speeding events for these filters.',
                  style: TextStyle(color: DashColors.muted)),
            ),
          ),
        ],
      );
    }

    final pages = (rows.length / _pageSize).ceil();
    final page = _page.clamp(0, pages - 1);
    final start = page * _pageSize;
    final end = (start + _pageSize).clamp(0, rows.length);
    final visible = rows.sublist(start, end);
    final maybeMore = _all.length >= _limit;
    final sortIndex = _keys.indexOf(_sortColumn);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        summary,
        const SizedBox(height: 14),
        Expanded(
          child: Card(
            clipBehavior: Clip.antiAlias,
            child: LayoutBuilder(
              builder: (context, c) => SingleChildScrollView(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(minWidth: c.maxWidth),
                    child: DataTable(
                      showCheckboxColumn: false,
                      sortColumnIndex: sortIndex < 0 ? null : sortIndex,
                      sortAscending: _ascending,
                      dataRowMinHeight: 58,
                      dataRowMaxHeight: 62,
                      columns: [
                        _col('Time', 0),
                        _col('Bus', 1),
                        _col('Road', 2),
                        _col('Speed', 3),
                        _col('Over by', 4),
                        _col('Duration', 5),
                        _col('Level', 6),
                      ],
                      rows: [
                        for (final v in visible)
                          DataRow(
                            onSelectChanged: (_) => _showDetail(v),
                            cells: [
                              DataCell(Text(_short(v.timestamp))),
                              DataCell(Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(_plate(v),
                                      style: const TextStyle(
                                          fontWeight: FontWeight.w700)),
                                  Text(_operatorName(v),
                                      style: const TextStyle(
                                          fontSize: 12,
                                          color: DashColors.muted)),
                                ],
                              )),
                              DataCell(Text(v.roadName ?? 'Unknown road')),
                              DataCell(Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text('${v.speedKmh.round()} km/h',
                                      style: const TextStyle(
                                          fontWeight: FontWeight.w600)),
                                  const SizedBox(width: 8),
                                  SpeedLimitSign(
                                      limit: v.limitKmh.round(), size: 28),
                                ],
                              )),
                              DataCell(Text('+${v.excessKmh.round()} km/h',
                                  style: TextStyle(
                                      color: severityColor(v.severity),
                                      fontWeight: FontWeight.w700))),
                              DataCell(Text('${v.durationSec} s')),
                              DataCell(SeverityChip(v.severity)),
                            ],
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Text(
              '${start + 1}-$end of ${rows.length}',
              style: const TextStyle(color: DashColors.muted, fontSize: 12.5),
            ),
            if (maybeMore)
              TextButton(
                onPressed: () {
                  _limit += _batch;
                  _load();
                },
                child: const Text('Load more'),
              ),
            const Spacer(),
            IconButton(
              tooltip: 'Previous',
              icon: const Icon(Icons.chevron_left),
              onPressed: page > 0 ? () => setState(() => _page = page - 1) : null,
            ),
            Text('${page + 1} / $pages'),
            IconButton(
              tooltip: 'Next',
              icon: const Icon(Icons.chevron_right),
              onPressed:
                  page < pages - 1 ? () => setState(() => _page = page + 1) : null,
            ),
          ],
        ),
      ],
    );
  }

  DataColumn _col(String label, int index) {
    return DataColumn(
      label: Text(
        label,
        style: const TextStyle(
          fontWeight: FontWeight.w700,
          color: DashColors.ink,
        ),
      ),
      onSort: (i, asc) => setState(() {
        _sortColumn = _keys[i];
        _ascending = asc;
        _page = 0;
      }),
    );
  }

  // ---------------------------------------------------------------- detail

  void _showDetail(Violation v) {
    showDialog<void>(
      context: context,
      builder: (_) => _ViolationDialog(
        violation: v,
        bus: _buses[v.busId],
      ),
    );
  }
}

// ----------------------------------------------------------------- helpers

String _two(int n) => n.toString().padLeft(2, '0');
String _day(DateTime t) => '${t.year}-${_two(t.month)}-${_two(t.day)}';
const _months = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

/// e.g. "24 Dec · 08:10"
String _short(DateTime t) =>
    '${t.day} ${_months[t.month - 1]} · ${_two(t.hour)}:${_two(t.minute)}';

String _time(DateTime t) =>
    '${_day(t)} ${_two(t.hour)}:${_two(t.minute)}:${_two(t.second)}';

class _ViolationDialog extends StatelessWidget {
  const _ViolationDialog({required this.violation, required this.bus});
  final Violation violation;
  final Bus? bus;

  @override
  Widget build(BuildContext context) {
    final v = violation;
    final hasLocation = v.location.latitude != 0 || v.location.longitude != 0;
    final point = LatLng(v.location.latitude, v.location.longitude);

    Widget row(String k, String value) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 120,
                child: Text(k, style: const TextStyle(fontWeight: FontWeight.w600)),
              ),
              Expanded(child: Text(value)),
            ],
          ),
        );

    return AlertDialog(
      title: Row(
        children: [
          Expanded(child: Text(bus?.plateNumber ?? v.busId)),
          SeverityChip(v.severity),
        ],
      ),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              row('Time', _time(v.timestamp)),
              if ((bus?.operatorName ?? '').isNotEmpty)
                row('Operator', bus!.operatorName),
              if ((bus?.route ?? '').isNotEmpty) row('Route', bus!.route),
              row('Road', v.roadName ?? 'Unknown road'),
              row('Speed', '${v.speedKmh.toStringAsFixed(1)} km/h'),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(
                  children: [
                    const SizedBox(
                      width: 120,
                      child: Text('Limit',
                          style: TextStyle(fontWeight: FontWeight.w600)),
                    ),
                    SpeedLimitSign(limit: v.limitKmh.round(), size: 42),
                  ],
                ),
              ),
              row(
                'Excess',
                '+${v.excessKmh.toStringAsFixed(1)} km/h '
                    '(${v.excessPercent.toStringAsFixed(0)}%)',
              ),
              row('Duration', '${v.durationSec} s'),
              row('Trip ID', v.tripId),
              row(
                'Location',
                hasLocation
                    ? '${v.location.latitude.toStringAsFixed(5)}, '
                        '${v.location.longitude.toStringAsFixed(5)}'
                    : 'Not recorded',
              ),
              const SizedBox(height: 12),
              if (hasLocation)
                SizedBox(
                  height: 220,
                  child: Stack(
                    children: [
                      FlutterMap(
                        options: MapOptions(initialCenter: point, initialZoom: 15),
                        children: [
                          TileLayer(
                            urlTemplate:
                                'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                            userAgentPackageName: 'bussejiwa',
                          ),
                          MarkerLayer(
                            markers: [
                              Marker(
                                point: point,
                                width: 40,
                                height: 40,
                                child: Icon(
                                  Icons.location_on,
                                  size: 40,
                                  color: severityColor(v.severity),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                      const Positioned(
                        right: 4,
                        bottom: 4,
                        child: DecoratedBox(
                          decoration: BoxDecoration(color: Color(0xCCFFFFFF)),
                          child: Padding(
                            padding: EdgeInsets.all(2),
                            child: Text('© OpenStreetMap contributors',
                                style: TextStyle(fontSize: 10)),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }
}

/// small summary box at the top. With [onTap] it works as a filter, and
/// [selected] draws an outline in its colour.
class _Stat extends StatelessWidget {
  const _Stat({
    required this.value,
    required this.label,
    required this.color,
    this.selected = false,
    this.onTap,
  });
  final String value;
  final String label;
  final Color color;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final box = AnimatedContainer(
      duration: const Duration(milliseconds: 150),
      width: 150,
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
              style: const TextStyle(fontSize: 12, color: DashColors.muted)),
        ],
      ),
    );
    if (onTap == null) return box;
    return Tooltip(
      message: selected ? 'Showing $label' : 'Show $label',
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: box,
        ),
      ),
    );
  }
}
