import 'package:material_ui/material_ui.dart';

import '../../../core/models/models.dart';
import '../coaching/coaching_report.dart';
import 'csv_export.dart';
import 'export_format.dart';
import 'file_download.dart';
import 'pdf_reports.dart';
import 'report_loader.dart';

/// Compliance Export (proposal 5.1): download violation logs and summaries
/// as CSV, and the compliance summary / one-bus coaching report as PDF.
/// Contains buses and operators only, no driver names.
class ExportPage extends StatefulWidget {
  const ExportPage({super.key, required this.user});
  final AppUser user;

  @override
  State<ExportPage> createState() => _ExportPageState();
}

class _ExportPageState extends State<ExportPage> {
  final _loader = ReportLoader();

  ReportData? _data;
  bool _loading = true;
  bool _busy = false;
  String? _error;

  int _days = 30;
  String? _operatorId; // admin only
  String? _busId; // for the one-bus PDF

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final data = await _loader.load(days: _days);
      if (!mounted) return;
      setState(() {
        _data = data;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '$e';
        _loading = false;
      });
    }
  }

  // ---------------------------------------------------------------- data

  List<BusReport> get _scoped {
    final data = _data;
    if (data == null) return const [];
    return data.reports.where((r) {
      final bus = r.bus;
      if (!widget.user.isAdmin) {
        return bus != null && bus.operatorId == widget.user.operatorId;
      }
      if (_operatorId != null) return bus?.operatorId == _operatorId;
      return true;
    }).toList();
  }

  String _scopeLabel(List<BusReport> scoped) {
    String nameOf(String id) {
      for (final r in _data?.reports ?? const <BusReport>[]) {
        if (r.bus?.operatorId == id && (r.bus?.operatorName ?? '').isNotEmpty) {
          return r.bus!.operatorName;
        }
      }
      return id;
    }

    if (!widget.user.isAdmin) return nameOf(widget.user.operatorId ?? '');
    if (_operatorId != null) return nameOf(_operatorId!);
    return 'All operators';
  }

  String _fileName(String kind, String ext) =>
      'bussejiwa_${kind}_${dateStamp(DateTime.now())}_${_days}d.$ext';

  Future<void> _run(String what, Future<String> Function() job) async {
    setState(() => _busy = true);
    try {
      final name = await job();
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('$what saved as $name')));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Export failed: $e')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<String> _saveCsv(String kind, String csv) async {
    final name = _fileName(kind, 'csv');
    await downloadFile(
      filename: name,
      bytes: csvBytes(csv),
      mimeType: 'text/csv;charset=utf-8',
    );
    return name;
  }

  Future<String> _savePdf(String kind, List<int> bytes) async {
    final name = _fileName(kind, 'pdf');
    await downloadFile(
      filename: name,
      bytes: bytes,
      mimeType: 'application/pdf',
    );
    return name;
  }

  // --------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return Center(child: Text('Could not load the export data:\n$_error'));
    }

    final data = _data!;
    final scoped = _scoped;
    final eventCount = scoped.fold<int>(0, (a, r) => a + r.total);
    final operatorCount = summarizeOperators(scoped).length;
    final sortedByPlate = [...scoped]..sort((a, b) => a.plate.compareTo(b.plate));
    final selectedId = sortedByPlate.any((r) => r.busId == _busId)
        ? _busId
        : (sortedByPlate.isEmpty ? null : sortedByPlate.first.busId);
    BusReport? selected;
    for (final r in sortedByPlate) {
      if (r.busId == selectedId) selected = r;
    }
    final hasData = scoped.isNotEmpty && !_busy;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _buildControls(),
        const SizedBox(height: 8),
        Text(
          '${scoped.length} bus(es), $operatorCount operator(s), '
          '$eventCount speeding event(s) in the last $_days days. '
          'Generated ${dateTimeStamp(data.generatedAt)}.',
        ),
        if (data.truncated)
          const Text(
            'The event limit (2000) was reached, so the oldest events in this '
            'period are not included.',
          ),
        const SizedBox(height: 4),
        Text(
          'Exports describe buses and operators, not individual drivers.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 16),
        _section(
          'CSV (opens in Excel or Google Sheets)',
          [
            _action(
              'Violation log',
              'Every event: time, bus, road, speed, limit, excess, severity, '
                  'location.',
              hasData && eventCount > 0,
              () => _run('Violation log', () async {
                return _saveCsv('violations', violationLogCsv(scoped));
              }),
            ),
            _action(
              'Bus summary',
              'One row per bus: score, tier, event counts, average and worst '
                  'excess.',
              hasData,
              () => _run('Bus summary', () async {
                return _saveCsv('bus_summary', busSummaryCsv(scoped, _days));
              }),
            ),
            _action(
              'Operator summary',
              'One row per operator: average score, events, severity counts.',
              hasData,
              () => _run('Operator summary', () async {
                return _saveCsv(
                  'operator_summary',
                  operatorSummaryCsv(scoped, _days),
                );
              }),
            ),
          ],
        ),
        const SizedBox(height: 16),
        _section(
          'PDF reports',
          [
            _action(
              'Compliance summary',
              'Overview, operator ranking, all buses and the buses that need '
                  'attention.',
              hasData,
              () => _run('Compliance summary', () async {
                final bytes = await PdfReports.complianceSummary(
                  reports: scoped,
                  days: _days,
                  generatedAt: DateTime.now(),
                  scopeLabel: _scopeLabel(scoped),
                );
                return _savePdf('compliance_summary', bytes);
              }),
            ),
            _busPdfAction(sortedByPlate, selectedId, selected, hasData),
          ],
        ),
      ],
    );
  }

  Widget _buildControls() {
    final operators = <String, String>{};
    for (final r in _data?.reports ?? const <BusReport>[]) {
      final b = r.bus;
      if (b != null && b.operatorId.isNotEmpty) {
        operators[b.operatorId] = b.operatorName;
      }
    }
    return Wrap(
      spacing: 12,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text('Compliance Export',
            style: Theme.of(context).textTheme.titleLarge),
        DropdownButton<int>(
          value: _days,
          items: const [
            DropdownMenuItem(value: 7, child: Text('Last 7 days')),
            DropdownMenuItem(value: 30, child: Text('Last 30 days')),
            DropdownMenuItem(value: 90, child: Text('Last 90 days')),
          ],
          onChanged: (d) {
            if (d == null) return;
            _days = d;
            _load();
          },
        ),
        if (widget.user.isAdmin)
          DropdownButton<String?>(
            value: operators.containsKey(_operatorId) ? _operatorId : null,
            items: [
              const DropdownMenuItem<String?>(
                value: null,
                child: Text('All operators'),
              ),
              for (final e in operators.entries)
                DropdownMenuItem<String?>(
                  value: e.key,
                  child: Text(e.value.isEmpty ? e.key : e.value),
                ),
            ],
            onChanged: (v) => setState(() {
              _operatorId = v;
              _busId = null;
            }),
          ),
        IconButton(
          tooltip: 'Reload from database',
          icon: const Icon(Icons.refresh),
          onPressed: _busy ? null : _load,
        ),
      ],
    );
  }

  Widget _section(String title, List<Widget> children) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            ...children,
          ],
        ),
      ),
    );
  }

  Widget _action(
    String title,
    String description,
    bool enabled,
    VoidCallback onPressed,
  ) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title,
                    style: const TextStyle(fontWeight: FontWeight.w600)),
                Text(description),
              ],
            ),
          ),
          const SizedBox(width: 12),
          FilledButton.icon(
            onPressed: enabled ? onPressed : null,
            icon: const Icon(Icons.download),
            label: const Text('Download'),
          ),
        ],
      ),
    );
  }

  Widget _busPdfAction(
    List<BusReport> buses,
    String? selectedId,
    BusReport? selected,
    bool hasData,
  ) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Coaching report (one bus)',
                    style: TextStyle(fontWeight: FontWeight.w600)),
                const Text(
                  'Score, severity, what costs points, when and where, and '
                  'recommendations.',
                ),
                const SizedBox(height: 6),
                if (buses.isNotEmpty)
                  DropdownButton<String>(
                    value: selectedId,
                    items: [
                      for (final r in buses)
                        DropdownMenuItem(
                          value: r.busId,
                          child: Text(
                            r.operatorName.isEmpty
                                ? r.plate
                                : '${r.plate} - ${r.operatorName}',
                          ),
                        ),
                    ],
                    onChanged: (v) => setState(() => _busId = v),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          FilledButton.icon(
            onPressed: hasData && selected != null
                ? () => _run('Coaching report', () async {
                      final bytes = await PdfReports.busCoachingReport(
                        report: selected,
                        days: _days,
                        generatedAt: DateTime.now(),
                      );
                      final plate = selected.plate
                          .toLowerCase()
                          .replaceAll(RegExp(r'[^a-z0-9]+'), '');
                      return _savePdf('coaching_$plate', bytes);
                    })
                : null,
            icon: const Icon(Icons.download),
            label: const Text('Download'),
          ),
        ],
      ),
    );
  }
}
