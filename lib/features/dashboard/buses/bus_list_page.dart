import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../../core/models/models.dart';
import '../../rating/rating_service.dart';
import '../dashboard_service.dart';
import '../live_monitoring/live_monitoring_page.dart' show ScoreBadge, busTypeLabel;
import '../theme/dashboard_theme.dart';

/// Bus list: every bus in the dataset (data.gov.my + our 3 demo buses),
/// used or not. Each bus has its own QR (it holds the bus ID), open it from
/// the QR button to print and stick inside that bus.
class BusListPage extends StatefulWidget {
  const BusListPage({super.key, required this.user});
  final AppUser user;

  @override
  State<BusListPage> createState() => _BusListPageState();
}

enum _Source { all, demo }

class _BusListPageState extends State<BusListPage> {
  late final Stream<List<Bus>> _buses = DashboardService().streamAllBuses();
  late final Stream<List<Rating>> _ratings = RatingService().streamAllRatings();

  String _query = '';
  String? _operator; // null = all operators
  _Source _source = _Source.all;
  bool _inUseOnly = false;
  int _page = 0;

  static const _pageSize = 25;

  /// our demo buses use ids like demo_bus_01, the rest are from data.gov.my
  static bool isDemo(Bus b) => b.id.startsWith('demo_bus_');

  bool _canSee(Bus b) =>
      widget.user.isAdmin || b.operatorId == widget.user.operatorId;

  void _set(VoidCallback change) => setState(() {
        change();
        _page = 0; // back to page 1 when a filter changes
      });

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<Bus>>(
      stream: _buses,
      builder: (context, busSnap) => StreamBuilder<List<Rating>>(
        stream: _ratings,
        builder: (context, rSnap) {
          if (busSnap.hasError) {
            return Center(child: Text('Could not load buses:\n${busSnap.error}'));
          }
          final allBuses = busSnap.data;
          if (allBuses == null) {
            return const Center(child: CircularProgressIndicator());
          }
          final ratingById = <String, Rating>{
            for (final r in rSnap.data ?? const <Rating>[]) r.busId: r,
          };
          bool inUse(Bus b) => (ratingById[b.id]?.tripsCounted ?? 0) > 0;

          final all = allBuses.where(_canSee).toList();
          final demoCount = all.where(isDemo).length;
          final operators = <String>{
            for (final b in all)
              if (b.operatorName.isNotEmpty) b.operatorName,
          }.toList()
            ..sort();

          final q = _query.trim().toLowerCase();
          final rows = all.where((b) {
            if (_source == _Source.demo && !isDemo(b)) return false;
            if (_operator != null && b.operatorName != _operator) return false;
            if (_inUseOnly && !inUse(b)) return false;
            if (q.isEmpty) return true;
            return b.plateNumber.toLowerCase().contains(q) ||
                b.id.toLowerCase().contains(q) ||
                b.route.toLowerCase().contains(q);
          }).toList()
            // demo first, then in use, then by plate
            ..sort((a, b) {
              if (isDemo(a) != isDemo(b)) return isDemo(a) ? -1 : 1;
              if (inUse(a) != inUse(b)) return inUse(a) ? -1 : 1;
              return a.plateNumber.compareTo(b.plateNumber);
            });

          final pages = rows.isEmpty ? 1 : (rows.length + _pageSize - 1) ~/ _pageSize;
          final page = _page >= pages ? pages - 1 : _page;
          final shown = rows.skip(page * _pageSize).take(_pageSize).toList();

          return ListView(
            padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
            children: [
              // filters
              Wrap(
                spacing: 12,
                runSpacing: 10,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SizedBox(
                    width: 280,
                    child: TextField(
                      decoration: const InputDecoration(
                        prefixIcon: Icon(Icons.search),
                        hintText: 'Search plate or route',
                        isDense: true,
                      ),
                      onChanged: (v) => _set(() => _query = v),
                    ),
                  ),
                  for (final s in _Source.values)
                    ChoiceChip(
                      label: Text(switch (s) {
                        _Source.all => 'All (${all.length})',
                        _Source.demo => 'Demo ($demoCount)',
                      }),
                      selected: _source == s,
                      onSelected: (_) => _set(() => _source = s),
                    ),
                  DropdownButton<String>(
                    value: _operator,
                    hint: const Text('All operators'),
                    underline: const SizedBox(),
                    items: [
                      const DropdownMenuItem<String>(
                          value: '', child: Text('All operators')),
                      for (final o in operators)
                        DropdownMenuItem<String>(value: o, child: Text(o)),
                    ],
                    onChanged: (v) =>
                        _set(() => _operator = (v == null || v.isEmpty) ? null : v),
                  ),
                  FilterChip(
                    label: const Text('In use only'),
                    selected: _inUseOnly,
                    onSelected: (v) => _set(() => _inUseOnly = v),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Card(
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    const _HeaderRow(),
                    const Divider(height: 1),
                    if (shown.isEmpty)
                      const Padding(
                        padding: EdgeInsets.all(32),
                        child: Text('No bus matches.',
                            style: TextStyle(color: DashColors.muted)),
                      )
                    else
                      for (final b in shown) ...[
                        _BusRow(
                          bus: b,
                          rating: ratingById[b.id],
                          inUse: inUse(b),
                          demo: isDemo(b),
                          onQr: () => _showQr(context, b),
                        ),
                        const Divider(height: 1),
                      ],
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Text(
                    rows.isEmpty
                        ? ''
                        : '${page * _pageSize + 1}–${page * _pageSize + shown.length} of ${rows.length} buses',
                    style: const TextStyle(color: DashColors.muted, fontSize: 12.5),
                  ),
                  const Spacer(),
                  IconButton(
                    tooltip: 'Previous',
                    onPressed: page > 0 ? () => setState(() => _page = page - 1) : null,
                    icon: const Icon(Icons.chevron_left),
                  ),
                  Text('${page + 1} / $pages'),
                  IconButton(
                    tooltip: 'Next',
                    onPressed: page < pages - 1
                        ? () => setState(() => _page = page + 1)
                        : null,
                    icon: const Icon(Icons.chevron_right),
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }

  /// big QR to print or screenshot
  void _showQr(BuildContext context, Bus b) {
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(b.plateNumber),
        content: SizedBox(
          width: 280,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('${busTypeLabel(b.busType)} · ${b.operatorName}',
                  textAlign: TextAlign.center),
              const SizedBox(height: 12),
              SizedBox(
                width: 240,
                height: 240,
                child: QrImageView(
                  data: b.id,
                  size: 240,
                  eyeStyle: const QrEyeStyle(
                    eyeShape: QrEyeShape.square,
                    color: DashColors.greenDark,
                  ),
                  dataModuleStyle: const QrDataModuleStyle(
                    dataModuleShape: QrDataModuleShape.square,
                    color: DashColors.greenDark,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Text('Bus ID: ${b.id}',
                  style: const TextStyle(fontWeight: FontWeight.w600)),
              const Text('Print and stick inside the bus.',
                  style: TextStyle(color: DashColors.muted, fontSize: 12)),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: b.id));
              ScaffoldMessenger.of(context)
                  .showSnackBar(SnackBar(content: Text('Copied ${b.id}')));
            },
            child: const Text('Copy ID'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }
}

// column widths shared by header and rows (flex)
const _cols = [2, 3, 2, 4, 1, 2, 2, 1];

class _HeaderRow extends StatelessWidget {
  const _HeaderRow();

  @override
  Widget build(BuildContext context) {
    const labels = [
      'Plate', 'Operator', 'Type', 'Route', 'Score', 'Status', 'Source', 'QR',
    ];
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          for (var i = 0; i < labels.length; i++)
            Expanded(
              flex: _cols[i],
              child: Text(labels[i],
                  style: const TextStyle(
                      fontSize: 12, color: DashColors.muted)),
            ),
        ],
      ),
    );
  }
}

class _BusRow extends StatelessWidget {
  const _BusRow({
    required this.bus,
    required this.rating,
    required this.inUse,
    required this.demo,
    required this.onQr,
  });

  final Bus bus;
  final Rating? rating;
  final bool inUse;
  final bool demo;
  final VoidCallback onQr;

  Widget _cell(int i, Widget child) =>
      Expanded(flex: _cols[i], child: Align(alignment: Alignment.centerLeft, child: child));

  @override
  Widget build(BuildContext context) {
    Text t(String s, {bool bold = false}) => Text(
          s,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 13,
            fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
          ),
        );

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Row(
        children: [
          _cell(0, t(bus.plateNumber, bold: true)),
          _cell(1, t(bus.operatorName)),
          _cell(2, t(busTypeLabel(bus.busType))),
          _cell(3, t(bus.route)),
          _cell(4, ScoreBadge(rating: rating)),
          _cell(5, _Pill(
            text: inUse ? 'In use' : 'Not used yet',
            color: inUse ? DashColors.emerald : DashColors.muted,
          )),
          _cell(6, _Pill(
            text: demo ? 'Demo' : 'data.gov.my',
            color: demo ? DashColors.amber : DashColors.green,
          )),
          _cell(7, IconButton(
            tooltip: 'Show QR',
            icon: const Icon(Icons.qr_code_2_rounded),
            onPressed: onQr,
          )),
        ],
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.text, required this.color});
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
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(color: color, fontSize: 11.5, fontWeight: FontWeight.w700),
      ),
    );
  }
}