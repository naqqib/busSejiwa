import '../../../core/models/models.dart';

/// Everything the coaching report shows about ONE bus over a period.
/// Plain Dart (no widgets) so the same numbers can be reused for the PDF/CSV
/// export in step C5.
///
/// Reports are about buses/operators, not named drivers (proposal 5.4).
class BusReport {
  const BusReport({
    required this.busId,
    required this.violations,
    this.bus,
    this.rating,
  });

  final String busId;
  final List<Violation> violations;
  final Bus? bus;
  final Rating? rating;

  String get plate => bus?.plateNumber ?? busId;
  String get operatorName => bus?.operatorName ?? '';

  int get total => violations.length;

  int countOf(Severity s) => violations.where((v) => v.severity == s).length;

  int get highRiskCount => violations.where((v) => v.highRiskZone).length;

  double get avgExcess => total == 0
      ? 0
      : violations.fold<double>(0, (a, v) => a + v.excessKmh) / total;

  double get maxExcess =>
      violations.fold<double>(0, (a, v) => v.excessKmh > a ? v.excessKmh : a);

  double get maxSpeed =>
      violations.fold<double>(0, (a, v) => v.speedKmh > a ? v.speedKmh : a);

  int get totalDurationSec =>
      violations.fold<int>(0, (a, v) => a + v.durationSec);

  /// Events per road, most frequent first (unknown roads left out).
  List<MapEntry<String, int>> get topRoads {
    final counts = <String, int>{};
    for (final v in violations) {
      final name = (v.roadName ?? '').trim();
      if (name.isEmpty || name.toLowerCase() == 'unknown road') continue;
      counts[name] = (counts[name] ?? 0) + 1;
    }
    final list = counts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return list.take(3).toList();
  }

  /// Events per hour of the day (index 0-23, local time).
  List<int> get byHour {
    final hours = List<int>.filled(24, 0);
    for (final v in violations) {
      hours[v.timestamp.hour]++;
    }
    return hours;
  }

  /// Events between 22:00 and 04:59.
  int get nightCount {
    final h = byHour;
    var n = 0;
    for (var i = 0; i < 24; i++) {
      if (i >= 22 || i < 5) n += h[i];
    }
    return n;
  }

  int _pct(int n) => total == 0 ? 0 : (n * 100 / total).round();

  /// Simple, explainable rules (proposal: "coaching reports"). Each line is
  /// advice for the operator about the bus, based only on recorded data.
  List<String> recommendations(int periodDays) {
    final out = <String>[];

    if (total == 0) {
      out.add('No speeding events were recorded in the last $periodDays days. '
          'Keep up the current practice and keep monitoring.');
      if (rating == null || rating!.isProvisional) {
        out.add('Few trips have been rated for this bus, so the score is still '
            'provisional. Collect more trips before drawing conclusions.');
      }
      return out;
    }

    final critical = countOf(Severity.critical);
    if (critical > 0) {
      out.add('$critical critical event(s) (more than 20 km/h over the limit). '
          'Review these trips first and discuss them with the drivers who '
          'operate this bus.');
    }

    if (highRiskCount > 0 && highRiskCount / total >= 0.4) {
      out.add('${_pct(highRiskCount)}% of events happened in high-risk zones '
          '(curves and hills). Brief drivers on slowing down before bends and '
          'on downhill stretches.');
    }

    final roads = topRoads;
    if (roads.isNotEmpty &&
        roads.first.value >= 3 &&
        roads.first.value / total >= 0.3) {
      out.add('Many events cluster on "${roads.first.key}" '
          '(${roads.first.value} events). Consider a targeted briefing or a '
          'route review for that stretch.');
    }

    if (avgExcess >= 15) {
      out.add('The average excess is ${avgExcess.round()} km/h over the limit, '
          'which is a large margin. Coach drivers to stay within the limit, '
          'not only to avoid the worst cases.');
    }

    if (total >= 3 && nightCount / total >= 0.5) {
      out.add('${_pct(nightCount)}% of events happened between 22:00 and '
          '05:00. Review night schedules and rest breaks, since fatigue can '
          'contribute to speeding.');
    }

    final trend = rating?.trend ?? const <RatingPoint>[];
    if (trend.length >= 2) {
      final change = trend.last.score - trend.first.score;
      if (change <= -5) {
        out.add('The safety score fell ${change.abs().round()} points across '
            'the recent trend. Check what changed, for example driver '
            'rotation, route or schedule.');
      }
    }

    final penalties = rating?.penalties ?? const <String, double>{};
    if (penalties.isNotEmpty) {
      final top = penalties.entries.reduce((a, b) => a.value >= b.value ? a : b);
      if (top.value > 0) out.add(_penaltyAdvice(top.key));
    }

    if (out.isEmpty) {
      out.add('Events are mostly minor. Remind drivers of the posted limits '
          'and continue monitoring.');
    }
    return out;
  }

  /// Matches on parts of the penalty name, so it keeps working if the rating
  /// code renames a penalty (for example highRiskZone -> highRisk).
  static String _penaltyAdvice(String key) {
    final k = key.toLowerCase();
    if (k.contains('risk')) {
      return 'The biggest score loss is speeding in high-risk zones. Focus '
          'on curves and hills.';
    }
    if (k.contains('harsh') || k.contains('brak') || k.contains('accel')) {
      return 'The biggest score loss is harsh braking or acceleration. '
          'Coach smoother driving.';
    }
    if (k.contains('magn') || k.contains('excess')) {
      return 'The biggest score loss is how far above the limit the bus '
          'goes. Focus on avoiding extreme overspeed.';
    }
    if (k.contains('dur')) {
      return 'The biggest score loss is time spent over the limit. '
          'Encourage drivers to correct their speed right after an alert.';
    }
    if (k.contains('freq')) {
      return 'The biggest score loss is how often speeding happens. Short, '
          'regular reminders about posted limits may help.';
    }
    return 'Review the score explanation to see which behaviour costs the '
        'most points.';
  }
}
