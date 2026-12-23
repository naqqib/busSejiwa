import 'package:material_ui/material_ui.dart';

import '../../core/models/models.dart';
import '../../core/services/firestore_service.dart';
import '../lookup/bus_profile_screen.dart';
import 'rating_config.dart';
import 'rating_service.dart';
import 'speed_severity.dart';
import 'time_ago.dart';

/// which buses speed a lot and which are ok, worst bus on top.
/// admin sees all buses, operator only sees their own.
/// impossible speeds (gps mistakes) show on top so admin can check them
class BusSafetyPage extends StatefulWidget {
  const BusSafetyPage({super.key, required this.user});
  final AppUser user;

  @override
  State<BusSafetyPage> createState() => _BusSafetyPageState();
}

/// red = speeding a lot, yellow = sometimes, green = ok
enum SafetyGroup { speeding, sometimes, ok }

SafetyGroup groupOf(double score) {
  if (score < 60) return SafetyGroup.speeding;
  if (score < 80) return SafetyGroup.sometimes;
  return SafetyGroup.ok;
}

class _BusSafetyPageState extends State<BusSafetyPage> {
  final _db = FirestoreService();
  late final Stream<List<Rating>> _ratings = RatingService().streamAllRatings();
  late final Stream<List<Violation>> _impossible =
      RatingService().streamImpossibleSpeeds();
  bool _showChecks = false;

  // bus details we already loaded (plate, operator, route)
  final Map<String, Bus?> _buses = {};
  final Set<String> _loading = {};

  SafetyGroup? _filter; // null = show all

  void _loadBus(String busId) {
    if (_buses.containsKey(busId) || _loading.contains(busId)) return;
    _loading.add(busId);
    _db.getBusById(busId).then((bus) {
      if (!mounted) return;
      setState(() {
        _buses[busId] = bus;
        _loading.remove(busId);
      });
    });
  }

  bool _canSee(String busId) {
    if (widget.user.isAdmin) return true;
    final bus = _buses[busId];
    return bus != null && bus.operatorId == widget.user.operatorId;
  }

  static Color colorOf(SafetyGroup g) => switch (g) {
        SafetyGroup.speeding => const Color(0xFFDC2626),
        SafetyGroup.sometimes => const Color(0xFFD97706),
        SafetyGroup.ok => const Color(0xFF16A34A),
      };

  static String labelOf(SafetyGroup g) => switch (g) {
        SafetyGroup.speeding => 'Speeding a lot',
        SafetyGroup.sometimes => 'Speeds sometimes',
        SafetyGroup.ok => 'OK',
      };

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<Rating>>(
      stream: _ratings,
      builder: (context, snap) {
        if (snap.hasError) {
          return Center(child: Text('Could not load ratings: ${snap.error}'));
        }
        if (!snap.hasData) {
          return const Center(child: CircularProgressIndicator());
        }

        // only buses with at least 1 ride, worst first
        final rated = snap.data!.where((r) => r.tripsCounted > 0).toList()
          ..sort((a, b) => a.score.compareTo(b.score));
        for (final r in rated) {
          _loadBus(r.busId);
        }
        final visible = rated.where((r) => _canSee(r.busId)).toList();

        final counts = {for (final g in SafetyGroup.values) g: 0};
        for (final r in visible) {
          counts[groupOf(r.score)] = counts[groupOf(r.score)]! + 1;
        }
        final shown = _filter == null
            ? visible
            : visible.where((r) => groupOf(r.score) == _filter).toList();

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _speedChecks(),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  ChoiceChip(
                    label: Text('All (${visible.length})'),
                    selected: _filter == null,
                    onSelected: (_) => setState(() => _filter = null),
                  ),
                  for (final g in SafetyGroup.values)
                    ChoiceChip(
                      avatar: CircleAvatar(backgroundColor: colorOf(g), radius: 6),
                      label: Text('${labelOf(g)} (${counts[g]})'),
                      selected: _filter == g,
                      onSelected: (_) => setState(() => _filter = g),
                    ),
                ],
              ),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(
                'Score from passenger trips: under 60 = speeding a lot, '
                '60-79 = speeds sometimes, 80+ = ok. Worst bus on top.',
                style: TextStyle(fontSize: 12.5, color: Colors.black54),
              ),
            ),
            Expanded(
              child: shown.isEmpty
                  ? const Center(child: Text('No rated buses here yet.'))
                  : ListView.separated(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                      itemCount: shown.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 8),
                      itemBuilder: (_, i) => _busTile(shown[i]),
                    ),
            ),
          ],
        );
      },
    );
  }

  /// speeds over the max (150 km/h): not counted, admin checks if its a gps mistake
  Widget _speedChecks() {
    return StreamBuilder<List<Violation>>(
      stream: _impossible,
      builder: (context, snap) {
        final all = snap.data ?? const <Violation>[];
        for (final v in all) {
          _loadBus(v.busId);
        }
        final list = all.where((v) => _canSee(v.busId)).toList();
        if (list.isEmpty) return const SizedBox.shrink();

        return Card(
          color: const Color(0xFFFFF7ED),
          margin: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          child: Column(
            children: [
              ListTile(
                leading: const Icon(
                  Icons.report_gmailerrorred_rounded,
                  color: Color(0xFFEA580C),
                ),
                title: Text(
                  '${list.length} impossible ${list.length == 1 ? 'speed' : 'speeds'} to check',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                subtitle: Text(
                  'Over ${RatingConfig.standard.maxRealSpeedKmh.toStringAsFixed(0)} km/h, '
                  'faster than a bus can go. Not counted in the score, '
                  'probably a GPS mistake.',
                ),
                trailing: Icon(
                  _showChecks ? Icons.expand_less : Icons.expand_more,
                ),
                onTap: () => setState(() => _showChecks = !_showChecks),
              ),
              if (_showChecks)
                for (final v in list.take(20)) _speedCheckTile(v),
            ],
          ),
        );
      },
    );
  }

  Widget _speedCheckTile(Violation v) {
    final bus = _buses[v.busId];
    final limit = SpeedSeverity.limitShown(v.limitKmh);
    final road = (v.roadName ?? '').trim();
    return ListTile(
      dense: true,
      title: Text(
        '${bus?.plateNumber ?? v.busId} · ${v.speedKmh.toStringAsFixed(0)} km/h '
        '(limit ${limit.toStringAsFixed(0)})',
      ),
      subtitle: Text([
        if (road.isNotEmpty && road.toLowerCase() != 'unknown road') road,
        timeAgo(v.timestamp),
      ].join(' · ')),
      onTap: bus == null
          ? null
          : () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => BusProfileScreen(bus: bus)),
              ),
    );
  }

  Widget _busTile(Rating r) {
    final bus = _buses[r.busId];
    final group = groupOf(r.score);
    final color = colorOf(group);
    final provisional = r.tripsCounted < Rating.minTripsForRating;

    return Card(
      child: ListTile(
        leading: Container(
          width: 56,
          height: 40,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Text(
            r.score.toStringAsFixed(0),
            style: TextStyle(
              color: color,
              fontWeight: FontWeight.w800,
              fontSize: 18,
            ),
          ),
        ),
        title: Text(
          bus?.plateNumber ?? r.busId,
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
        subtitle: Text(
          [
            if (bus != null) bus.operatorName,
            if (bus != null && bus.route.isNotEmpty) bus.route,
            '${r.violationsLast30Days} speeding in 30 days',
            '${r.tripsCounted} ${r.tripsCounted == 1 ? 'ride' : 'rides'}'
                '${provisional ? ' (provisional)' : ''}',
          ].join(' · '),
        ),
        trailing: Text(
          labelOf(group),
          style: TextStyle(color: color, fontWeight: FontWeight.w700),
        ),
        onTap: bus == null
            ? null
            : () => Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => BusProfileScreen(bus: bus)),
                ),
      ),
    );
  }
}