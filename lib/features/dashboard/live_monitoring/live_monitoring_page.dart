import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart' show GeoPoint;
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/models/models.dart';
import '../../../core/services/firestore_service.dart';
import '../../../core/utils/live_trips.dart';
import '../../rating/rating_service.dart';
import '../../test_data/demo_route.dart' as routes;
import '../../test_data/east_west_highway.dart';
import '../../test_data/gps_trace_simulator.dart';
import '../dashboard_service.dart';
import '../theme/dashboard_theme.dart';
import '../widgets/speed_limit_sign.dart';
import 'demo_route.dart';
import 'live_demo_simulator.dart';

/// Live Bus Monitoring (proposal 5.1).
///
/// Speed comes from the passenger's phone, so a bus only shows on the map
/// while a passenger on it has Live Speed on. Right side: every bus with
/// Live / Not live (fleet status) and the latest speeding alerts.
class LiveMonitoringPage extends StatefulWidget {
  const LiveMonitoringPage({super.key, required this.user});
  final AppUser user;

  @override
  State<LiveMonitoringPage> createState() => _LiveMonitoringPageState();
}

class _LiveMonitoringPageState extends State<LiveMonitoringPage> {
  final _db = FirestoreService();
  final _map = MapController();
  // one simulator per demo bus, all run at the same time
  final _sims = <LiveDemoSimulator>[];
  bool get _demoRunning => _sims.any((s) => s.running);

  late final Stream<List<Trip>> _tripsStream = _db.streamActiveTrips();
  late final Stream<List<Violation>> _violationsStream =
      _db.streamRecentViolations(limit: 50);
  late final Stream<List<Bus>> _busesStream =
      DashboardService().streamAllBuses();
  late final Stream<List<Rating>> _ratingsStream =
      RatingService().streamAllRatings();

  Timer? _tick;
  String? _selectedBusId;

  // Malaysia box (same as LiveTrips.inMalaysia), map can't leave it
  static final _malaysia = LatLngBounds(
    const LatLng(0.8, 99.5),
    const LatLng(7.6, 119.5),
  );

  // made once, so the map doesn't see an "option change" every rebuild
  late final MapOptions _mapOptions = MapOptions(
    initialCenter: const LatLng(4.2, 109.5), // middle of Malaysia
    initialZoom: 5.5,
    minZoom: 5,
    maxZoom: 18,
    // can't drag the view out of Malaysia
    cameraConstraint: CameraConstraint.containCenter(bounds: _malaysia),
    interactionOptions: const InteractionOptions(
      flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
    ),
  );

  @override
  void initState() {
    super.initState();
    // re-check every 20 s so a phone that stopped sending drops off the map
    _tick = Timer.periodic(const Duration(seconds: 20), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    for (final s in _sims) {
      s.stop();
    }
    super.dispose();
  }

  // ------------------------------------------------------------- helpers

  bool _canSee(Bus? bus) {
    if (widget.user.isAdmin) return true;
    return bus != null && bus.operatorId == widget.user.operatorId;
  }

  /// Newest violation of this trip in the last 2 minutes (null = normal).
  Severity? _currentSeverity(Trip trip, List<Violation> violations) {
    final cutoff = DateTime.now().subtract(const Duration(minutes: 2));
    for (final v in violations) {
      if (v.tripId == trip.id && v.timestamp.isAfter(cutoff)) return v.severity;
    }
    return null;
  }

  void _focus(GeoPoint? p, String busId) {
    setState(() => _selectedBusId = busId);
    if (p != null && LiveTrips.inMalaysia(p)) {
      _map.move(LatLng(p.latitude, p.longitude), 13);
    }
  }

  /// Zoom back so the whole of Malaysia fits on screen.
  void _centerMalaysia() {
    _map.fitCamera(
      CameraFit.bounds(bounds: _malaysia, padding: const EdgeInsets.all(24)),
    );
  }

  Future<void> _toggleDemo() async {
    try {
      if (_demoRunning) {
        for (final s in _sims) {
          await s.stop();
        }
        _sims.clear();
        _centerMalaysia();
      } else {
        // the 3 demo buses on real Malaysian roads, different driving styles
        final plan = <(String, SimRoute, DriverProfile, double)>[
          // WXY 1234 express, speeds on the East-West Highway (makes alerts)
          ('demo_bus_01', demoRoadRoute, DriverProfile.reckless, 15),
          // PKV 2101 Rapid Penang, Komtar -> Sg Nibong
          ('demo_bus_04', routes.penangSentralToSgNibongRoute,
              DriverProfile.moderate, 3),
          // PKV 2102 Rapid Penang, the other way, drives safely
          ('demo_bus_05',
              routes.penangSentralToSgNibongRoute
                  .reversed('Sungai Nibong → Komtar'),
              DriverProfile.safe, 3),
        ];
        for (final (busId, route, profile, speed) in plan) {
          final sim = LiveDemoSimulator();
          _sims.add(sim);
          await sim.start(
            busId: busId,
            route: route,
            profile: profile,
            speedFactor: speed,
          );
        }
        // show Penang + Gerik together
        _map.fitCamera(CameraFit.bounds(
          bounds: LatLngBounds(
            const LatLng(5.25, 100.2),
            const LatLng(5.75, 101.9),
          ),
          padding: const EdgeInsets.all(40),
        ));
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
      builder: (context, tripSnap) => StreamBuilder<List<Violation>>(
        stream: _violationsStream,
        builder: (context, vSnap) => StreamBuilder<List<Bus>>(
          stream: _busesStream,
          builder: (context, busSnap) => StreamBuilder<List<Rating>>(
            stream: _ratingsStream,
            builder: (context, rSnap) {
              final error =
                  tripSnap.error ?? vSnap.error ?? busSnap.error ?? rSnap.error;
              if (error != null) {
                return Center(child: Text('Could not load live data:\n$error'));
              }
              return _content(
                trips: tripSnap.data ?? const [],
                violations: vSnap.data ?? const [],
                buses: busSnap.data ?? const [],
                ratings: rSnap.data ?? const [],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _content({
    required List<Trip> trips,
    required List<Violation> violations,
    required List<Bus> buses,
    required List<Rating> ratings,
  }) {
    final busById = {for (final b in buses) b.id: b};
    final ratingById = {for (final r in ratings) r.busId: r};
    final live = LiveTrips.byBus(trips)
      ..removeWhere((busId, _) => !_canSee(busById[busId]));

    // only buses in use: already rated, or a passenger is on it now
    final visibleBuses = buses
        .where(_canSee)
        .where((b) =>
            live.containsKey(b.id) ||
            (ratingById[b.id]?.tripsCounted ?? 0) > 0)
        .toList()
      ..sort((a, b) {
        final al = live.containsKey(a.id), bl = live.containsKey(b.id);
        if (al != bl) return al ? -1 : 1;
        return a.plateNumber.compareTo(b.plateNumber);
      });
    // only alerts inside Malaysia (skip emulator / bad GPS)
    final alerts = violations
        .where((v) => busById.containsKey(v.busId)) // skip deleted buses
        .where((v) => _canSee(busById[v.busId]))
        .where((v) => LiveTrips.inMalaysia(v.location))
        .take(20)
        .toList();

    final mapArea = _mapCard(
      live: live,
      busById: busById,
      violations: violations,
    );

    final side = _sidePanel(
      live: live,
      buses: visibleBuses,
      busById: busById,
      ratingById: ratingById,
      alerts: alerts,
    );

    return LayoutBuilder(
      builder: (context, c) {
        if (c.maxWidth >= 1000) {
          return Padding(
            padding: EdgeInsets.zero,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: mapArea),
                const SizedBox(width: 16),
                SizedBox(width: 400, child: side),
              ],
            ),
          );
        }
        return Padding(
          padding: EdgeInsets.zero,
          child: Column(
            children: [
              SizedBox(height: 380, child: mapArea),
              const SizedBox(height: 12),
              Expanded(child: side),
            ],
          ),
        );
      },
    );
  }

  // ----------------------------------------------------------------- map

  Widget _mapCard({
    required Map<String, Trip> live,
    required Map<String, Bus> busById,
    required List<Violation> violations,
  }) {
    final markers = [
      for (final t in live.values)
        _tripMarker(t, busById[t.busId], _currentSeverity(t, violations)),
    ];

    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              runSpacing: 8,
              spacing: 12,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('Live bus map', style: dashDisplay(size: 17)),
                  ],
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _CountPill(
                      text: '${live.length} live now',
                      color: live.isEmpty ? DashColors.muted : DashColors.emerald,
                    ),
                    const SizedBox(width: 8),
                    TextButton.icon(
                      onPressed: _centerMalaysia,
                      icon: const Icon(Icons.my_location, size: 18),
                      label: const Text('Center'),
                    ),
                    if (kDebugMode) ...[
                      const SizedBox(width: 4),
                      OutlinedButton.icon(
                        onPressed: _toggleDemo,
                        icon: Icon(_demoRunning ? Icons.stop : Icons.play_arrow),
                        label: Text(
                            _demoRunning ? 'Stop demo (3 buses)' : 'Start demo (3 buses)'),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
          const _Legend(),
          const SizedBox(height: 6),
          Expanded(
            child: Stack(
              children: [
                FlutterMap(
                  mapController: _map,
                  options: _mapOptions,
                  children: [
                    TileLayer(
                      urlTemplate:
                          'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                      userAgentPackageName: 'bussejiwa',
                    ),
                    MarkerLayer(markers: markers),
                  ],
                ),
                if (live.isEmpty)
                  const Center(
                    child: Card(
                      child: Padding(
                        padding: EdgeInsets.symmetric(horizontal: 20, vertical: 16),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.directions_bus_outlined,
                                size: 32, color: DashColors.muted),
                            SizedBox(height: 6),
                            Text('No passenger on a bus right now',
                                style: TextStyle(fontWeight: FontWeight.w700)),
                            SizedBox(height: 2),
                            Text(
                              'Buses appear when a passenger starts Live Speed.',
                              style: TextStyle(
                                  color: DashColors.muted, fontSize: 12.5),
                            ),
                          ],
                        ),
                      ),
                    ),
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
    );
  }

  Marker _tripMarker(Trip t, Bus? bus, Severity? severity) {
    final color = severity == null ? DashColors.emerald : severityColorOf(severity);
    return Marker(
      point: LatLng(t.lastLocation!.latitude, t.lastLocation!.longitude),
      width: 150,
      height: 62,
      child: GestureDetector(
        onTap: () => setState(() => _selectedBusId = t.busId),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(4),
                border: Border.all(color: color, width: 1.5),
              ),
              child: Text(
                '${bus?.plateNumber ?? t.busId} · ${t.lastSpeedKmh.round()} km/h',
                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
              ),
            ),
            const SizedBox(height: 2),
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: color,
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white, width: 2),
              ),
              child: const Icon(Icons.directions_bus,
                  color: Colors.white, size: 18),
            ),
          ],
        ),
      ),
    );
  }

  // ---------------------------------------------------------- side panel

  Widget _sidePanel({
    required Map<String, Trip> live,
    required List<Bus> buses,
    required Map<String, Bus> busById,
    required Map<String, Rating> ratingById,
    required List<Violation> alerts,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_selectedBusId != null) ...[
          _selectedCard(
            _selectedBusId!,
            busById[_selectedBusId!],
            live[_selectedBusId!],
            ratingById[_selectedBusId!],
          ),
          const SizedBox(height: 12),
        ],
        Expanded(
          child: Card(
            clipBehavior: Clip.antiAlias,
            child: DefaultTabController(
              length: 2,
              child: Column(
                children: [
                  TabBar(
                    tabs: [
                      Tab(text: 'Buses in use (${buses.length})'),
                      Tab(text: 'Recent alerts (${alerts.length})'),
                    ],
                  ),
                  Expanded(
                    child: TabBarView(
                      children: [
                        _fleetList(buses, live, ratingById),
                        _alertList(alerts, busById),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _fleetList(
    List<Bus> buses,
    Map<String, Trip> live,
    Map<String, Rating> ratingById,
  ) {
    if (buses.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text(
            'No bus used yet.\nA bus shows here after a passenger scans it and rides.',
            textAlign: TextAlign.center,
            style: TextStyle(color: DashColors.muted),
          ),
        ),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.symmetric(vertical: 4),
      itemCount: buses.length,
      separatorBuilder: (_, __) => const Divider(height: 1),
      itemBuilder: (_, i) {
        final bus = buses[i];
        final trip = live[bus.id];
        final rating = ratingById[bus.id];
        return ListTile(
          selected: bus.id == _selectedBusId,
          selectedTileColor: DashColors.greenTint,
          onTap: () => _focus(trip?.lastLocation, bus.id),
          leading: CircleAvatar(
            radius: 18,
            backgroundColor:
                trip != null ? DashColors.emerald : const Color(0xFFE3E8E5),
            child: Icon(
              Icons.directions_bus,
              size: 18,
              color: trip != null ? Colors.white : DashColors.muted,
            ),
          ),
          title: Row(
            children: [
              Text(bus.plateNumber,
                  style: const TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(width: 8),
              _CountPill(
                text: trip != null ? 'Live' : 'Not live',
                color: trip != null ? DashColors.emerald : DashColors.muted,
              ),
            ],
          ),
          subtitle: Text(
            trip != null
                ? '${trip.lastSpeedKmh.round()} km/h · ${busTypeLabel(bus.busType)} · ${bus.operatorName}'
                : '${busTypeLabel(bus.busType)} · ${bus.operatorName}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: ScoreBadge(rating: rating),
        );
      },
    );
  }

  Widget _alertList(List<Violation> alerts, Map<String, Bus> busById) {
    if (alerts.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text(
            'No speeding alerts yet.\nThey show here when a bus goes over the limit.',
            textAlign: TextAlign.center,
            style: TextStyle(color: DashColors.muted),
          ),
        ),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.symmetric(vertical: 4),
      itemCount: alerts.length,
      separatorBuilder: (_, __) => const Divider(height: 1),
      itemBuilder: (_, i) {
        final v = alerts[i];
        final color = severityColorOf(v.severity);
        final over = v.limitKmh <= 0
            ? 0
            : ((v.speedKmh - v.limitKmh) / v.limitKmh * 100).round();
        return InkWell(
          onTap: () => _focus(v.location, v.busId),
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(width: 5, color: color),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Text(busById[v.busId]?.plateNumber ?? v.busId,
                                style: const TextStyle(
                                    fontWeight: FontWeight.w700)),
                            const SizedBox(width: 8),
                            _CountPill(
                                text: severityLabelOf(v.severity), color: color),
                            const Spacer(),
                            Text(timeAgo(v.timestamp),
                                style: const TextStyle(
                                    color: DashColors.muted, fontSize: 12)),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '${v.speedKmh.round()} km/h in a ${v.limitKmh.round()} km/h zone (+$over%)',
                        ),
                        Text(
                          v.roadName ?? 'Unknown road',
                          style: const TextStyle(
                              color: DashColors.muted, fontSize: 12.5),
                        ),
                      ],
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(right: 12),
                  child: Center(
                    child: SpeedLimitSign(limit: v.limitKmh.round(), size: 34),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _selectedCard(String busId, Bus? bus, Trip? trip, Rating? rating) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 8, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(bus?.plateNumber ?? busId,
                      style: dashDisplay(size: 22)),
                ),
                ScoreBadge(rating: rating),
                IconButton(
                  icon: const Icon(Icons.close),
                  onPressed: () => setState(() => _selectedBusId = null),
                ),
              ],
            ),
            if (bus != null) ...[
              Text('${bus.operatorName} · ${busTypeLabel(bus.busType)}'),
              Text(bus.route, style: const TextStyle(color: DashColors.muted)),
            ],
            const SizedBox(height: 10),
            Row(
              children: [
                _InfoTile(
                  label: 'Speed now',
                  value: trip == null ? '-' : '${trip.lastSpeedKmh.round()} km/h',
                ),
                _InfoTile(
                  label: 'Status',
                  value: trip == null ? 'Not live' : 'Passenger on board',
                ),
                _InfoTile(
                  label: 'On board for',
                  value: trip == null
                      ? '-'
                      : '${DateTime.now().difference(trip.startTime).inMinutes} min',
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// ------------------------------------------------------------ small parts

String busTypeLabel(BusType t) {
  switch (t) {
    case BusType.stage:
      return 'City bus';
    case BusType.express:
      return 'Express';
    case BusType.charter:
      return 'Charter';
    case BusType.excursion:
      return 'Excursion';
  }
}

String severityLabelOf(Severity s) {
  switch (s) {
    case Severity.warning:
      return 'Warning';
    case Severity.danger:
      return 'Danger';
    case Severity.critical:
      return 'Critical';
  }
}

Color severityColorOf(Severity s) {
  switch (s) {
    case Severity.warning:
      return DashColors.amber;
    case Severity.danger:
      return DashColors.orange;
    case Severity.critical:
      return DashColors.red;
  }
}

String timeAgo(DateTime t) {
  final d = DateTime.now().difference(t);
  if (d.inMinutes < 1) return 'just now';
  if (d.inHours < 1) return '${d.inMinutes} min ago';
  if (d.inDays < 1) return '${d.inHours} h ago';
  return '${d.inDays} d ago';
}

/// Score with the same colours as the passenger app (80+ green, 60-79
/// amber, under 60 red). No trips yet = Not rated.
class ScoreBadge extends StatelessWidget {
  const ScoreBadge({super.key, required this.rating});
  final Rating? rating;

  @override
  Widget build(BuildContext context) {
    final r = rating;
    if (r == null || r.tripsCounted == 0) {
      return const _CountPill(text: 'Not rated', color: DashColors.muted);
    }
    final color = r.score >= 80
        ? DashColors.emerald
        : (r.score >= 60 ? DashColors.amber : DashColors.red);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        r.score.toStringAsFixed(0),
        style: const TextStyle(
          color: Colors.white,
          fontWeight: FontWeight.w800,
          fontSize: 14,
        ),
      ),
    );
  }
}

class _CountPill extends StatelessWidget {
  const _CountPill({required this.text, required this.color});
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(99),
      ),
      child: Text(
        text,
        style: TextStyle(
          color: color,
          fontSize: 11.5,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class _InfoTile extends StatelessWidget {
  const _InfoTile({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label,
              style: const TextStyle(color: DashColors.muted, fontSize: 12)),
          const SizedBox(height: 2),
          Text(value, style: const TextStyle(fontWeight: FontWeight.w700)),
        ],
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
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Wrap(
        spacing: 14,
        runSpacing: 4,
        children: [
          _dot(DashColors.emerald, 'Within limit'),
          _dot(DashColors.amber, 'Warning (over limit)'),
          _dot(DashColors.orange, 'Danger (20%+ over)'),
          _dot(DashColors.red, 'Critical (50%+ over)'),
        ],
      ),
    );
  }
}