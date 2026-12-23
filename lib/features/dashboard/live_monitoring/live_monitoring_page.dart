import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/models/models.dart';
import '../../../core/services/firestore_service.dart';
import '../dashboard_service.dart';
import '../widgets/speed_limit_sign.dart';
import 'live_demo_simulator.dart';

/// Live Bus Monitoring (proposal 5.1): live positions on an OpenStreetMap
/// map, colour-coded by severity, plus a recent-alerts panel.
///
/// Data sources:
///  1. Active trips (passenger phones, via Speed Alert)  -> big coloured markers
///  2. Open-data buses (GTFS-RT sync on the bus document) -> small grey markers
class LiveMonitoringPage extends StatefulWidget {
  const LiveMonitoringPage({super.key, required this.user});
  final AppUser user;

  @override
  State<LiveMonitoringPage> createState() => _LiveMonitoringPageState();
}

class _LiveMonitoringPageState extends State<LiveMonitoringPage> {
  final _db = FirestoreService();
  final _service = DashboardService();
  final _map = MapController();
  final _sim = LiveDemoSimulator();

  late final Stream<List<Trip>> _tripsStream = _db.streamActiveTrips();
  late final Stream<List<Violation>> _violationsStream =
      _db.streamRecentViolations(limit: 50);
  late final Stream<List<OpenDataBus>> _openStream =
      _service.streamOpenDataBuses();

  /// Bus documents we have looked up (plate, operator, route).
  final Map<String, Bus> _buses = {};
  final Set<String> _requested = {};

  bool _showOpenData = true;
  String? _selectedBusId;

  @override
  void dispose() {
    _sim.stop();
    super.dispose();
  }

  // ------------------------------------------------------------- helpers

  void _ensureBuses(Iterable<String> ids) {
    for (final id in ids) {
      if (id.isEmpty || !_requested.add(id)) continue;
      _db.getBusById(id).then((bus) {
        if (bus != null && mounted) setState(() => _buses[id] = bus);
      });
    }
  }

  /// Admins see everything; operators only see their own company's buses.
  bool _canSeeOperator(String operatorId) =>
      widget.user.isAdmin || operatorId == widget.user.operatorId;

  bool _canSeeBus(String busId) {
    if (widget.user.isAdmin) return true;
    final bus = _buses[busId];
    return bus != null && _canSeeOperator(bus.operatorId);
  }

  Color _severityColor(Severity? s) {
    if (s == null) return Colors.green;
    switch (s) {
      case Severity.warning:
        return Colors.amber.shade700;
      case Severity.danger:
        return Colors.orange.shade800;
      case Severity.critical:
        return Colors.red;
    }
  }

  /// Severity of the newest violation of this trip in the last 2 minutes
  /// (null = driving normally).
  Severity? _currentSeverity(Trip trip, List<Violation> violations) {
    final cutoff = DateTime.now().subtract(const Duration(minutes: 2));
    for (final v in violations) {
      if (v.tripId == trip.id && v.timestamp.isAfter(cutoff)) return v.severity;
    }
    return null;
  }

  String _ago(DateTime t) {
    final d = DateTime.now().difference(t);
    if (d.inMinutes < 1) return 'just now';
    if (d.inHours < 1) return '${d.inMinutes} min ago';
    if (d.inDays < 1) return '${d.inHours} h ago';
    return '${d.inDays} d ago';
  }

  void _centerOn(List<LatLng> points) {
    if (points.isEmpty) return;
    final lat = points.map((p) => p.latitude).reduce((a, b) => a + b) /
        points.length;
    final lng = points.map((p) => p.longitude).reduce((a, b) => a + b) /
        points.length;
    _map.move(LatLng(lat, lng), points.length == 1 ? 13 : 10);
  }

  Future<void> _toggleDemo() async {
    try {
      if (_sim.running) {
        await _sim.stop();
      } else {
        await _sim.start(busId: 'demo_bus_03');
      }
      if (mounted) setState(() {});
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Demo failed: $e')));
    }
  }

  // --------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<Trip>>(
      stream: _tripsStream,
      builder: (context, tripSnap) {
        return StreamBuilder<List<Violation>>(
          stream: _violationsStream,
          builder: (context, violationSnap) {
            return StreamBuilder<List<OpenDataBus>>(
              stream: _openStream,
              builder: (context, openSnap) {
                final error =
                    tripSnap.error ?? violationSnap.error ?? openSnap.error;
                if (error != null) {
                  return Center(child: Text('Could not load live data:\n$error'));
                }
                return _buildContent(
                  trips: tripSnap.data ?? const [],
                  violations: violationSnap.data ?? const [],
                  openBuses: openSnap.data ?? const [],
                );
              },
            );
          },
        );
      },
    );
  }

  Widget _buildContent({
    required List<Trip> trips,
    required List<Violation> violations,
    required List<OpenDataBus> openBuses,
  }) {
    final now = DateTime.now();

    // Active trips that started recently and have a position. (A trip left
    // "active" for hours is treated as abandoned.)
    final liveTrips = trips
        .where((t) =>
            t.lastLocation != null &&
            now.difference(t.startTime) < const Duration(hours: 6))
        .toList();

    _ensureBuses([
      ...liveTrips.map((t) => t.busId),
      ...violations.map((v) => v.busId),
    ]);

    final visibleTrips = liveTrips.where((t) => _canSeeBus(t.busId)).toList();
    final visibleOpen = _showOpenData
        ? openBuses.where((b) => _canSeeOperator(b.operatorId)).toList()
        : <OpenDataBus>[];
    final alerts = violations
        .where((v) => _canSeeBus(v.busId))
        .take(20)
        .toList();

    final markers = <Marker>[
      for (final b in visibleOpen) _openMarker(b),
      for (final t in visibleTrips)
        _tripMarker(t, _currentSeverity(t, violations)),
    ];

    final mapArea = _buildMapArea(
      markers: markers,
      tripPoints: [
        for (final t in visibleTrips)
          LatLng(t.lastLocation!.latitude, t.lastLocation!.longitude),
      ],
      tripCount: visibleTrips.length,
      openCount: visibleOpen.length,
    );

    final sidePanel = _buildSidePanel(
      alerts: alerts,
      trips: visibleTrips,
      openBuses: openBuses,
    );

    return LayoutBuilder(
      builder: (context, c) {
        if (c.maxWidth >= 900) {
          return Row(
            children: [
              Expanded(flex: 3, child: mapArea),
              const VerticalDivider(width: 1),
              SizedBox(width: 380, child: sidePanel),
            ],
          );
        }
        return Column(
          children: [
            SizedBox(height: 340, child: mapArea),
            const Divider(height: 1),
            Expanded(child: sidePanel),
          ],
        );
      },
    );
  }

  // ----------------------------------------------------------------- map

  Widget _buildMapArea({
    required List<Marker> markers,
    required List<LatLng> tripPoints,
    required int tripCount,
    required int openCount,
  }) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 4,
            children: [
              Text('$tripCount live trip(s)'),
              Row(mainAxisSize: MainAxisSize.min, children: [
                Switch(
                  value: _showOpenData,
                  onChanged: (v) => setState(() => _showOpenData = v),
                ),
                Text('Open-data buses ($openCount)'),
              ]),
              TextButton.icon(
                onPressed: () => _centerOn(tripPoints),
                icon: const Icon(Icons.my_location, size: 18),
                label: const Text('Center on live buses'),
              ),
              if (kDebugMode)
                OutlinedButton.icon(
                  onPressed: _toggleDemo,
                  icon: Icon(_sim.running ? Icons.stop : Icons.play_arrow),
                  label: Text(_sim.running ? 'Stop demo bus' : 'Start demo bus'),
                ),
            ],
          ),
        ),
        const _Legend(),
        Expanded(
          child: Stack(
            children: [
              FlutterMap(
                mapController: _map,
                options: const MapOptions(
                  initialCenter: LatLng(4.2105, 101.9758),
                  initialZoom: 6,
                ),
                children: [
                  TileLayer(
                    urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                    userAgentPackageName: 'bussejiwa',
                  ),
                  MarkerLayer(markers: markers),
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
    );
  }

  Marker _tripMarker(Trip t, Severity? severity) {
    return Marker(
      point: LatLng(t.lastLocation!.latitude, t.lastLocation!.longitude),
      width: 44,
      height: 44,
      child: GestureDetector(
        onTap: () => setState(() => _selectedBusId = t.busId),
        child: Container(
          decoration: BoxDecoration(
            color: _severityColor(severity),
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white, width: 2),
          ),
          child: const Icon(Icons.directions_bus, color: Colors.white, size: 22),
        ),
      ),
    );
  }

  Marker _openMarker(OpenDataBus b) {
    return Marker(
      point: LatLng(b.lat, b.lng),
      width: 22,
      height: 22,
      child: GestureDetector(
        onTap: () => setState(() => _selectedBusId = b.id),
        child: Container(
          decoration: BoxDecoration(
            color: Colors.blueGrey,
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white, width: 1.5),
          ),
          child: const Icon(Icons.directions_bus, color: Colors.white, size: 12),
        ),
      ),
    );
  }

  // ---------------------------------------------------------- side panel

  Widget _buildSidePanel({
    required List<Violation> alerts,
    required List<Trip> trips,
    required List<OpenDataBus> openBuses,
  }) {
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        if (_selectedBusId != null)
          _buildSelectedCard(_selectedBusId!, trips, openBuses),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Text('Recent alerts',
              style: Theme.of(context).textTheme.titleMedium),
        ),
        if (alerts.isEmpty) const Text('No alerts yet.'),
        for (final v in alerts)
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: CircleAvatar(
              radius: 8,
              backgroundColor: _severityColor(v.severity),
            ),
            title: Text(
              '${_buses[v.busId]?.plateNumber ?? v.busId} · '
              '${v.speedKmh.round()} km/h',
            ),
            subtitle: Text(
              '${v.severity.name[0].toUpperCase()}${v.severity.name.substring(1)} · '
              '${v.roadName ?? 'Unknown road'} · ${_ago(v.timestamp)}',
            ),
            trailing: SpeedLimitSign(limit: v.limitKmh.round(), size: 32),
            onTap: () => _map.move(
              LatLng(v.location.latitude, v.location.longitude),
              13,
            ),
          ),
      ],
    );
  }

  Widget _buildSelectedCard(
    String busId,
    List<Trip> trips,
    List<OpenDataBus> openBuses,
  ) {
    Trip? trip;
    for (final t in trips) {
      if (t.busId == busId) trip = t;
    }
    OpenDataBus? open;
    for (final b in openBuses) {
      if (b.id == busId) open = b;
    }
    final bus = _buses[busId];

    final plate = bus?.plateNumber ?? open?.plate ?? busId;
    final operatorName = bus?.operatorName ?? open?.operatorName ?? '';
    final route = bus?.route ?? open?.route ?? '';
    final speed = trip?.lastSpeedKmh ?? open?.speedKmh;
    final source = trip != null
        ? 'Live passenger trip'
        : (open != null ? 'Open data (GTFS)' : 'Not live');

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(plate,
                      style: Theme.of(context).textTheme.titleLarge),
                ),
                IconButton(
                  icon: const Icon(Icons.close),
                  onPressed: () => setState(() => _selectedBusId = null),
                ),
              ],
            ),
            if (operatorName.isNotEmpty) Text(operatorName),
            if (route.isNotEmpty) Text(route),
            const SizedBox(height: 6),
            Text('Speed: ${speed == null ? 'N/A' : '${speed.round()} km/h'}'),
            Text('Source: $source'),
            if (trip == null && open?.lastSeenAt != null)
              Text('Last seen: ${_ago(open!.lastSeenAt!)}'),
            const SizedBox(height: 6),
            FutureBuilder<Rating?>(
              future: _db.getRating(busId),
              builder: (_, s) {
                if (s.connectionState != ConnectionState.done) {
                  return const Text('Safety score: …');
                }
                final r = s.data;
                if (r == null) return const Text('Safety score: not rated yet');
                return Text(
                  'Safety score: ${r.score.toStringAsFixed(1)}'
                  '${r.isProvisional ? ' (provisional)' : ''}',
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _Legend extends StatelessWidget {
  const _Legend();

  Widget _dot(Color c, String label) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          CircleAvatar(radius: 6, backgroundColor: c),
          const SizedBox(width: 4),
          Text(label, style: const TextStyle(fontSize: 12)),
        ],
      );

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Wrap(
        spacing: 14,
        runSpacing: 4,
        children: [
          _dot(Colors.green, 'Normal'),
          _dot(Colors.amber.shade700, 'Warning'),
          _dot(Colors.orange.shade800, 'Danger'),
          _dot(Colors.red, 'Critical'),
          _dot(Colors.blueGrey, 'Open-data bus'),
        ],
      ),
    );
  }
}
