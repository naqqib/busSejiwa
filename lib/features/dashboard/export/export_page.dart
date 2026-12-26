import 'package:material_ui/material_ui.dart';

import '../../../core/models/models.dart';
import '../coaching/coaching_report.dart';
import '../theme/dashboard_theme.dart';
import '../widgets/filter_box.dart';
import 'export_format.dart';
import 'file_download.dart';
import 'pdf_reports.dart';
import 'report_loader.dart';

/// Compliance Export (proposal 5.1, "export compliance summaries"): one PDF
/// for the whole fleet with an overview, the operator ranking, every bus and
/// the buses that need attention (the operator ranking only when the report
/// covers more than one operator). Coaching PDFs for one bus are downloaded
/// from the Buses page. Buses and operators only, no driver names.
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

  List<BusReport> _scope(ReportData? data) {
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

  String _operatorName(String id) {
    for (final r in _data?.reports ?? const <BusReport>[]) {
      if (r.bus?.operatorId == id && (r.bus?.operatorName ?? '').isNotEmpty) {
        return r.bus!.operatorName;
      }
    }
    return id;
  }

  String get _scopeLabel {
    if (!widget.user.isAdmin) return _operatorName(widget.user.operatorId ?? '');
    if (_operatorId != null) return _operatorName(_operatorId!);
    return 'All operators';
  }

  /// Reads the database again right before building the PDF, so it never
  /// misses events recorded after this page was opened.
  Future<void> _download() async {
    setState(() => _busy = true);
    try {
      final data = await _loader.load(days: _days);
      if (mounted) setState(() => _data = data);
      final reports = _scope(data);
      final bytes = await PdfReports.complianceSummary(
        reports: reports,
        days: _days,
        generatedAt: DateTime.now(),
        scopeLabel: _scopeLabel,
      );
      final name =
          'bussejiwa_compliance_summary_${dateStamp(DateTime.now())}_${_days}d.pdf';
      await downloadFile(
        filename: name,
        bytes: bytes,
        mimeType: 'application/pdf',
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Saved $name')));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Export failed: $e')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // --------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return Center(child: Text('Could not load the export data:\n$_error'));
    }

    final data = _data!;
    final scoped = _scope(data);
    final events = scoped.fold<int>(0, (a, r) => a + r.total);
    final rated = scoped.where((r) => r.rating != null).length;
    final operators = summarizeOperators(scoped).length;
    // a ranking needs at least two operators
    final multiOperator = operators > 1;

    return ListView(
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
      children: [
        _buildControls(),
        const SizedBox(height: 16),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: DashColors.greenTint,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(Icons.picture_as_pdf_outlined,
                          color: DashColors.green),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Compliance summary',
                              style: dashDisplay(size: 18)),
                          const SizedBox(height: 2),
                          Text(
                            '$_scopeLabel · last $_days days',
                            style: const TextStyle(
                                color: DashColors.muted, fontSize: 13),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    FilledButton.icon(
                      onPressed: _busy || scoped.isEmpty ? null : _download,
                      icon: _busy
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.download),
                      label: Text(_busy ? 'Preparing…' : 'Download PDF'),
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    _Fact(value: '${scoped.length}', label: 'buses'),
                    _Fact(value: '$rated', label: 'rated'),
                    if (multiOperator)
                      _Fact(value: '$operators', label: 'operators'),
                    _Fact(value: '$events', label: 'speeding events'),
                  ],
                ),
                const SizedBox(height: 18),
                const Text('The PDF contains',
                    style: TextStyle(fontWeight: FontWeight.w700)),
                const SizedBox(height: 6),
                const _Point(
                    'Headline figures, buses by safety score and speeding events by level'),
                const _Point(
                    'Buses that need attention (score under 60 or a critical event), with advice'),
                if (multiOperator)
                  const _Point(
                      'Operator ranking, highest average safety score first'),
                const _Point('Every bus, including buses marked "Not rated yet"'),
                const _Point('A short guide on how to read the scores and levels'),
                const SizedBox(height: 14),
                Text(
                  multiOperator
                      ? 'Covers buses and operators, not individual drivers. '
                          'A coaching PDF for one bus is on the Buses page (tap a bus).'
                      : 'One operator, so there is no operator ranking. Covers buses, '
                          'not individual drivers. A coaching PDF for one bus is on the '
                          'Buses page (tap a bus).',
                  style: const TextStyle(color: DashColors.muted, fontSize: 12.5),
                ),
                if (data.truncated)
                  const Padding(
                    padding: EdgeInsets.only(top: 6),
                    child: Text(
                      'More than 2000 events in this period: the oldest are left out.',
                      style: TextStyle(color: DashColors.orange, fontSize: 12.5),
                    ),
                  ),
              ],
            ),
          ),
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
      spacing: 10,
      runSpacing: 10,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (widget.user.isAdmin)
          FilterBox(
            icon: Icons.business_outlined,
            active: _operatorId != null,
            child: DropdownButton<String?>(
              value: operators.containsKey(_operatorId) ? _operatorId : null,
              hint: const Text('All operators'),
              underline: const SizedBox(),
              isDense: true,
              icon: const Icon(Icons.keyboard_arrow_down_rounded),
              style: filterTextStyle(context),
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
              onChanged: _busy ? null : (v) => setState(() => _operatorId = v),
            ),
          ),
        FilterBox(
          icon: Icons.calendar_today_outlined,
          active: _days != 30,
          child: DropdownButton<int>(
            value: _days,
            underline: const SizedBox(),
            isDense: true,
            icon: const Icon(Icons.keyboard_arrow_down_rounded),
            style: filterTextStyle(context),
            items: const [
              DropdownMenuItem(value: 7, child: Text('Last 7 days')),
              DropdownMenuItem(value: 30, child: Text('Last 30 days')),
              DropdownMenuItem(value: 90, child: Text('Last 90 days')),
            ],
            onChanged: _busy
                ? null
                : (d) {
                    if (d == null) return;
                    _days = d;
                    _load();
                  },
          ),
        ),
        IconButton(
          tooltip: 'Refresh',
          icon: const Icon(Icons.refresh),
          onPressed: _busy ? null : _load,
        ),
      ],
    );
  }
}

class _Fact extends StatelessWidget {
  const _Fact({required this.value, required this.label});
  final String value;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: DashColors.paper,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          Text(value, style: dashDisplay(size: 18)),
          const SizedBox(width: 6),
          Text(label,
              style: const TextStyle(color: DashColors.muted, fontSize: 13)),
        ],
      ),
    );
  }
}

class _Point extends StatelessWidget {
  const _Point(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.only(top: 2),
            child: Icon(Icons.check_rounded, size: 16, color: DashColors.green),
          ),
          const SizedBox(width: 8),
          Expanded(child: Text(text, style: const TextStyle(fontSize: 13.5))),
        ],
      ),
    );
  }
}
