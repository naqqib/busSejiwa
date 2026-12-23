import '../../../core/models/models.dart';
import '../coaching/coaching_report.dart';
import 'csv_export.dart';

String _two(int n) => n.toString().padLeft(2, '0');
String dateStamp(DateTime t) => '${t.year}-${_two(t.month)}-${_two(t.day)}';
String dateTimeStamp(DateTime t) =>
    '${dateStamp(t)} ${_two(t.hour)}:${_two(t.minute)}';
String dateTimeSeconds(DateTime t) =>
    '${dateTimeStamp(t)}:${_two(t.second)}';

/// Same tiers as the app: Safe 80+, Caution 60-79, High risk below 60.
String scoreTier(double score) {
  if (score >= 80) return 'Safe';
  if (score >= 60) return 'Caution';
  return 'High risk';
}

String penaltyLabel(String key) {
  const labels = {
    'frequency': 'Speeding frequency',
    'duration': 'Time over the limit',
    'magnitude': 'How far over the limit',
    'harshEvents': 'Harsh braking / acceleration',
    'highRiskZone': 'Speeding in high-risk zones',
  };
  final known = labels[key];
  if (known != null) return known;
  final spaced = key.replaceAllMapped(
    RegExp(r'([a-z])([A-Z])'),
    (m) => '${m[1]} ${m[2]}',
  );
  if (spaced.isEmpty) return key;
  return spaced[0].toUpperCase() + spaced.substring(1).toLowerCase();
}

// ------------------------------------------------------------- operators

class OperatorSummary {
  OperatorSummary(this.operatorId, this.name);

  final String operatorId;
  final String name;
  int buses = 0;
  int events = 0;
  int critical = 0;
  int danger = 0;
  int warning = 0;
  int highRisk = 0;
  double excessSum = 0;
  double scoreSum = 0;
  int ratedBuses = 0;

  double get avgExcess => events == 0 ? 0 : excessSum / events;
  double? get avgScore => ratedBuses == 0 ? null : scoreSum / ratedBuses;
}

/// One summary per operator, safest (highest average score) first.
List<OperatorSummary> summarizeOperators(List<BusReport> reports) {
  final map = <String, OperatorSummary>{};
  for (final r in reports) {
    final id = r.bus?.operatorId ?? '';
    final name = (r.bus?.operatorName ?? '').isEmpty
        ? 'Unknown operator'
        : r.bus!.operatorName;
    final s = map.putIfAbsent(id, () => OperatorSummary(id, name));
    s.buses++;
    s.events += r.total;
    s.critical += r.countOf(Severity.critical);
    s.danger += r.countOf(Severity.danger);
    s.warning += r.countOf(Severity.warning);
    s.highRisk += r.highRiskCount;
    s.excessSum += r.violations.fold<double>(0, (a, v) => a + v.excessKmh);
    if (r.rating != null) {
      s.scoreSum += r.rating!.score;
      s.ratedBuses++;
    }
  }
  final list = map.values.toList()
    ..sort((a, b) {
      final sa = a.avgScore;
      final sb = b.avgScore;
      if (sa == null && sb == null) return a.name.compareTo(b.name);
      if (sa == null) return 1;
      if (sb == null) return -1;
      return sb.compareTo(sa);
    });
  return list;
}

// ------------------------------------------------------------------ CSV

String violationLogCsv(List<BusReport> reports) {
  final items = <MapEntry<Violation, BusReport>>[
    for (final r in reports)
      for (final v in r.violations) MapEntry(v, r),
  ]..sort((a, b) => b.key.timestamp.compareTo(a.key.timestamp));

  return toCsv(
    [
      'time',
      'bus_id',
      'plate',
      'operator',
      'route',
      'road',
      'speed_kmh',
      'limit_kmh',
      'excess_kmh',
      'excess_percent',
      'duration_sec',
      'severity',
      'high_risk_zone',
      'latitude',
      'longitude',
      'trip_id',
    ],
    [
      for (final e in items)
        [
          dateTimeSeconds(e.key.timestamp),
          e.key.busId,
          e.value.plate,
          e.value.operatorName,
          e.value.bus?.route ?? '',
          e.key.roadName ?? '',
          double.parse(e.key.speedKmh.toStringAsFixed(1)),
          double.parse(e.key.limitKmh.toStringAsFixed(0)),
          double.parse(e.key.excessKmh.toStringAsFixed(1)),
          double.parse(e.key.excessPercent.toStringAsFixed(1)),
          e.key.durationSec,
          e.key.severity.name,
          e.key.highRiskZone ? 'yes' : 'no',
          e.key.location.latitude,
          e.key.location.longitude,
          e.key.tripId,
        ],
    ],
  );
}

String busSummaryCsv(List<BusReport> reports, int days) {
  final sorted = [...reports]..sort((a, b) => b.total.compareTo(a.total));
  return toCsv(
    [
      'bus_id',
      'plate',
      'operator',
      'route',
      'period_days',
      'safety_score',
      'score_tier',
      'score_provisional',
      'events',
      'critical',
      'danger',
      'warning',
      'high_risk_events',
      'avg_excess_kmh',
      'worst_excess_kmh',
      'top_speed_kmh',
      'time_over_limit_sec',
    ],
    [
      for (final r in sorted)
        [
          r.busId,
          r.plate,
          r.operatorName,
          r.bus?.route ?? '',
          days,
          r.rating == null ? '' : double.parse(r.rating!.score.toStringAsFixed(1)),
          r.rating == null ? '' : scoreTier(r.rating!.score),
          r.rating == null ? '' : (r.rating!.isProvisional ? 'yes' : 'no'),
          r.total,
          r.countOf(Severity.critical),
          r.countOf(Severity.danger),
          r.countOf(Severity.warning),
          r.highRiskCount,
          double.parse(r.avgExcess.toStringAsFixed(1)),
          double.parse(r.maxExcess.toStringAsFixed(1)),
          double.parse(r.maxSpeed.toStringAsFixed(1)),
          r.totalDurationSec,
        ],
    ],
  );
}

String operatorSummaryCsv(List<BusReport> reports, int days) {
  return toCsv(
    [
      'operator_id',
      'operator',
      'period_days',
      'buses',
      'rated_buses',
      'avg_safety_score',
      'events',
      'critical',
      'danger',
      'warning',
      'high_risk_events',
      'avg_excess_kmh',
    ],
    [
      for (final s in summarizeOperators(reports))
        [
          s.operatorId,
          s.name,
          days,
          s.buses,
          s.ratedBuses,
          s.avgScore == null ? '' : double.parse(s.avgScore!.toStringAsFixed(1)),
          s.events,
          s.critical,
          s.danger,
          s.warning,
          s.highRisk,
          double.parse(s.avgExcess.toStringAsFixed(1)),
        ],
    ],
  );
}
