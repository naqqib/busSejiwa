import 'dart:math' as math;

import '../../core/models/models.dart';
import 'rating_config.dart';

/// details for one penalty, the explanation screen uses this
class PenaltyDetail {
  const PenaltyDetail({
    required this.key,
    required this.points,
    required this.cap,
    required this.ratePer100Km,
  });

  /// one of PenaltyKey.all
  final String key;

  /// how many points we took off
  final double points;
  final double cap;

  /// the rate per 100 km that gave these points
  final double ratePer100Km;

  bool get isCapped => points >= cap - 1e-9;
}

/// result of calculating the rating for one bus
class RatingResult {
  const RatingResult({
    required this.busId,
    required this.score,
    required this.details,
    required this.tripsCounted,
    required this.tripsExcluded,
    required this.violationsCounted,
    required this.violationsLast30Days,
    required this.distanceKm,
    required this.weightedDistanceKm,
    required this.calculatedAt,
  });

  final String busId;

  /// 0 to 100, higher = safer
  final double score;
  final Map<String, PenaltyDetail> details;

  /// trips that we actually counted
  final int tripsCounted;

  /// trips we skipped (bad gps / too short)
  final int tripsExcluded;
  final int violationsCounted;
  final int violationsLast30Days;

  /// normal total distance
  final double distanceKm;

  /// distance after time decay, used for the per 100 km part
  final double weightedDistanceKm;
  final DateTime calculatedAt;

  bool get isProvisional => tripsCounted < Rating.minTripsForRating;

  double get totalPenalty =>
      details.values.fold(0.0, (sum, d) => sum + d.points);

  /// penalties in the same format as Rating.penalties
  Map<String, double> get penalties =>
      details.map((k, d) => MapEntry(k, _round1(d.points)));

  /// change into the Rating model, pass the old trend so we dont lose it
  Rating toRating({List<RatingPoint> previousTrend = const []}) => Rating(
        busId: busId,
        score: score,
        penalties: penalties,
        tripsCounted: tripsCounted,
        violationsLast30Days: violationsLast30Days,
        trend: RatingEngine.appendTrend(
          previousTrend,
          RatingPoint(date: calculatedAt, score: score),
        ),
        updatedAt: calculatedAt,
      );
}

/// the main rating calculation (weighted scoring + time decay)
///
///   score = 100 - (frequency + duration + magnitude + harshEvents + highRiskZone)
///
/// no firebase in here so its easy to unit test.
/// everything is per 100 km so buses that drive a lot are not punished for it
class RatingEngine {
  const RatingEngine([this.config = RatingConfig.standard]);

  final RatingConfig config;

  /// 1.0 for today, 0.5 after 30 days, 0.25 after 60 days
  double decayWeight(Duration age) {
    final days = age.inSeconds / Duration.secondsPerDay;
    if (days <= 0) return 1;
    return math.pow(0.5, days / config.halfLifeDays).toDouble();
  }

  /// returns why a trip is skipped, or null if its ok
  String? exclusionReason(Trip trip) {
    if (trip.status != TripStatus.completed) return 'not completed';
    if (trip.endTime == null) return 'no end time';
    if (trip.avgGpsAccuracyM > config.maxGpsAccuracyM) return 'poor GPS accuracy';
    if (trip.endTime!.difference(trip.startTime) < config.minTripDuration) {
      return 'too short (time)';
    }
    if (trip.distanceKm < config.minTripDistanceKm) return 'too short (distance)';
    return null;
  }

  RatingResult calculate({
    required String busId,
    required List<Trip> trips,
    required List<Violation> violations,
    DateTime? now,
  }) {
    final at = now ?? DateTime.now();
    final windowStart = at.subtract(Duration(days: config.windowDays));
    final last30 = at.subtract(const Duration(days: 30));

    // 1. get the trips we can use
    final eligible = <String, Trip>{};
    var excluded = 0;
    for (final t in trips) {
      if (t.busId != busId || t.startTime.isBefore(windowStart)) continue;
      if (exclusionReason(t) != null) {
        excluded++;
        continue;
      }
      eligible[t.id] = t;
    }

    // 2. total distance + harsh events (with decay)
    var distance = 0.0;
    var weightedDistance = 0.0;
    var harsh = 0.0;
    for (final t in eligible.values) {
      final w = decayWeight(at.difference(t.startTime));
      distance += t.distanceKm;
      weightedDistance += w * t.distanceKm;
      harsh += w * t.harshEventCount;
    }

    // 3. go through the violations
    var freq = 0.0, minutes = 0.0, excessSq = 0.0, highRisk = 0.0;
    var counted = 0, recent = 0;
    for (final v in violations) {
      if (v.busId != busId || !eligible.containsKey(v.tripId)) continue;
      if (v.timestamp.isBefore(windowStart)) continue;
      final w = decayWeight(at.difference(v.timestamp));
      counted++;
      if (!v.timestamp.isBefore(last30)) recent++;
      freq += w;
      minutes += w * v.durationSec / 60.0;
      final tens = math.max(0.0, v.excessPercent) / 10;
      excessSq += w * tens * tens;
      if (v.highRiskZone) highRisk += w;
    }

    // 4. change to per 100 km, multiply by weight, cap it
    final per100 = math.max(weightedDistance, config.minExposureKm) / 100.0;
    PenaltyDetail penalty(String key, double total, double weight, double cap) {
      final rate = total / per100;
      return PenaltyDetail(
        key: key,
        points: math.min(cap, rate * weight),
        cap: cap,
        ratePer100Km: rate,
      );
    }

    final details = <String, PenaltyDetail>{
      PenaltyKey.frequency: penalty(
          PenaltyKey.frequency, freq, config.frequencyWeight, config.frequencyCap),
      PenaltyKey.duration: penalty(
          PenaltyKey.duration, minutes, config.durationWeight, config.durationCap),
      PenaltyKey.magnitude: penalty(PenaltyKey.magnitude, excessSq,
          config.magnitudeWeight, config.magnitudeCap),
      PenaltyKey.harshEvents: penalty(
          PenaltyKey.harshEvents, harsh, config.harshWeight, config.harshCap),
      PenaltyKey.highRiskZone: penalty(PenaltyKey.highRiskZone, highRisk,
          config.highRiskWeight, config.highRiskCap),
    };

    final total = details.values.fold(0.0, (s, d) => s + d.points);
    final score = _round1((config.baseScore - total).clamp(0.0, config.baseScore).toDouble());

    return RatingResult(
      busId: busId,
      score: score,
      details: details,
      tripsCounted: eligible.length,
      tripsExcluded: excluded,
      violationsCounted: counted,
      violationsLast30Days: recent,
      distanceKm: distance,
      weightedDistanceKm: weightedDistance,
      calculatedAt: at,
    );
  }

  /// add a point to the trend. if we already have one for today, replace it.
  /// only keep the latest 12
  static List<RatingPoint> appendTrend(List<RatingPoint> trend, RatingPoint point) {
    final list = [...trend]..sort((a, b) => a.date.compareTo(b.date));
    if (list.isNotEmpty && _sameDay(list.last.date, point.date)) {
      list.removeLast();
    }
    list.add(point);
    final extra = list.length - Rating.maxTrendPoints;
    return extra > 0 ? list.sublist(extra) : list;
  }

  static bool _sameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;
}

double _round1(double x) => (x * 10).roundToDouble() / 10;