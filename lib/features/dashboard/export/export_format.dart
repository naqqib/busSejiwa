import '../../../core/models/models.dart';
import '../coaching/coaching_report.dart';

String _two(int n) => n.toString().padLeft(2, '0');
String dateStamp(DateTime t) => '${t.year}-${_two(t.month)}-${_two(t.day)}';
String dateTimeStamp(DateTime t) =>
    '${dateStamp(t)} ${_two(t.hour)}:${_two(t.minute)}';
String dateTimeSeconds(DateTime t) =>
    '${dateTimeStamp(t)}:${_two(t.second)}';

/// Same names as the phone app: Good Safety Record 80+, Moderate Risk 60-79,
/// Needs Caution below 60.
String scoreTier(double score) {
  if (score >= 80) return 'Good Safety Record';
  if (score >= 60) return 'Moderate Risk';
  return 'Needs Caution';
}

String penaltyLabel(String key) {
  const labels = {
    'frequency': 'Speeding frequency',
    'duration': 'Time over the limit',
    'magnitude': 'How far over the limit',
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
