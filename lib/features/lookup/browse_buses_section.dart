import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/models.dart';
import '../../core/widgets/liquid_glass.dart';

/// Browse list on the passenger home screen: filter by category, tap a bus
/// to open its profile. Live / not live is only shown on the admin dashboard.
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
        return col.where('busType', isEqualTo: 'stage').limit(limit);
      case 'Rapid Penang':
        return col
            .where('operatorId', isEqualTo: 'op_rapid_penang')
            .limit(limit);
      case 'Rapid KL':
        return col.where('operatorId', isEqualTo: 'op_rapid_kl').limit(limit);
      default:
        return col.limit(limit);
    }
  }

  void _openAllBuses(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _AllBusesSheet(
        initialCategory: _selected,
        filters: _filters,
        queryBuilder: (cat) => _buildQuery(cat, limit: 80),
        onSelectBus: (bus) {
          Navigator.pop(context);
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
              onTap: () => _openAllBuses(context),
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
                      Icons.list_rounded,
                      size: 14,
                      color: EmeraldPalette.mint,
                    ),
                    SizedBox(width: 5),
                    Text(
                      'See all',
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
        StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: _buildQuery(_selected).snapshots(),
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
            final buses = (snapshot.data?.docs ?? [])
                .map(Bus.fromDoc)
                .toList()
              ..sort((a, b) => a.plateNumber.compareTo(b.plateNumber));

            if (buses.isEmpty) {
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 16),
                child: Text(
                  'No buses found for $_selected.',
                  style: const TextStyle(color: Color(0xFF5F7A72)),
                ),
              );
            }

            return ListView.separated(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: buses.length,
              separatorBuilder: (_, __) => const SizedBox(height: 10),
              itemBuilder: (context, index) => _BusListTile(
                bus: buses[index],
                onTap: () => widget.onSelectBus(buses[index]),
              ),
            );
          },
        ),
      ],
    );
  }
}

/// Bottom sheet with every bus in a category.
class _AllBusesSheet extends StatefulWidget {
  final String initialCategory;
  final List<String> filters;
  final Query<Map<String, dynamic>> Function(String category) queryBuilder;
  final void Function(Bus bus) onSelectBus;

  const _AllBusesSheet({
    required this.initialCategory,
    required this.filters,
    required this.queryBuilder,
    required this.onSelectBus,
  });

  @override
  State<_AllBusesSheet> createState() => _AllBusesSheetState();
}

class _AllBusesSheetState extends State<_AllBusesSheet> {
  late String _category = widget.initialCategory;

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
              Row(
                children: [
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'All Buses',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                            color: EmeraldPalette.deep,
                          ),
                        ),
                        SizedBox(height: 2),
                        Text(
                          'Tap a bus to see its safety score before you board',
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
              const SizedBox(height: 12),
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
                        child: Text('Unable to load buses right now.'),
                      );
                    }
                    final buses = (snapshot.data?.docs ?? [])
                        .map(Bus.fromDoc)
                        .toList()
                      ..sort((a, b) => a.plateNumber.compareTo(b.plateNumber));
                    if (buses.isEmpty) {
                      return Center(
                        child: Text(
                          'No buses found in $_category.',
                          style: const TextStyle(color: Color(0xFF5F7A72)),
                        ),
                      );
                    }
                    return ListView.separated(
                      itemCount: buses.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 10),
                      itemBuilder: (_, i) => _BusListTile(
                        bus: buses[i],
                        onTap: () => widget.onSelectBus(buses[i]),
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
}

String _typeLabel(BusType t) {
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

class _BusListTile extends StatelessWidget {
  final Bus bus;
  final VoidCallback onTap;

  const _BusListTile({required this.bus, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.85),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: const Color(0xFFD5E3DF)),
          ),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: const Color(0xFFE6F7F1),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(
                  Icons.directions_bus_rounded,
                  color: EmeraldPalette.teal,
                  size: 20,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          bus.plateNumber,
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                            color: EmeraldPalette.deep,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: EmeraldPalette.teal.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(99),
                          ),
                          child: Text(
                            _typeLabel(bus.busType),
                            style: const TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              color: EmeraldPalette.teal,
                            ),
                          ),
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