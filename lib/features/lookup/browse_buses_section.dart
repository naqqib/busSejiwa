import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:material_ui/material_ui.dart';
import '../../core/models/models.dart';

class BrowseBusesSection extends StatefulWidget {
  final void Function(Bus bus) onSelectBus;

  const BrowseBusesSection({super.key, required this.onSelectBus});

  @override
  State<BrowseBusesSection> createState() => _BrowseBusesSectionState();
}

class _BrowseBusesSectionState extends State<BrowseBusesSection> {
  static const _filters = [
    'All',
    'Rapid Penang',
    'Rapid KL',
    'BAS.MY Johor',
    'Express',
  ];

  String _selected = 'All';

  Query<Map<String, dynamic>> _buildQuery() {
    final col = FirebaseFirestore.instance.collection('buses');
    switch (_selected) {
      case 'Rapid Penang':
        return col.where('operatorId', isEqualTo: 'op_rapid_penang').limit(12);
      case 'Rapid KL':
        return col.where('operatorId', isEqualTo: 'op_rapid_kl').limit(12);
      case 'BAS.MY Johor':
        return col.where('operatorId', isEqualTo: 'op_mybas_johor').limit(12);
      case 'Express':
        return col.where('busType', isEqualTo: 'express').limit(12);
      default:
        return col.limit(12);
    }
  }


  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Browse Malaysian Buses',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w800,
            color: Color(0xFF0B2E26),
          ),
        ),
        const SizedBox(height: 10),
        SizedBox(
          height: 38,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: _filters.length,
            separatorBuilder: (_, _) => const SizedBox(width: 8),
            itemBuilder: (context, index) {
              final label = _filters[index];
              final isSelected = label == _selected;
              return ChoiceChip(
                label: Text(label),
                selected: isSelected,
                onSelected: (_) => setState(() => _selected = label),
                selectedColor: const Color(0xFF1F6E5C),
                backgroundColor: const Color(0xFFEAF4F1),
                labelStyle: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: isSelected ? Colors.white : const Color(0xFF1F6E5C),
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
        StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: _buildQuery().snapshots(),
          builder: (context, snapshot) {
            if (snapshot.connectionState == ConnectionState.waiting) {
              return const Padding(
                padding: EdgeInsets.symmetric(vertical: 20),
                child: Center(child: CircularProgressIndicator()),
              );
            }
            if (snapshot.hasError) {
              return const Text('Unable to load buses right now.');
            }

            final buses = (snapshot.data?.docs ?? [])
                .map(Bus.fromDoc)
                .toList();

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
              separatorBuilder: (_, _) => const SizedBox(height: 10),
              itemBuilder: (context, index) {
                final bus = buses[index];
                return InkWell(
                  borderRadius: BorderRadius.circular(16),
                  onTap: () => widget.onSelectBus(bus),
                  child: Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: const Color(0xFFE0EFEA)),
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
                            color: Color(0xFF1F6E5C),
                            size: 20,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                bus.plateNumber,
                                style: const TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w800,
                                  color: Color(0xFF0B2E26),
                                ),
                              ),
                              const SizedBox(height: 2),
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
                        const Icon(
                          Icons.chevron_right_rounded,
                          color: Color(0xFF5F7A72),
                        ),
                      ],
                    ),
                  ),
                );
              },
            );
          },
        ),
      ],
    );
  }
}
