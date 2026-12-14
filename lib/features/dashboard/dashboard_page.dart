import 'package:material_ui/material_ui.dart';

import '../../core/models/models.dart';
import '../../core/services/auth_service.dart';
import '../../core/services/firestore_service.dart';
import 'dashboard_service.dart';
import 'live_monitoring/live_monitoring_page.dart';
import 'coaching/coaching_page.dart';
import 'violations/violations_page.dart';
import 'export/export_page.dart';

/// Operator & Admin Dashboard shell (proposal 5.1).
/// Sections are placeholders now; each is built in its own step.
class DashboardPage extends StatefulWidget {
  const DashboardPage({super.key, required this.user});
  final AppUser user;

  @override
  State<DashboardPage> createState() => _DashboardPageState();
}

class _DashboardPageState extends State<DashboardPage> {
  final _service = DashboardService();
  int _index = 0;

  static const _sections = <_Section>[
    _Section('Live Monitoring', Icons.map_outlined),
    _Section('Violations', Icons.warning_amber_rounded),
    _Section('Coaching Reports', Icons.school_outlined),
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
    final wide = MediaQuery.of(context).size.width >= 800;
    final roleLabel = widget.user.isAdmin ? 'Admin' : 'Operator';

    return Scaffold(
      appBar: AppBar(
        title: const Text('BusSejiwa Dashboard'),
        actions: [
          Center(
            child: Text('${widget.user.name} · $roleLabel'),
          ),
          IconButton(
            tooltip: 'Log out',
            icon: const Icon(Icons.logout),
            onPressed: () => AuthService().logout(),
          ),
        ],
      ),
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
      body: Row(
        children: [
          if (wide)
            NavigationRail(
              selectedIndex: _index,
              labelType: NavigationRailLabelType.all,
              onDestinationSelected: (i) => setState(() => _index = i),
              destinations: [
                for (final s in _sections)
                  NavigationRailDestination(
                    icon: Icon(s.icon),
                    label: Text(s.label),
                  ),
              ],
            ),
          Expanded(
            child: Column(
              children: [
                _SummaryHeader(service: _service),
                const Divider(height: 1),
                Expanded(child: _body()),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Section {
  const _Section(this.label, this.icon);
  final String label;
  final IconData icon;
}

class _Placeholder extends StatelessWidget {
  const _Placeholder(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Center(child: Text(text));
}

/// Active buses, alerts today, average fleet score.
class _SummaryHeader extends StatelessWidget {
  const _SummaryHeader({required this.service});
  final DashboardService service;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Wrap(
        spacing: 16,
        runSpacing: 16,
        children: [
          StreamBuilder<List<Trip>>(
            stream: FirestoreService().streamActiveTrips(),
            builder: (_, s) => _StatCard(
              label: 'Active trips',
              value: s.hasData ? '${s.data!.length}' : '…',
              icon: Icons.directions_bus,
            ),
          ),
          StreamBuilder<int>(
            stream: service.violationsTodayCount(),
            builder: (_, s) => _StatCard(
              label: 'Violations today',
              value: s.hasData ? '${s.data}' : '…',
              icon: Icons.warning_amber_rounded,
            ),
          ),
          // naqqib: harsh braking flags
          StreamBuilder<List<Rating>>(
            stream: service.streamHarshFlaggedRatings(),
            builder: (context, s) => InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: (s.data?.isNotEmpty ?? false)
                  ? () => _showHarshFlags(context, s.data!)
                  : null,
              child: _StatCard(
                label: 'Harsh braking flags',
                value: s.hasData ? '${s.data!.length}' : '…',
                icon: Icons.flag_outlined,
                highlight: s.data?.isNotEmpty ?? false,
              ),
            ),
          ),
          FutureBuilder<double?>(
            future: service.averageFleetScore(),
            builder: (_, s) => _StatCard(
              label: 'Avg fleet score',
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

class _StatCard extends StatelessWidget {
  const _StatCard({
    required this.label,
    required this.value,
    required this.icon,
    this.highlight = false,
  });
  final String label;
  final String value;
  final IconData icon;

  /// orange icon if admin needs to check
  final bool highlight;

    @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 220,
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Icon(icon, size: 28),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(value,
                        style: Theme.of(context).textTheme.headlineSmall),
                    Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
