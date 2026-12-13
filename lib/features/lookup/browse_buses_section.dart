import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/models.dart';
import '../../core/widgets/liquid_glass.dart';

/// Shared active-status helper (no changes needed in bus.dart).
extension BusActivityX on Bus {
  /// GitHub Actions syncs every 30 min; 45 min gives a safe 15-min grace window.
  static const Duration activeWindow = Duration(minutes: 45);

  bool get isActive {
    if (lastSeenAt == null) return false;
    return DateTime.now().difference(lastSeenAt!) <= activeWindow;
  }

  String get lastSeenLabel {
    if (lastSeenAt == null) return 'No live feed';
    final diff = DateTime.now().difference(lastSeenAt!);
    if (diff.inMinutes < 1) return 'Just now';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    return '${diff.inDays}d ago';
  }
}

class BrowseBusesSection extends StatefulWidget {
  final void Function(Bus bus) onSelectBus;
  final ValueNotifier<String>? categoryNotifier;

  const BrowseBusesSection({
    super.key,
    required this.onSelectBus,
    this.categoryNotifier,
  });

  @override
  State<BrowseBusesSection> createState() => _BrowseBusesSectionState();
}

class _BrowseBusesSectionState extends State<BrowseBusesSection> {
  static const _filters = [
    'All',
    'Express',
    'City Bus',
    'Rapid Penang',
    'Rapid KL',
    'BAS.MY Johor',
  ];

  String _selected = 'All';

  @override
  void initState() {
    super.initState();
    final initial = widget.categoryNotifier?.value;
    if (initial != null && _filters.contains(initial)) {
      _selected = initial;
    }
    widget.categoryNotifier?.addListener(_onExternalCategoryChanged);
  }

  @override
  void didUpdateWidget(covariant BrowseBusesSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.categoryNotifier != widget.categoryNotifier) {
      oldWidget.categoryNotifier?.removeListener(_onExternalCategoryChanged);
      widget.categoryNotifier?.addListener(_onExternalCategoryChanged);
      _onExternalCategoryChanged();
    }
  }

  @override
  void dispose() {
    widget.categoryNotifier?.removeListener(_onExternalCategoryChanged);
    super.dispose();
  }

  void _onExternalCategoryChanged() {
    final next = widget.categoryNotifier?.value;
    if (next != null &&
        _filters.contains(next) &&
        next != _selected &&
        mounted) {
      setState(() => _selected = next);
    }
  }

  Query<Map<String, dynamic>> _buildQuery(String category, {int limit = 12}) {
    final col = FirebaseFirestore.instance.collection('buses');
    switch (category) {
      case 'Express':
        return col
            .where('busType', whereIn: ['express', 'charter'])
            .limit(limit);
      case 'City Bus':
        return col.orderBy('lastSeenAt', descending: true).limit(limit * 3);
      case 'Rapid Penang':
        return col
            .where('operatorId', isEqualTo: 'op_rapid_penang')
            .limit(limit);
      case 'Rapid KL':
        return col.where('operatorId', isEqualTo: 'op_rapid_kl').limit(limit);
      case 'BAS.MY Johor':
        return col
            .where('operatorId', isEqualTo: 'op_mybas_johor')
            .limit(limit);
      default:
        return col.orderBy('lastSeenAt', descending: true).limit(limit);
    }
  }

  /// Opens the frosted Liquid Glass overlay window showing Active vs Not Active buses by category.
  void _openFleetStatusOverlay(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _FleetStatusOverlay(
        initialCategory: _selected,
        filters: _filters,
        queryBuilder: (cat) => _buildQuery(cat, limit: 80),
        onSelectBus: (bus) {
          Navigator.pop(context); // Close overlay first
          widget.onSelectBus(bus);
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Section Header + Overlay Trigger Button
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text(
              'Browse Malaysian Buses',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w800,
                color: EmeraldPalette.deep,
              ),
            ),
            InkWell(
              borderRadius: BorderRadius.circular(99),
              onTap: () => _openFleetStatusOverlay(context),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 11,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: EmeraldPalette.deep,
                  borderRadius: BorderRadius.circular(99),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.sensors_rounded,
                      size: 14,
                      color: EmeraldPalette.mint,
                    ),
                    SizedBox(width: 5),
                    Text(
                      'Live Status',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),

        // Category Filter Chips
        SizedBox(
          height: 38,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: _filters.length,
            separatorBuilder: (_, __) => const SizedBox(width: 8),
            itemBuilder: (context, index) {
              final label = _filters[index];
              final isSelected = label == _selected;
              return ChoiceChip(
                label: Text(label),
                selected: isSelected,
                onSelected: (_) {
                  setState(() => _selected = label);
                  widget.categoryNotifier?.value = label;
                },
                selectedColor: EmeraldPalette.teal,
                backgroundColor: Colors.white.withValues(alpha: 0.72),
                labelStyle: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: isSelected ? Colors.white : EmeraldPalette.teal,
                ),
                side: BorderSide(
                  color: isSelected
                      ? Colors.transparent
                      : EmeraldPalette.teal.withValues(alpha: 0.18),
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(20),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 12),

        // Inline Preview List (Active sorted first)
        StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: _buildQuery(_selected, limit: 12).snapshots(),
          builder: (context, snapshot) {
            if (snapshot.connectionState == ConnectionState.waiting) {
              return const Padding(
                padding: EdgeInsets.symmetric(vertical: 20),
                child: Center(
                  child: CircularProgressIndicator(color: EmeraldPalette.teal),
                ),
              );
            }
            if (snapshot.hasError) {
              return const Text('Unable to load buses right now.');
            }

            final rawDocs = snapshot.data?.docs ?? [];
            final docs = _selected == 'City Bus'
                ? rawDocs
                      .where((d) => (d.data()['busType'] ?? '') == 'stage')
                      .take(12)
                      .toList()
                : rawDocs;

            final buses = docs.map(Bus.fromDoc).toList()
              ..sort((a, b) {
                if (a.isActive != b.isActive) return a.isActive ? -1 : 1;
                final aTime =
                    a.lastSeenAt ?? DateTime.fromMillisecondsSinceEpoch(0);
                final bTime =
                    b.lastSeenAt ?? DateTime.fromMillisecondsSinceEpoch(0);
                return bTime.compareTo(aTime);
              });

            if (buses.isEmpty) {
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 16),
                child: Text(
                  'No buses found for $_selected.',
                  style: const TextStyle(color: Color(0xFF5F7A72)),
                ),
              );
            }

            final activeCount = buses.where((b) => b.isActive).length;
            final inactiveCount = buses.length - activeCount;

            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Quick Active vs Not Active Summary Bar (tapping pops overlay)
                GestureDetector(
                  onTap: () => _openFleetStatusOverlay(context),
                  child: LiquidGlassContainer(
                    borderRadius: 16,
                    blurSigma: 10,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    child: Row(
                      children: [
                        _StatusCountPill(
                          label: '$activeCount Active',
                          color: EmeraldPalette.emerald,
                        ),
                        const SizedBox(width: 8),
                        _StatusCountPill(
                          label: '$inactiveCount Not Active',
                          color: const Color(0xFF64748B),
                        ),
                        const Spacer(),
                        const Text(
                          'Expand',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: EmeraldPalette.teal,
                          ),
                        ),
                        const Icon(
                          Icons.open_in_full_rounded,
                          size: 14,
                          color: EmeraldPalette.teal,
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 10),

                ListView.separated(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: buses.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 10),
                  itemBuilder: (context, index) => _BusListTile(
                    bus: buses[index],
                    onTap: () => widget.onSelectBus(buses[index]),
                  ),
                ),
              ],
            );
          },
        ),
      ],
    );
  }
}

/// Frosted Liquid Glass Overlay Window showing categorized Active & Not Active buses.
class _FleetStatusOverlay extends StatefulWidget {
  final String initialCategory;
  final List<String> filters;
  final Query<Map<String, dynamic>> Function(String category) queryBuilder;
  final void Function(Bus bus) onSelectBus;

  const _FleetStatusOverlay({
    required this.initialCategory,
    required this.filters,
    required this.queryBuilder,
    required this.onSelectBus,
  });

  @override
  State<_FleetStatusOverlay> createState() => _FleetStatusOverlayState();
}

enum _StatusFilter { all, active, inactive }

class _FleetStatusOverlayState extends State<_FleetStatusOverlay> {
  late String _category;
  _StatusFilter _statusFilter = _StatusFilter.all;

  @override
  void initState() {
    super.initState();
    _category = widget.initialCategory;
  }

  /// Pull-to-refresh: pings Firestore server and recalculates relative timestamps & Active badges.
  Future<void> _handleRefresh() async {
    try {
      await FirebaseFirestore.instance
          .collection('buses')
          .limit(1)
          .get(const GetOptions(source: Source.server));
    } catch (_) {
      // Offline fallback — still allow local timestamp recalculation
    }
    if (mounted) {
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final height = MediaQuery.of(context).size.height * 0.84;

    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
      child: SizedBox(
        height: height,
        child: LiquidGlassContainer(
          borderRadius: 28,
          blurSigma: 22,
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Drag Handle
              Center(
                child: Container(
                  width: 42,
                  height: 4,
                  decoration: BoxDecoration(
                    color: EmeraldPalette.teal.withValues(alpha: 0.25),
                    borderRadius: BorderRadius.circular(99),
                  ),
                ),
              ),
              const SizedBox(height: 12),

              // Overlay Header
              Row(
                children: [
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Malaysian Bus Live Status',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                            color: EmeraldPalette.deep,
                          ),
                        ),
                        SizedBox(height: 2),
                        Text(
                          'Active = GPS telemetry received in the last 45 min',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: Color(0xFF5F7A72),
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(
                      Icons.close_rounded,
                      color: EmeraldPalette.deep,
                    ),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
              const SizedBox(height: 12),

              // Category Chips inside Overlay
              SizedBox(
                height: 36,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: widget.filters.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 8),
                  itemBuilder: (context, index) {
                    final label = widget.filters[index];
                    final isSelected = label == _category;
                    return ChoiceChip(
                      label: Text(label),
                      selected: isSelected,
                      onSelected: (_) => setState(() => _category = label),
                      selectedColor: EmeraldPalette.teal,
                      backgroundColor: Colors.white.withValues(alpha: 0.78),
                      labelStyle: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: isSelected ? Colors.white : EmeraldPalette.teal,
                      ),
                      side: BorderSide.none,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(20),
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 10),

              // Status Segmented Filter (All / Active / Not Active)
              Row(
                children: [
                  _statusTab('All', _StatusFilter.all),
                  const SizedBox(width: 8),
                  _statusTab('Active', _StatusFilter.active),
                  const SizedBox(width: 8),
                  _statusTab('Not Active', _StatusFilter.inactive),
                ],
              ),
              const SizedBox(height: 12),

              // Categorized Active & Not Active Bus List with Pull-to-Refresh
              Expanded(
                child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                  stream: widget.queryBuilder(_category).snapshots(),
                  builder: (context, snapshot) {
                    if (snapshot.connectionState == ConnectionState.waiting) {
                      return const Center(
                        child: CircularProgressIndicator(
                          color: EmeraldPalette.teal,
                        ),
                      );
                    }
                    if (snapshot.hasError) {
                      return const Center(
                        child: Text('Unable to load live bus status.'),
                      );
                    }

                    final rawDocs = snapshot.data?.docs ?? [];
                    final docs = _category == 'City Bus'
                        ? rawDocs
                              .where(
                                (d) => (d.data()['busType'] ?? '') == 'stage',
                              )
                              .take(80)
                              .toList()
                        : rawDocs;

                    final allBuses = docs.map(Bus.fromDoc).toList();

                    final activeBuses =
                        allBuses.where((b) => b.isActive).toList()..sort(
                          (a, b) => b.lastSeenAt!.compareTo(a.lastSeenAt!),
                        );

                    final inactiveBuses =
                        allBuses.where((b) => !b.isActive).toList()..sort(
                          (a, b) => a.plateNumber.compareTo(b.plateNumber),
                        );

                    final showActive =
                        _statusFilter == _StatusFilter.all ||
                        _statusFilter == _StatusFilter.active;
                    final showInactive =
                        _statusFilter == _StatusFilter.all ||
                        _statusFilter == _StatusFilter.inactive;

                    return RefreshIndicator(
                      color: const Color(0xFF059669),
                      backgroundColor: Colors.white,
                      onRefresh: _handleRefresh,
                      child: allBuses.isEmpty
                          ? ListView(
                              physics: const AlwaysScrollableScrollPhysics(),
                              children: [
                                SizedBox(height: height * 0.22),
                                Center(
                                  child: Text(
                                    'No buses found in $_category.',
                                    style: const TextStyle(
                                      color: Color(0xFF5F7A72),
                                    ),
                                  ),
                                ),
                              ],
                            )
                          : ListView(
                              physics: const AlwaysScrollableScrollPhysics(),
                              children: [
                                if (showActive) ...[
                                  _SectionHeader(
                                    title: 'Currently Active',
                                    count: activeBuses.length,
                                    color: EmeraldPalette.emerald,
                                  ),
                                  const SizedBox(height: 8),
                                  if (activeBuses.isEmpty)
                                    const _EmptyStatusNotice(
                                      message: 'No active buses reported in this category right now.',
                                    )
                                  else
                                    ...activeBuses.map(
                                      (bus) => Padding(
                                        padding: const EdgeInsets.only(
                                          bottom: 10,
                                        ),
                                        child: _BusListTile(
                                          bus: bus,
                                          onTap: () => widget.onSelectBus(bus),
                                        ),
                                      ),
                                    ),
                                  const SizedBox(height: 10),
                                ],
                                if (showInactive) ...[
                                  _SectionHeader(
                                    title: 'Currently Not Active',
                                    count: inactiveBuses.length,
                                    color: const Color(0xFF64748B),
                                  ),
                                  const SizedBox(height: 8),
                                  if (inactiveBuses.isEmpty)
                                    const _EmptyStatusNotice(
                                      message: 'All buses in this category are currently active.',
                                    )
                                  else
                                    ...inactiveBuses.map(
                                      (bus) => Padding(
                                        padding: const EdgeInsets.only(
                                          bottom: 10,
                                        ),
                                        child: _BusListTile(
                                          bus: bus,
                                          onTap: () => widget.onSelectBus(bus),
                                        ),
                                      ),
                                    ),
                                ],
                              ],
                            ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _statusTab(String label, _StatusFilter value) {
    final selected = _statusFilter == value;
    return Expanded(
      child: GestureDetector(
        onTap: () => setState(() => _statusFilter = value),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            color: selected
                ? EmeraldPalette.deep
                : Colors.white.withValues(alpha: 0.65),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: selected
                  ? Colors.transparent
                  : EmeraldPalette.teal.withValues(alpha: 0.16),
            ),
          ),
          alignment: Alignment.center,
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: selected ? Colors.white : EmeraldPalette.deep,
            ),
          ),
        ),
      ),
    );
  }
}

class _BusListTile extends StatelessWidget {
  final Bus bus;
  final VoidCallback onTap;

  const _BusListTile({required this.bus, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final active = bus.isActive;
    final statusColor = active
        ? EmeraldPalette.emerald
        : const Color(0xFF64748B);

    return RepaintBoundary(
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: active ? 0.88 : 0.64),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: active
                  ? EmeraldPalette.emerald.withValues(alpha: 0.30)
                  : const Color(0xFFD5E3DF),
            ),
          ),
          child: Row(
            children: [
              // Bus Icon with Status Dot
              Stack(
                clipBehavior: Clip.none,
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: active
                          ? const Color(0xFFE6F7F1)
                          : const Color(0xFFEFF3F2),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(
                      Icons.directions_bus_rounded,
                      color: active
                          ? EmeraldPalette.teal
                          : const Color(0xFF64748B),
                      size: 20,
                    ),
                  ),
                  Positioned(
                    right: -2,
                    top: -2,
                    child: Container(
                      width: 10,
                      height: 10,
                      decoration: BoxDecoration(
                        color: statusColor,
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white, width: 1.8),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(width: 12),

              // Plate, Operator, Route & Telemetry Info
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          bus.plateNumber,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                            color: active
                                ? EmeraldPalette.deep
                                : const Color(0xFF475569),
                          ),
                        ),
                        const SizedBox(width: 8),
                        _StatusCountPill(
                          label: active ? 'Active' : 'Not Active',
                          color: statusColor,
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '${bus.operatorName} • ${bus.route}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        color: Color(0xFF5F7A72),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      active && bus.lastSpeedKmh != null
                          ? '${bus.lastSpeedKmh!.toStringAsFixed(0)} km/h • ${bus.lastSeenLabel}'
                          : 'Last seen: ${bus.lastSeenLabel}',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: active
                            ? EmeraldPalette.teal
                            : const Color(0xFF64748B),
                      ),
                    ),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right_rounded, color: Color(0xFF5F7A72)),
            ],
          ),
        ),
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  final String title;
  final int count;
  final Color color;

  const _SectionHeader({
    required this.title,
    required this.count,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 8),
        Text(
          title,
          style: const TextStyle(
            fontSize: 13.5,
            fontWeight: FontWeight.w800,
            color: EmeraldPalette.deep,
          ),
        ),
        const SizedBox(width: 6),
        Text(
          '($count)',
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
            color: color,
          ),
        ),
      ],
    );
  }
}

class _StatusCountPill extends StatelessWidget {
  final String label;
  final Color color;

  const _StatusCountPill({required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(99),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 5),
          Text(
            label,
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyStatusNotice extends StatelessWidget {
  final String message;

  const _EmptyStatusNotice({required this.message});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Text(
        message,
        style: const TextStyle(
          fontSize: 12.5,
          fontStyle: FontStyle.italic,
          color: Color(0xFF5F7A72),
        ),
      ),
    );
  }
}
