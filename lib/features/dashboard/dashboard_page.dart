import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/models.dart';
import '../../core/services/auth_service.dart';
import '../../core/services/firestore_service.dart';
import '../../core/utils/live_trips.dart';
import '../rating/rating_config.dart';
import '../rating/rating_service.dart';
import 'dashboard_service.dart';
import 'export/export_page.dart';
import 'live_monitoring/live_monitoring_page.dart';
import 'buses/bus_list_page.dart';
import 'theme/dashboard_theme.dart';
import 'violations/violations_page.dart';

/// Operator & Admin Dashboard shell (proposal 5.1).
/// Left sidebar menu, white main panel with a breadcrumb bar, and an
/// Overview page (summary cards + live map) like a clean admin template.
class DashboardPage extends StatefulWidget {
  const DashboardPage({super.key, required this.user});
  final AppUser user;

  @override
  State<DashboardPage> createState() => _DashboardPageState();
}

class _DashboardPageState extends State<DashboardPage> {
  late final ThemeData _theme = buildDashboardTheme();
  int _index = 0;

  List<_Section> get _sections => [
    const _Section('Overview', Icons.space_dashboard_outlined,
        'Live map of buses with a passenger on board, plus today\'s numbers.'),
    const _Section('Violations', Icons.warning_amber_rounded,
        'Every speeding event recorded by passengers.'),
    const _Section('Buses', Icons.directions_bus_outlined,
        'Every bus with its safety score. Tap a bus for its coaching report and profile.'),
    const _Section('Export', Icons.download_outlined,
        'Download the fleet compliance summary as a PDF.'),
    if (widget.user.isAdmin)
      const _Section(
        'Broadcast',
        Icons.campaign_outlined,
        'Send real-time announcements to all passengers.',
      ),
  ];
  void _open(int i) => setState(() => _index = i);

  void _showBroadcastDialog(BuildContext context) {
    final titleCtrl = TextEditingController();
    final msgCtrl = TextEditingController();
    String priority = 'info';
    bool sending = false;

    showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => AlertDialog(
          title: const Text('Broadcast to Passengers'),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: titleCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Title (e.g. Heavy Rain Advisory)',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: msgCtrl,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    labelText: 'Message to all passengers',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 14),
                const Text(
                  'Priority',
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final p in const ['info', 'warning', 'urgent'])
                      ChoiceChip(
                        label: Text(p.toUpperCase()),
                        selected: priority == p,
                        onSelected: (_) => setModalState(() => priority = p),
                      ),
                  ],
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: sending ? null : () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton.icon(
              icon: const Icon(Icons.campaign_rounded, size: 18),
              label: Text(sending ? 'Sending...' : 'Send Broadcast'),
              onPressed: sending
                  ? null
                  : () async {
                      final title = titleCtrl.text.trim();
                      final msg = msgCtrl.text.trim();
                      if (title.isEmpty || msg.isEmpty) return;

                      setModalState(() => sending = true);
                      try {
                        await FirebaseFirestore.instance
                            .collection('announcements')
                            .add({
                              'title': title,
                              'message': msg,
                              'priority': priority,
                              'senderName': widget.user.name.isEmpty
                                  ? 'BusSejiwa Admin'
                                  : widget.user.name,
                              'createdAt': FieldValue.serverTimestamp(),
                            });
                        if (ctx.mounted) Navigator.pop(ctx);
                        if (mounted) {
                          ScaffoldMessenger.of(this.context).showSnackBar(
                            const SnackBar(
                              content: Text(
                                'Broadcast sent to all passengers!',
                              ),
                            ),
                          );
                        }
                      } catch (e) {
                        setModalState(() => sending = false);
                        if (mounted) {
                          ScaffoldMessenger.of(this.context).showSnackBar(
                            SnackBar(content: Text('Failed to send: $e')),
                          );
                        }
                      }
                    },
            ),
          ],
        ),
      ),
    );
  }

  Widget _body() {
    switch (_index) {
      case 0:
        return _OverviewPage(user: widget.user, onOpen: _open);
      case 1:
        return ViolationsPage(user: widget.user);
      case 2:
        return BusListPage(user: widget.user);
      case 3:
        return ExportPage(user: widget.user);
      default:
        return _BroadcastPage(user: widget.user);
    }
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.of(context).size.width >= 1000;
    final section = _sections[_index];

    final panel = Container(
      margin: wide ? const EdgeInsets.fromLTRB(0, 12, 12, 12) : EdgeInsets.zero,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(wide ? 20 : 0),
        border: Border.all(color: DashColors.line),
        boxShadow: const [
          BoxShadow(
            color: Color(0x0D0B2E26),
            blurRadius: 24,
            offset: Offset(0, 8),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _TopBar(
            user: widget.user,
            section: section,
            onOpenAlerts: () => _open(1),
          ),
          if (_index != 0) _PageTitle(section: section),
          Expanded(child: _body()),
        ],
      ),
    );

    return Theme(
      data: _theme,
      child: Scaffold(
        backgroundColor: DashColors.paper,
        bottomNavigationBar: wide
            ? null
            : NavigationBar(
                selectedIndex: _index,
                onDestinationSelected: _open,
                destinations: [
                  for (final s in _sections)
                    NavigationDestination(icon: Icon(s.icon), label: s.label),
                ],
              ),
        body: SafeArea(
          child: wide
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _Sidebar(
                      user: widget.user,
                      sections: _sections,
                      index: _index,
                      onSelect: _open,
                    ),
                    Expanded(child: panel),
                  ],
                )
              : panel,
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

// ----------------------------------------------------------------- sidebar

class _Sidebar extends StatelessWidget {
  const _Sidebar({
    required this.user,
    required this.sections,
    required this.index,
    required this.onSelect,
  });

  final AppUser user;
  final List<_Section> sections;
  final int index;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 236,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // logo
            Row(
              children: [
                // same logo as the passenger app
                Container(
                  width: 38,
                  height: 38,
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: DashColors.line),
                  ),
                  child: Image.asset(
                    'assets/images/logo.png',
                    fit: BoxFit.contain,
                  ),
                ),
                const SizedBox(width: 10),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('BusSejiwa', style: dashDisplay(size: 16)),
                    Text(
                      user.isAdmin ? 'Admin console' : 'Operator console',
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: DashColors.muted,
                      ),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 28),
            const _MenuHeading('Main menu'),
            const SizedBox(height: 6),
            for (var i = 0; i < sections.length; i++)
              _MenuItem(
                section: sections[i],
                selected: i == index,
                onTap: () => onSelect(i),
              ),
            const Spacer(),
            const _MenuHeading('Account'),
            const SizedBox(height: 8),
            Row(
              children: [
                CircleAvatar(
                  radius: 17,
                  backgroundColor: DashColors.greenTint,
                  child: Text(
                    user.name.isEmpty ? '?' : user.name[0].toUpperCase(),
                    style: const TextStyle(
                      color: DashColors.green,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        user.name,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 13,
                        ),
                      ),
                      Text(
                        user.isAdmin ? 'Admin' : 'Operator',
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: DashColors.muted,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Log out',
                  iconSize: 20,
                  color: DashColors.muted,
                  icon: const Icon(Icons.logout),
                  onPressed: () => AuthService().logout(),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _MenuHeading extends StatelessWidget {
  const _MenuHeading(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 10),
    child: Text(
      text,
      style: const TextStyle(fontSize: 11.5, color: DashColors.muted),
    ),
  );
}

/// Selected item = white pill with a soft shadow.
class _MenuItem extends StatelessWidget {
  const _MenuItem({
    required this.section,
    required this.selected,
    required this.onTap,
  });

  final _Section section;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          decoration: BoxDecoration(
            color: selected ? Colors.white : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: selected ? DashColors.line : Colors.transparent,
            ),
            boxShadow: selected
                ? const [
                    BoxShadow(
                      color: Color(0x140B2E26),
                      blurRadius: 10,
                      offset: Offset(0, 3),
                    ),
                  ]
                : null,
          ),
          child: Row(
            children: [
              Icon(
                section.icon,
                size: 18,
                color: selected ? DashColors.green : DashColors.ink,
              ),
              const SizedBox(width: 10),
              Text(
                section.label,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: DashColors.ink,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ------------------------------------------------------------- top bar

class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.user,
    required this.section,
    required this.onOpenAlerts,
  });

  final AppUser user;
  final _Section section;
  final VoidCallback onOpenAlerts;

  @override
  Widget build(BuildContext context) {
    const crumb = TextStyle(fontSize: 12.5, color: DashColors.muted);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: DashColors.line)),
      ),
      child: Row(
        children: [
          const Text('BusSejiwa', style: crumb),
          const Icon(Icons.chevron_right, size: 16, color: DashColors.muted),
          Text(
            user.isAdmin ? 'Admin console' : 'Operator console',
            style: crumb,
          ),
          const Icon(Icons.chevron_right, size: 16, color: DashColors.muted),
          Text(
            section.label,
            style: const TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: DashColors.ink,
            ),
          ),
          const Spacer(),
          _RoundIcon(
            icon: Icons.notifications_none_rounded,
            tooltip: 'Speeding alerts',
            onTap: onOpenAlerts,
          ),
          const SizedBox(width: 8),
          _RoundIcon(
            icon: Icons.logout_rounded,
            tooltip: 'Log out',
            onTap: () => AuthService().logout(),
          ),
        ],
      ),
    );
  }
}

class _RoundIcon extends StatelessWidget {
  const _RoundIcon({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: DashColors.line),
          ),
          child: Icon(icon, size: 18, color: DashColors.ink),
        ),
      ),
    );
  }
}

class _PageTitle extends StatelessWidget {
  const _PageTitle({required this.section});
  final _Section section;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 18, 24, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(section.label, style: dashDisplay(size: 22)),
          const SizedBox(height: 2),
          Text(
            section.about,
            style: const TextStyle(color: DashColors.muted, fontSize: 13),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------- overview

/// Overview = greeting, 3 summary cards, score pills, then the live map.
/// Streams are made once so switching pages doesn't reset them.
class _OverviewPage extends StatefulWidget {
  const _OverviewPage({required this.user, required this.onOpen});
  final AppUser user;
  final ValueChanged<int> onOpen;

  @override
  State<_OverviewPage> createState() => _OverviewPageState();
}

class _OverviewPageState extends State<_OverviewPage> {
  final _service = DashboardService();
  late final Stream<List<Trip>> _trips = FirestoreService().streamActiveTrips();
  late final Stream<List<Bus>> _buses = _service.streamAllBuses();
  late final Stream<List<Rating>> _ratings = RatingService().streamAllRatings();

  /// speeding events since midnight (local time), for the Today card
  late final Stream<List<Violation>> _todayViolations = () {
    final now = DateTime.now();
    final midnight = DateTime(now.year, now.month, now.day);
    return FirebaseFirestore.instance
        .collection('violations')
        .where('timestamp', isGreaterThanOrEqualTo: Timestamp.fromDate(midnight))
        .snapshots()
        .map((s) => s.docs.map(Violation.fromDoc).toList());
  }();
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

  bool _canSee(Bus b) =>
      widget.user.isAdmin || b.operatorId == widget.user.operatorId;

  String _today() {
    const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    final d = DateTime.now();
    return '${days[d.weekday - 1]}, ${d.day} ${months[d.month - 1]} ${d.year}';
  }

  @override
  Widget build(BuildContext context) {
    final role = widget.user.isAdmin ? 'Admin' : 'Operator';

    return StreamBuilder<List<Bus>>(
      stream: _buses,
      builder: (_, busSnap) => StreamBuilder<List<Trip>>(
        stream: _trips,
        builder: (_, tripSnap) => StreamBuilder<List<Rating>>(
          stream: _ratings,
          builder: (_, rSnap) => StreamBuilder<List<Violation>>(
            stream: _todayViolations,
            builder: (_, vSnap) {
                final allBuses = (busSnap.data ?? const <Bus>[])
                    .where(_canSee)
                    .toList();
                final ids = {for (final b in allBuses) b.id};
                final live = LiveTrips.byBus(tripSnap.data ?? const [])
                  ..removeWhere((id, _) => !ids.contains(id));
                final rated = (rSnap.data ?? const <Rating>[])
                    .where((r) => ids.contains(r.busId) && r.tripsCounted > 0)
                    .toList()
                  ..sort((a, b) => a.score.compareTo(b.score));

                // buses that sped today: real speeds only (over the max is a
                // GPS mistake, not counted), checked again against midnight so
                // the card resets at 12am even if the page stays open
                final now = DateTime.now();
                final midnight = DateTime(now.year, now.month, now.day);
                final maxReal = RatingConfig.standard.maxRealSpeedKmh;
                final todayEvents = vSnap.data
                    ?.where((v) =>
                        ids.contains(v.busId) &&
                        !v.timestamp.isBefore(midnight) &&
                        v.speedKmh <= maxReal)
                    .toList();
                final speedingToday =
                    todayEvents?.map((v) => v.busId).toSet().length;

                final avg = rated.isEmpty
                    ? null
                    : rated.fold<double>(0, (a, r) => a + r.score) /
                          rated.length;

                return LayoutBuilder(
                  builder: (context, c) {
                    final wide = c.maxWidth >= 900;
                    final cards = [
                      _LiveCard(
                        live: live,
                        onOpen: null,
                      ),
                      _ScoreCard(
                        avg: avg,
                        rated: rated,
                        onOpen: () => widget.onOpen(2),
                      ),
                      _TodayCard(
                        buses: speedingToday,
                        events: todayEvents?.length,
                        onOpen: () => widget.onOpen(1),
                      ),
                    ];

                    return SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(24, 20, 24, 24),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // greeting
                          Row(
                            children: [
                              CircleAvatar(
                                radius: 18,
                                backgroundColor: DashColors.greenTint,
                                child: Text(
                                  role[0],
                                  style: const TextStyle(
                                    color: DashColors.green,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Hi $role',
                                      style: dashDisplay(size: 22),
                                    ),
                                    const Text(
                                      'Here\'s how the fleet is doing. Tap a card to see more.',
                                      style: TextStyle(
                                        color: DashColors.muted,
                                        fontSize: 13,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              _Chip(
                                icon: Icons.calendar_today_outlined,
                                text: _today(),
                              ),
                            ],
                          ),
                          const SizedBox(height: 18),
                          // 3 summary cards
                          if (wide)
                            SizedBox(
                              height: 150,
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  for (var i = 0; i < cards.length; i++) ...[
                                    if (i > 0) const SizedBox(width: 14),
                                    Expanded(child: cards[i]),
                                  ],
                                ],
                              ),
                            )
                          else
                            Column(
                              children: [
                                for (final card in cards) ...[
                                  card,
                                  const SizedBox(height: 12),
                                ],
                              ],
                            ),
                          const SizedBox(height: 22),
                          // live map + fleet status + alerts
                          SizedBox(
                            height: 640,
                            child: LiveMonitoringPage(user: widget.user),
                          ),
                        ],
                      ),
                    );
                  },
                );
            },
          ),
        ),
      ),
    );
  }
}

// ----------------------------------------------------------- overview cards

class _CardShell extends StatelessWidget {
  const _CardShell({
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.child,
    this.link,
    this.onOpen,
  });

  final IconData icon;
  final Color iconColor;
  final String title;
  final String? link;
  final VoidCallback? onOpen;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onOpen,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 24,
                    height: 24,
                    decoration: BoxDecoration(
                      color: iconColor.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Icon(icon, size: 15, color: iconColor),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    title,
                    style: const TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 13.5,
                    ),
                  ),
                  const Spacer(),
                  if (link != null)
                    Text(
                      link!,
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: DashColors.muted,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 18),
              child,
            ],
          ),
        ),
      ),
    );
  }
}

class _BigNumber extends StatelessWidget {
  const _BigNumber({required this.value, required this.caption});
  final String value;
  final String caption;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(value, style: dashDisplay(size: 26, weight: FontWeight.w600)),
        Text(
          caption,
          style: const TextStyle(fontSize: 12, color: DashColors.muted),
        ),
      ],
    );
  }
}

/// Live buses: big number + one dot per bus (green = passenger on board).
class _LiveCard extends StatelessWidget {
  const _LiveCard({required this.live, this.onOpen});
  final Map<String, Trip> live;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    return _CardShell(
      icon: Icons.directions_bus_rounded,
      iconColor: DashColors.emerald,
      title: 'Live buses',
      link: 'Map below',
      onOpen: onOpen,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: _BigNumber(
              value: '${live.length}',
              caption: 'with a passenger on board now',
            ),
          ),
          _CardBadge(
            icon: Icons.directions_bus_filled_rounded,
            color: live.isEmpty ? DashColors.muted : DashColors.emerald,
          ),
        ],
      ),
    );
  }
}

/// Fleet score: average, with a shield icon coloured by the score band.
class _ScoreCard extends StatelessWidget {
  const _ScoreCard({required this.avg, required this.rated, this.onOpen});
  final double? avg;
  final List<Rating> rated;
  final VoidCallback? onOpen;

  Color _band(double s) => s >= 80
      ? DashColors.emerald
      : (s >= 60 ? DashColors.amber : DashColors.red);

  @override
  Widget build(BuildContext context) {
    return _CardShell(
      icon: Icons.shield_outlined,
      iconColor: DashColors.green,
      title: 'Fleet safety score',
      link: 'Check scores',
      onOpen: onOpen,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: _BigNumber(
              value: avg == null ? 'Not rated yet' : avg!.toStringAsFixed(1),
              caption: rated.isEmpty
                  ? 'no rated buses yet'
                  : 'average of ${rated.length} rated bus(es)',
            ),
          ),
          _CardBadge(
            icon: avg == null
                ? Icons.shield_outlined
                : avg! >= 80
                    ? Icons.verified_user_rounded
                    : avg! >= 60
                        ? Icons.gpp_maybe_rounded
                        : Icons.gpp_bad_rounded,
            color: avg == null ? DashColors.muted : _band(avg!),
          ),
        ],
      ),
    );
  }
}

/// Today: how many different buses were caught speeding since midnight.
class _TodayCard extends StatelessWidget {
  const _TodayCard({required this.buses, required this.events, this.onOpen});

  final int? buses; // null while loading
  final int? events;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final n = buses;
    final caption = n == null
        ? 'loading…'
        : n == 0
            ? 'no bus caught speeding today'
            : '${n == 1 ? 'bus' : 'buses'} caught speeding today · '
                '${events ?? 0} ${events == 1 ? 'event' : 'events'}';
    return _CardShell(
      icon: Icons.bolt_rounded,
      iconColor: DashColors.amber,
      title: 'Today',
      link: 'See violations',
      onOpen: onOpen,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: _BigNumber(value: n == null ? '…' : '$n', caption: caption),
          ),
          _CardBadge(
            icon: n != null && n > 0
                ? Icons.speed_rounded
                : Icons.check_circle_outline_rounded,
            color: n != null && n > 0 ? DashColors.red : DashColors.emerald,
          ),
        ],
      ),
    );
  }
}

/// Big icon in a soft tinted circle, bottom right of a summary card.
class _CardBadge extends StatelessWidget {
  const _CardBadge({required this.icon, required this.color});
  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 52,
      height: 52,
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        shape: BoxShape.circle,
      ),
      child: Icon(icon, size: 28, color: color),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({required this.icon, required this.text});
  final IconData icon;
  final String text;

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
          Icon(icon, size: 14, color: DashColors.muted),
          const SizedBox(width: 6),
          Text(
            text,
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }
}

// --------------------------------------------------------------- broadcast

class _BroadcastPage extends StatefulWidget {
  const _BroadcastPage({required this.user});
  final AppUser user;

  @override
  State<_BroadcastPage> createState() => _BroadcastPageState();
}

class _BroadcastPageState extends State<_BroadcastPage> {
  final _titleCtrl = TextEditingController();
  final _msgCtrl = TextEditingController();
  String _priority = 'info';
  bool _sending = false;

  @override
  void dispose() {
    _titleCtrl.dispose();
    _msgCtrl.dispose();
    super.dispose();
  }

  Future<void> _sendBroadcast() async {
    final title = _titleCtrl.text.trim();
    final msg = _msgCtrl.text.trim();
    if (title.isEmpty || msg.isEmpty) return;

    setState(() => _sending = true);
    try {
      await FirebaseFirestore.instance.collection('announcements').add({
        'title': title,
        'message': msg,
        'priority': _priority,
        'senderName':
            widget.user.name.isEmpty ? 'BusSejiwa Admin' : widget.user.name,
        'createdAt': FieldValue.serverTimestamp(),
      });

      _titleCtrl.clear();
      _msgCtrl.clear();
      if (!mounted) return;
      setState(() {
        _sending = false;
        _priority = 'info';
      });

      // Pop-out success window
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          icon: const Icon(
            Icons.check_circle_rounded,
            color: DashColors.emerald,
            size: 48,
          ),
          title: const Text('Broadcast Sent!'),
          content: Text(
            'Your announcement "$title" has been delivered live to all passengers.',
            textAlign: TextAlign.center,
          ),
          actionsAlignment: MainAxisAlignment.center,
          actions: [
            FilledButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Done'),
            ),
          ],
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _sending = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to send broadcast: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('New Passenger Announcement',
                      style: dashDisplay(size: 16)),
                  const SizedBox(height: 14),
                  TextField(
                    controller: _titleCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Title (e.g. Heavy Rain Advisory)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _msgCtrl,
                    maxLines: 3,
                    decoration: const InputDecoration(
                      labelText: 'Message to all passengers',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 14),
                  const Text(
                    'Priority',
                    style:
                        TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final p in const ['info', 'warning', 'urgent'])
                        ChoiceChip(
                          label: Text(p.toUpperCase()),
                          selected: _priority == p,
                          onSelected: (_) => setState(() => _priority = p),
                        ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  FilledButton.icon(
                    onPressed: _sending ? null : _sendBroadcast,
                    icon: const Icon(Icons.campaign_rounded, size: 18),
                    label: Text(_sending ? 'Sending...' : 'Send Broadcast'),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 22),
          Text('Recent Broadcasts', style: dashDisplay(size: 16)),
          const SizedBox(height: 10),
          StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: FirebaseFirestore.instance
                .collection('announcements')
                .orderBy('createdAt', descending: true)
                .limit(15)
                .snapshots(),
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting) {
                return const Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(child: CircularProgressIndicator()),
                );
              }
              final docs = snapshot.data?.docs ?? [];
              if (docs.isEmpty) {
                return const Text(
                  'No broadcasts sent yet.',
                  style: TextStyle(color: DashColors.muted),
                );
              }
              return Column(
                children: [
                  for (final doc in docs) ...[
                    Card(
                      child: ListTile(
                        leading: const Icon(Icons.campaign_outlined,
                            color: DashColors.green),
                        title: Text(
                          (doc.data()['title'] as String?) ?? 'Notice',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        subtitle: Text((doc.data()['message'] as String?) ?? ''),
                        trailing: IconButton(
                          tooltip: 'Delete',
                          icon: const Icon(Icons.delete_outline,
                              color: DashColors.muted),
                          onPressed: () => doc.reference.delete(),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                  ],
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

