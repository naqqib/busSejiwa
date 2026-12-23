import 'package:material_ui/material_ui.dart';

import '../../core/models/models.dart';
import '../../core/services/auth_service.dart';
import '../../core/services/firestore_service.dart';
import 'coaching/coaching_page.dart';
import 'dashboard_service.dart';
import 'export/export_page.dart';
import 'live_monitoring/live_monitoring_page.dart';
import 'theme/dashboard_theme.dart';
import 'violations/violations_page.dart';
import 'widgets/gantry_panel.dart';

/// Operator & Admin Dashboard shell (proposal 5.1): a green "gantry" header
/// with the live figures, a rail for the four sections, and the page below.
class DashboardPage extends StatefulWidget {
  const DashboardPage({super.key, required this.user});
  final AppUser user;

  @override
  State<DashboardPage> createState() => _DashboardPageState();
}

class _DashboardPageState extends State<DashboardPage> {
  final _service = DashboardService();
  late final ThemeData _theme = buildDashboardTheme();
  int _index = 0;

  static const _sections = <_Section>[
    _Section('Live monitoring', Icons.map_outlined),
    _Section('Violations', Icons.warning_amber_rounded),
    _Section('Coaching reports', Icons.school_outlined),
    _Section('Export', Icons.download_outlined),
  ];

  Widget _body() {
    switch (_index) {
      case 0:
        return LiveMonitoringPage(user: widget.user);
      case 1:
        return ViolationsPage(user: widget.user);
      case 2:
        return CoachingPage(user: widget.user);
      default:
        return ExportPage(user: widget.user);
    }
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.of(context).size.width >= 900;

    return Theme(
      data: _theme,
      child: Scaffold(
        backgroundColor: DashColors.paper,
        bottomNavigationBar: wide
            ? null
            : NavigationBar(
                selectedIndex: _index,
                onDestinationSelected: (i) => setState(() => _index = i),
                destinations: [
                  for (final s in _sections)
                    NavigationDestination(icon: Icon(s.icon), label: s.label),
                ],
              ),
        body: Column(
          children: [
            _Gantry(user: widget.user, service: _service, wide: wide),
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (wide)
                    _Rail(
                      sections: _sections,
                      index: _index,
                      onSelect: (i) => setState(() => _index = i),
                    ),
                  Expanded(child: _body()),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Section {
  const _Section(this.label, this.icon);
  final String label;
  final IconData icon;
}

// ------------------------------------------------------------------ header

class _Gantry extends StatelessWidget {
  const _Gantry({
    required this.user,
    required this.service,
    required this.wide,
  });

  final AppUser user;
  final DashboardService service;
  final bool wide;

  @override
  Widget build(BuildContext context) {
    final brand = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: DashColors.yellow,
            borderRadius: BorderRadius.circular(8),
          ),
          child: const Icon(Icons.directions_bus_filled, color: DashColors.green),
        ),
        const SizedBox(width: 12),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'BusSejiwa',
              style: dashDisplay(
                size: 22,
                weight: FontWeight.w800,
                color: Colors.white,
              ),
            ),
            Text(
              user.isAdmin ? 'Admin console' : 'Operator console',
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.8),
                fontSize: 12.5,
              ),
            ),
          ],
        ),
      ],
    );

    final account = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: Text(
            user.name,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        IconButton(
          tooltip: 'Log out',
          color: Colors.white,
          icon: const Icon(Icons.logout),
          onPressed: () => AuthService().logout(),
        ),
      ],
    );

    final kpis = _Kpis(service: service);

    return Material(
      color: DashColors.green,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          child: wide
              ? Row(
                  children: [
                    brand,
                    const SizedBox(width: 28),
                    Expanded(child: kpis),
                    const SizedBox(width: 16),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 220),
                      child: account,
                    ),
                  ],
                )
              : Column(
                  children: [
                    Row(
                      children: [
                        brand,
                        const Spacer(),
                        Flexible(child: account),
                      ],
                    ),
                    const SizedBox(height: 12),
                    kpis,
                  ],
                ),
        ),
      ),
    );
  }
}

/// Live trips, violations today, harsh braking flags, average fleet score.
/// The streams are created once, so switching sections does not reset them.
class _Kpis extends StatefulWidget {
  const _Kpis({required this.service});
  final DashboardService service;

  @override
  State<_Kpis> createState() => _KpisState();
}

class _KpisState extends State<_Kpis> {
  late final Stream<List<Trip>> _trips = FirestoreService().streamActiveTrips();
  late final Stream<int> _violationsToday = widget.service.violationsTodayCount();
  late final Stream<List<Rating>> _harsh =
      widget.service.streamHarshFlaggedRatings();
  late final Future<double?> _avgScore = widget.service.averageFleetScore();

  @override
  Widget build(BuildContext context) {
    const gap = SizedBox(width: 12);
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          StreamBuilder<List<Trip>>(
            stream: _trips,
            builder: (_, s) {
              // same rule as the live map: a trip left "active" for 6 hours
              // or more is treated as abandoned
              final live = s.data
                  ?.where((t) =>
                      DateTime.now().difference(t.startTime) <
                      const Duration(hours: 6))
                  .length;
              return GantryPanel(
                label: 'Live trips',
                value: live == null ? '…' : '$live',
                icon: Icons.directions_bus,
              );
            },
          ),
          gap,
          StreamBuilder<int>(
            stream: _violationsToday,
            builder: (_, s) => GantryPanel(
              label: 'Violations today',
              value: s.hasData ? '${s.data}' : '…',
              icon: Icons.warning_amber_rounded,
            ),
          ),
          gap,
          // naqqib: harsh braking flags
          StreamBuilder<List<Rating>>(
            stream: _harsh,
            builder: (context, s) => GantryPanel(
              label: 'Harsh braking flags',
              value: s.hasData ? '${s.data!.length}' : '…',
              icon: Icons.flag_outlined,
              alert: s.data?.isNotEmpty ?? false,
              onTap: (s.data?.isNotEmpty ?? false)
                  ? () => _showHarshFlags(context, s.data!)
                  : null,
            ),
          ),
          gap,
          FutureBuilder<double?>(
            future: _avgScore,
            builder: (_, s) => GantryPanel(
              label: 'Average fleet score',
              value: s.connectionState != ConnectionState.done
                  ? '…'
                  : (s.data == null ? 'N/A' : s.data!.toStringAsFixed(1)),
              icon: Icons.shield_outlined,
            ),
          ),
        ],
      ),
    );
  }
}

// -------------------------------------------------------------------- rail

class _Rail extends StatelessWidget {
  const _Rail({
    required this.sections,
    required this.index,
    required this.onSelect,
  });

  final List<_Section> sections;
  final int index;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 104,
      color: DashColors.greenDark,
      child: Column(
        children: [
          const SizedBox(height: 8),
          for (var i = 0; i < sections.length; i++)
            _RailItem(
              section: sections[i],
              selected: i == index,
              onTap: () => onSelect(i),
            ),
        ],
      ),
    );
  }
}

/// The current section carries a centre-line yellow marker.
class _RailItem extends StatelessWidget {
  const _RailItem({
    required this.section,
    required this.selected,
    required this.onTap,
  });

  final _Section section;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Container(
        height: 76,
        decoration: BoxDecoration(
          color: selected ? Colors.white.withValues(alpha: 0.09) : null,
          border: Border(
            left: BorderSide(
              color: selected ? DashColors.yellow : Colors.transparent,
              width: 4,
            ),
          ),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              section.icon,
              size: 24,
              color: selected ? Colors.white : Colors.white70,
            ),
            const SizedBox(height: 6),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Text(
                section.label,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12,
                  height: 1.15,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected ? Colors.white : Colors.white70,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// list of flagged buses (no points taken, just a warning)
void _showHarshFlags(BuildContext context, List<Rating> flagged) {
  final db = FirestoreService();
  showModalBottomSheet<void>(
    context: context,
    builder: (_) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 16, 16, 4),
            child: Text(
              'Harsh braking flags',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
            ),
          ),
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text(
              '5 or more harsh braking / acceleration events within 24 hours. '
              'Not counted in the score (phone GPS can be wrong), please check.',
            ),
          ),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final r in flagged)
                  FutureBuilder<Bus?>(
                    future: db.getBusById(r.busId),
                    builder: (_, b) => ListTile(
                      leading: const Icon(Icons.flag, color: Colors.orange),
                      title: Text(b.data?.plateNumber ?? r.busId),
                      subtitle: Text(b.data?.operatorName ?? ''),
                      trailing: Text('${r.harshEventsRecent} in 24 h'),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}
