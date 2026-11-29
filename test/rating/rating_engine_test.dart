import 'package:bussejiwa/core/models/models.dart';
import 'package:bussejiwa/features/rating/rating_config.dart';
import 'package:bussejiwa/features/rating/rating_engine.dart';
import 'package:bussejiwa/features/rating/score_explanation.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

final now = DateTime(2026, 11, 29, 12);
const busId = 'bus_1';

Trip trip(String id, {int daysAgo = 1, double km = 100, int harsh = 0, double accuracy = 6}) {
  final start = now.subtract(Duration(days: daysAgo));
  return Trip(
    id: id,
    busId: busId,
    userId: 'u',
    startTime: start,
    endTime: start.add(const Duration(hours: 1, minutes: 20)),
    status: TripStatus.completed,
    distanceKm: km,
    avgGpsAccuracyM: accuracy,
    harshEventCount: harsh,
  );
}

Violation violation(String tripId,
    {int daysAgo = 1, double speed = 90, double limit = 80, int sec = 30, bool highRisk = false}) {
  return Violation(
    tripId: tripId,
    busId: busId,
    userId: 'u',
    timestamp: now.subtract(Duration(days: daysAgo)),
    location: const GeoPoint(5.5, 101.3),
    speedKmh: speed,
    limitKmh: limit,
    durationSec: sec,
    severity: Severity.warning,
    highRiskZone: highRisk,
  );
}

void main() {
  const engine = RatingEngine();

  RatingResult rate(List<Trip> trips, List<Violation> violations) =>
      engine.calculate(busId: busId, trips: trips, violations: violations, now: now);

  test('caps add up to 100', () {
    expect(RatingConfig.standard.totalCap, 100);
  });

  test('no data gives 100 and is provisional', () {
    final r = rate([], []);
    expect(r.score, 100);
    expect(r.isProvisional, isTrue);
    expect(r.penalties.keys, containsAll(PenaltyKey.all));
  });

  test('clean trips keep a perfect score and stop being provisional', () {
    final r = rate([trip('a'), trip('b'), trip('c')], []);
    expect(r.score, 100);
    expect(r.tripsCounted, 3);
    expect(r.isProvisional, isFalse);
  });

  test('worked example matches docs/rating_algorithm.md', () {
    // 1 trip 100 km, 1 violation 20% over for 60s, 1 harsh event
    final t = trip('a', daysAgo: 0, harsh: 1);
    final v = violation('a', daysAgo: 0, speed: 96, limit: 80, sec: 60);
    final r = rate([t], [v]);
    expect(r.details[PenaltyKey.frequency]!.points, closeTo(3.0, 1e-9));
    expect(r.details[PenaltyKey.duration]!.points, closeTo(1.0, 1e-9));
    expect(r.details[PenaltyKey.magnitude]!.points, closeTo(2.0, 1e-9)); // (20/10)^2 * 0.5
    expect(r.details[PenaltyKey.harshEvents]!.points, closeTo(2.0, 1e-9));
    expect(r.details[PenaltyKey.highRiskZone]!.points, 0);
    expect(r.score, 92.0);
  });

  test('one Gerik-style event (114.7 km/h on a 60 km/h curve) costs a lot', () {
    final r = rate([trip('a', daysAgo: 0)],
        [violation('a', daysAgo: 0, speed: 114.7, limit: 60, sec: 60, highRisk: true)]);
    expect(r.details[PenaltyKey.magnitude]!.isCapped, isTrue);
    expect(r.score, lessThan(80)); // drops out of the green band
  });

  test('high-risk-zone speeding costs more than the same event elsewhere', () {
    final normal = rate([trip('a')], [violation('a')]);
    final curve = rate([trip('a')], [violation('a', highRisk: true)]);
    expect(curve.score, lessThan(normal.score));
  });

  test('time decay: the same event 60 days ago hurts less than yesterday', () {
    final recent = rate([trip('a', daysAgo: 1)], [violation('a', daysAgo: 1)]);
    final old = rate([trip('a', daysAgo: 60)], [violation('a', daysAgo: 60)]);
    expect(old.score, greaterThan(recent.score));
  });

  test('decay weight halves every half-life', () {
    expect(engine.decayWeight(Duration.zero), 1);
    expect(engine.decayWeight(const Duration(days: 30)), closeTo(0.5, 1e-9));
    expect(engine.decayWeight(const Duration(days: 60)), closeTo(0.25, 1e-9));
  });

  test('per-100 km normalisation: more clean driving improves the score', () {
    final few = rate([trip('a')], [violation('a')]);
    final many = rate(
      [trip('a'), for (var i = 0; i < 9; i++) trip('x$i')],
      [violation('a')],
    );
    expect(many.score, greaterThan(few.score));
  });

  test('short exposure uses the minimum distance floor', () {
    final tiny = rate([trip('a', km: 5)], [violation('a')]);
    final hundred = rate([trip('a', km: 100)], [violation('a')]);
    expect(tiny.score, hundred.score);
  });

  test('poor-GPS and short trips are excluded with their violations', () {
    final badGps = trip('bad', accuracy: 60);
    final short = Trip(
      id: 'short',
      busId: busId,
      userId: 'u',
      startTime: now,
      endTime: now.add(const Duration(minutes: 2)),
      status: TripStatus.completed,
      distanceKm: 1,
    );
    final r = rate(
      [trip('a'), badGps, short],
      [violation('bad', speed: 140), violation('short', speed: 140)],
    );
    expect(r.tripsCounted, 1);
    expect(r.tripsExcluded, 2);
    expect(r.violationsCounted, 0);
    expect(r.score, 100);
  });

  test('violations without a matching trip (e.g. old seed data) are ignored', () {
    final r = rate([trip('a')], [violation('')]);
    expect(r.violationsCounted, 0);
  });

  test('other buses and data outside the 90-day window are ignored', () {
    final other = Violation(
      tripId: 'a',
      busId: 'bus_2',
      userId: 'u',
      timestamp: now,
      location: const GeoPoint(0, 0),
      speedKmh: 150,
      limitKmh: 80,
      severity: Severity.critical,
    );
    final r = rate([trip('a'), trip('old', daysAgo: 120)],
        [other, violation('old', daysAgo: 120)]);
    expect(r.tripsCounted, 1);
    expect(r.score, 100);
  });

  test('counts violations in the last 30 days for the explanation', () {
    final r = rate(
      [trip('a', daysAgo: 5), trip('b', daysAgo: 45)],
      [violation('a', daysAgo: 5), violation('a', daysAgo: 5), violation('b', daysAgo: 45)],
    );
    expect(r.violationsCounted, 3);
    expect(r.violationsLast30Days, 2);
  });

  test('score never goes below 0', () {
    final trips = [trip('a', harsh: 50)];
    final vs = [
      for (var i = 0; i < 40; i++)
        violation('a', speed: 150, limit: 60, sec: 600, highRisk: true),
    ];
    final r = rate(trips, vs);
    expect(r.score, 0);
    expect(r.details.values.every((d) => d.isCapped), isTrue);
  });

  test('trend: same-day recalculation replaces, max length is kept', () {
    var trend = <RatingPoint>[];
    for (var d = 0; d < 20; d++) {
      trend = RatingEngine.appendTrend(
          trend, RatingPoint(date: now.add(Duration(days: d)), score: 90));
    }
    expect(trend.length, Rating.maxTrendPoints);
    final sameDay = RatingEngine.appendTrend(
        trend, RatingPoint(date: trend.last.date.add(const Duration(hours: 1)), score: 50));
    expect(sameDay.length, Rating.maxTrendPoints);
    expect(sameDay.last.score, 50);
  });

  test('toRating keeps the shared model fields', () {
    final r = rate([trip('a'), trip('b'), trip('c')], [violation('a')]);
    final rating = r.toRating();
    expect(rating.busId, busId);
    expect(rating.score, r.score);
    expect(rating.penalties.length, 5);
    expect(rating.trend.single.score, r.score);
  });

  group('ScoreExplanation', () {
    test('sorts by biggest penalty and writes the 30-day sentence', () {
      final r = rate([trip('a')],
          [violation('a', speed: 120, limit: 60, highRisk: true)]);
      final ex = ScoreExplanation.fromResult(r);
      expect(ex.items.first.points, greaterThanOrEqualTo(ex.items.last.points));
      expect(ex.highlights.first, '1 speeding event logged in the last 30 days');
      expect(ex.isProvisional, isTrue);
      expect(ex.summary, startsWith('Provisional'));
    });

    test('works from a stored rating only', () {
      final rating = Rating(
        busId: busId,
        score: 68,
        penalties: const {PenaltyKey.frequency: 12, PenaltyKey.magnitude: 20},
        tripsCounted: 12,
        violationsLast30Days: 4,
        updatedAt: now,
      );
      final ex = ScoreExplanation.fromRating(rating);
      expect(ex.band, ScoreBand.moderate);
      expect(ex.items.first.key, PenaltyKey.magnitude);
      expect(ex.items.first.share, 1.0);
      expect(ex.highlights.first, '4 speeding events logged in the last 30 days');
    });
  });
}