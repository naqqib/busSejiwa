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
    this.harshEventsRecent = 0,
    this.harshFlagged = false,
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

  /// harsh events in last 24 h (no points, just for the flag)
  final int harshEventsRecent;

  /// too many harsh events, admin should check
  final bool harshFlagged;

  bool get isProvisional => tripsCounted < Rating.minTripsForRating;

  /// nobody has recorded a trip on this bus yet, so there is no score
  bool get notRated => tripsCounted == 0;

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
        harshEventsRecent: harshEventsRecent,
        harshFlagged: harshFlagged,
      );
}

/// the main rating calculation (weighted scoring + time decay)
///
///   score = 100 - (frequency + duration + magnitude)
///
/// only speed takes points. harsh braking just flags the bus for admin.
/// no firebase here so its easy to test.
/// everything is per 100 km so buses that drive a lot are not punished
class RatingEngine {
  const RatingEngine([this.config = RatingConfig.standard]);

  final RatingConfig config;

  /// 1.0 for today, 0.5 after 15 days, 0.25 after 30 days
  double decayWeight(Duration age) {
    final days = age.inSeconds / Duration.secondsPerDay;
    if (days <= 0) return 1;
    return math.pow(0.5, days / config.halfLifeDays).toDouble();
  }

  /// limit for this event (road limit saved with it, or 60 if none)
  double limitFor(Violation v) => config.limitFrom(v.limitKmh);

  /// how many % over the limit
  double excessFor(Violation v) {
    final limit = limitFor(v);
    if (limit <= 0) return 0;
    return (v.speedKmh - limit) / limit * 100;
  }

  /// does this speeding count? short ones are ok, unless 50%+ over
  bool countsAsSpeeding(Violation v) => _counts(
      excessFor(v), limitFor(v), v.durationSec.toDouble(), v.roadClass);

  bool _counts(double excess, double limit, double durationSec, String? roadClass) {
    if (excess <= 0) return false;
    if (excess >= config.dangerPercent) return true;
    return durationSec >= graceSecFor(roadClass: roadClass, limitKmh: limit);
  }

  /// how long speeding is ok on this road (by road type)
  /// old data with no road type: guess from the limit
  int graceSecFor({String? roadClass, required double limitKmh}) {
    var road = roadClass?.toLowerCase();
    if (road != null && road.endsWith('_link')) {
      road = road.substring(0, road.length - 5);
    }
    switch (road) {
      case 'motorway':
        return config.graceExpresswaySec;
      case 'trunk':
      case 'primary':
        return config.graceMainRoadSec;
      case 'secondary':
        return config.graceStateRoadSec;
      case null:
        if (limitKmh >= 90) return config.graceExpresswaySec;
        if (limitKmh >= 80) return config.graceMainRoadSec;
        return config.graceNormalSec;
      default:
        return config.graceNormalSec;
    }
  }

  /// extra points for going a lot over the limit
  double fastPointsFor(double excessPercent) {
    if (excessPercent >= config.dangerPercent) return config.dangerPoints;
    if (excessPercent >= config.fastPercent) return config.fastPoints;
    return 0;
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

    // 2. distance with decay. many phones on the same ride = count once
    // (each trip only adds the time no other phone covered)
    final sorted = eligible.values.toList()
      ..sort((a, b) => a.startTime.compareTo(b.startTime));
    final covered = <_Span>[];
    var distance = 0.0;
    var weightedDistance = 0.0;
    final harshSince = at.subtract(config.harshFlagWindow);
    var harshRecent = 0.0;
    var rides = 0;
    for (final t in sorted) {
      final span = _Span(t.startTime, t.endTime!);
      final total = span.seconds;
      if (total <= 0) continue;
      var overlap = 0.0;
      for (final c in covered) {
        overlap += c.overlapSeconds(span);
      }
      final newPart = ((total - overlap) / total).clamp(0.0, 1.0).toDouble();
      if (overlap == 0) rides++; // nobody else was on this ride
      final w = decayWeight(at.difference(t.startTime));
      distance += t.distanceKm * newPart;
      weightedDistance += w * t.distanceKm * newPart;
      // harsh events in last 24 h, shared ride counts once
      if (!t.startTime.isBefore(harshSince)) {
        harshRecent += t.harshEventCount * newPart;
      }
      _addSpan(covered, span);
    }

    // 3. speeding. same speeding from many phones = one event (average)
    final candidates = violations
        .where((v) =>
            v.busId == busId &&
            eligible.containsKey(v.tripId) &&
            !v.timestamp.isBefore(windowStart))
        .toList()
      ..sort((a, b) => a.timestamp.compareTo(b.timestamp));
    final events = _mergeSameEvent(candidates);

    var freq = 0.0, minutes = 0.0, excessPts = 0.0;
    var counted = 0, recent = 0;
    for (final e in events) {
      final limit = config.limitFrom(e.limitKmh);
      final excess = limit <= 0 ? 0.0 : (e.speedKmh - limit) / limit * 100;
      if (!_counts(excess, limit, e.durationSec, e.roadClass)) continue;
      final w = decayWeight(at.difference(e.start));
      counted++;
      if (!e.start.isBefore(last30)) recent++;
      freq += w;
      minutes += w * e.durationSec / 60.0;
      excessPts += w * fastPointsFor(excess);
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
      PenaltyKey.magnitude:
          penalty(PenaltyKey.magnitude, excessPts, 1, config.magnitudeCap),
    };

    // 5. harsh braking: no points, only flag for admin
    final harshFlagged = harshRecent.round() >= config.harshFlagCount;

    final total = details.values.fold(0.0, (s, d) => s + d.points);
    final score = _round1((config.baseScore - total).clamp(0.0, config.baseScore).toDouble());

    return RatingResult(
      busId: busId,
      score: score,
      details: details,
      tripsCounted: rides,
      tripsExcluded: excluded,
      violationsCounted: counted,
      violationsLast30Days: recent,
      distanceKm: distance,
      weightedDistanceKm: weightedDistance,
      calculatedAt: at,
      harshEventsRecent: harshRecent.round(),
      harshFlagged: harshFlagged,
    );
  }

  /// group the same speeding seen by different phones (overlap in time)
  List<_SpeedEvent> _mergeSameEvent(List<Violation> sortedByTime) {
    const slack = Duration(seconds: 30);
    final events = <_SpeedEvent>[];
    _SpeedEvent? current;
    for (final v in sortedByTime) {
      final c = current;
      if (c != null &&
          !v.timestamp.isAfter(c.end.add(slack)) &&
          !c.tripIds.contains(v.tripId)) {
        c.add(v);
      } else {
        current = _SpeedEvent(v);
        events.add(current);
      }
    }
    return events;
  }

  /// keep time ranges not overlapping (trips are sorted, so check last one)
  static void _addSpan(List<_Span> covered, _Span span) {
    if (covered.isNotEmpty && !span.start.isAfter(covered.last.end)) {
      final last = covered.removeLast();
      covered.add(_Span(last.start, span.end.isAfter(last.end) ? span.end : last.end));
    } else {
      covered.add(span);
    }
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

/// a time range of one trip
class _Span {
  _Span(this.start, this.end);
  final DateTime start;
  final DateTime end;

  double get seconds => end.difference(start).inMilliseconds / 1000.0;

  double overlapSeconds(_Span other) {
    final s = start.isAfter(other.start) ? start : other.start;
    final e = end.isBefore(other.end) ? end : other.end;
    final ms = e.difference(s).inMilliseconds;
    return ms > 0 ? ms / 1000.0 : 0;
  }
}

/// one real speeding event, maybe recorded by several phones
class _SpeedEvent {
  _SpeedEvent(Violation v) : start = v.timestamp {
    add(v);
  }

  final DateTime start;
  final Set<String> tripIds = {};
  final List<Violation> _all = [];

  void add(Violation v) {
    tripIds.add(v.tripId);
    _all.add(v);
  }

  /// latest end time of all phones
  DateTime get end => _all
      .map((v) => v.timestamp.add(Duration(seconds: v.durationSec)))
      .reduce((a, b) => a.isAfter(b) ? a : b);

  double _avg(double Function(Violation) f) =>
      _all.map(f).reduce((a, b) => a + b) / _all.length;

  double get speedKmh => _avg((v) => v.speedKmh);
  /// average limit from phones that saved one (0 = none)
  double get limitKmh {
    final known = _all.map((v) => v.limitKmh).where((l) => l > 0).toList();
    if (known.isEmpty) return 0;
    return known.reduce((a, b) => a + b) / known.length;
  }
  double get durationSec => _avg((v) => v.durationSec.toDouble());

  /// road type from the first phone that has it
  String? get roadClass {
    for (final v in _all) {
      if (v.roadClass != null) return v.roadClass;
    }
    return null;
  }
}