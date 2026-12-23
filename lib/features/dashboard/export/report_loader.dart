import '../../../core/models/models.dart';
import '../../../core/services/firestore_service.dart';
import '../coaching/coaching_report.dart';
import '../dashboard_service.dart';

/// Everything the exports need for one period.
class ReportData {
  const ReportData({
    required this.reports,
    required this.days,
    required this.generatedAt,
    required this.truncated,
  });

  final List<BusReport> reports;
  final int days;
  final DateTime generatedAt;

  /// True when the violation limit was reached (older events are left out).
  final bool truncated;
}

/// Loads violations, ratings and bus details and groups them per bus.
/// Same data as the Coaching Reports page. Keeps a cache of bus documents so
/// reloading does not re-read them.
class ReportLoader {
  ReportLoader({DashboardService? service, FirestoreService? db})
      : _service = service ?? DashboardService(),
        _db = db ?? FirestoreService();

  final DashboardService _service;
  final FirestoreService _db;
  final Map<String, Bus> _buses = {};
  final Set<String> _lookedUp = {};

  Future<ReportData> load({required int days, int limit = 2000}) async {
    final from = DateTime.now().subtract(Duration(days: days));
    final violations = await _service.fetchViolations(from: from, limit: limit);
    final ratingList = await _db.getAllRatings();
    final ratings = {for (final r in ratingList) r.busId: r};

    final ids = <String>{
      ...violations.map((v) => v.busId),
      ...ratings.keys,
    }..removeWhere((id) => id.isEmpty);

    final missing = ids.where((id) => !_lookedUp.contains(id)).toList();
    _lookedUp.addAll(missing);
    final fetched = await Future.wait(missing.map(_db.getBusById));
    for (var i = 0; i < missing.length; i++) {
      final bus = fetched[i];
      if (bus != null) _buses[missing[i]] = bus;
    }

    final byBus = <String, List<Violation>>{};
    for (final v in violations) {
      byBus.putIfAbsent(v.busId, () => []).add(v);
    }

    return ReportData(
      reports: [
        for (final id in ids)
          BusReport(
            busId: id,
            bus: _buses[id],
            rating: ratings[id],
            violations: byBus[id] ?? const [],
          ),
      ],
      days: days,
      generatedAt: DateTime.now(),
      truncated: violations.length >= limit,
    );
  }
}
