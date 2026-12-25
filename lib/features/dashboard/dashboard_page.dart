import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/models/models.dart';
import '../../core/services/auth_service.dart';
import '../../core/services/firestore_service.dart';
import '../../core/utils/live_trips.dart';
import '../rating/bus_safety_page.dart';
import '../rating/rating_service.dart';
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
    _Section('Live monitoring', Icons.map_outlined,
        'Which buses have a passenger on board right now, and any speeding.'),
    _Section('Violations', Icons.warning_amber_rounded,
        'Every speeding event logged by passengers\' phones. Filter by date, level or operator.'),
    _Section('Bus Safety', Icons.speed_rounded,
        'Safety score of each bus (100 = never speeds). Worst buses first.'),
    _Section('Coaching reports', Icons.school_outlined,
        'What each driver did wrong and what to tell them.'),
    _Section('Export', Icons.download_outlined,
        'Download a compliance summary as CSV or PDF.'),
  ];

  Widget _body() {
    switch (_index) {
      case 0:
        return LiveMonitoringPage(user: widget.user);
      case 1:
        return ViolationsPage(user: widget.user);
      case 2:
        return BusSafetyPage(user: widget.user);
      case 3:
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
            _Gantry(
              user: widget.user,
              service: _service,
              wide: wide,
              onOpen: (i) => setState(() => _index = i),
            ),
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
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _PageTitle(section: _sections[_index]),
                        Expanded(child: _body()),
                      ],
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
}

class _Section {
  const _Section(this.label, this.icon, this.about);
  final String label;
  final IconData icon;

  /// one line under the page title so it's clear what the page is for
  final String about;
}

class _PageTitle extends StatelessWidget {
  const _PageTitle({required this.section});
  final _Section section;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 12),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: DashColors.line)),
      ),
      child: Row(
        children: [
          Icon(section.icon, color: DashColors.green, size: 26),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(section.label, style: dashDisplay(size: 20)),
                Text(
                  section.about,
                  style: const TextStyle(color: DashColors.muted, fontSize: 13),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ------------------------------------------------------------------ header

class _Gantry extends StatelessWidget {
  const _Gantry({
    required this.user,
    required this.service,
    required this.wide,
    required this.onOpen,
  });

  final AppUser user;
  final DashboardService service;
  final bool wide;
  final ValueChanged<int> onOpen;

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

    final kpis = _Kpis(service: service, onOpen: onOpen);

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

/// The 5 numbers on the green header. Tap one to open its page.
/// The streams are created once, so switching sections does not reset them.
class _Kpis extends StatefulWidget {
  const _Kpis({required this.service, required this.onOpen});
  final DashboardService service;
  final ValueChanged<int> onOpen;

  @override
  State<_Kpis> createState() => _KpisState();
}

class _KpisState extends State<_Kpis> {
  late final Stream<List<Trip>> _trips = FirestoreService().streamActiveTrips();
  late final Stream<int> _violationsToday = widget.service.violationsTodayCount();
  late final Stream<List<Rating>> _ratings = RatingService().streamAllRatings();
  late final Stream<List<Violation>> _impossible =
      RatingService().streamImpossibleSpeeds();
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    // live count uses a 2 min window, so re-check now and then
    _tick = Timer.periodic(const Duration(seconds: 20), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const gap = SizedBox(width: 12);
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          // same rule as the live map
          StreamBuilder<List<Trip>>(
            stream: _trips,
            builder: (_, s) {
              final live = s.hasData ? LiveTrips.byBus(s.data!).length : null;
              return GantryPanel(
                label: 'Buses live now',
                hint: 'passenger on board',
                value: live == null ? '…' : '$live',
                icon: Icons.directions_bus,
                onTap: () => widget.onOpen(0),
              );
            },
          ),
          gap,
          StreamBuilder<int>(
            stream: _violationsToday,
            builder: (_, s) => GantryPanel(
              label: 'Speeding alerts',
              hint: 'today',
              value: s.hasData ? '${s.data}' : '…',
              icon: Icons.warning_amber_rounded,
              alert: (s.data ?? 0) > 0,
              onTap: () => widget.onOpen(1),
            ),
          ),
          gap,
          StreamBuilder<List<Rating>>(
            stream: _ratings,
            builder: (_, s) {
              final rated = s.data?.where((r) => r.tripsCounted > 0).toList();
              final risky = rated?.where((r) => r.score < 60).length;
              final avg = (rated == null || rated.isEmpty)
                  ? null
                  : rated.fold<double>(0, (a, r) => a + r.score) / rated.length;
              return Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  GantryPanel(
                    label: 'High-risk buses',
                    hint: 'score under 60',
                    value: risky == null ? '…' : '$risky',
                    icon: Icons.speed_rounded,
                    alert: (risky ?? 0) > 0,
                    onTap: () => widget.onOpen(2),
                  ),
                  gap,
                  GantryPanel(
                    label: 'Fleet safety score',
                    hint: rated == null
                        ? 'out of 100'
                        : 'average of ${rated.length} rated bus(es)',
                    value: s.hasData
                        ? (avg == null ? 'N/A' : avg.toStringAsFixed(0))
                        : '…',
                    icon: Icons.shield_outlined,
                    onTap: () => widget.onOpen(2),
                  ),
                ],
              );
            },
          ),
          gap,
          // speeds over 150 km/h, checked in the Bus Safety tab
          StreamBuilder<List<Violation>>(
            stream: _impossible,
            builder: (_, s) => GantryPanel(
              label: 'GPS errors to check',
              hint: 'over 150 km/h, not scored',
              value: s.hasData ? '${s.data!.length}' : '…',
              icon: Icons.report_gmailerrorred_rounded,
              alert: (s.data?.length ?? 0) > 0,
              onTap: () => widget.onOpen(2),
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