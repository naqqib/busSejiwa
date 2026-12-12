import 'package:bussejiwa/core/models/models.dart';
import 'package:bussejiwa/features/rating/rating_config.dart';
import 'package:bussejiwa/features/rating/rating_engine.dart';
import 'package:bussejiwa/features/rating/score_explanation.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

final now = DateTime(2026, 11, 29, 12);
const busId = 'bus_1';

Trip trip(String id,
    {int daysAgo = 1, int hour = 0, double km = 100, int harsh = 0, double accuracy = 6}) {
  // hour: start some hours earlier, so trips on the same day dont overlap
  final start = now.subtract(Duration(days: daysAgo, hours: hour * 2));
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

// default road: state road (secondary), limit 80, counts after 1 min
Violation violation(String tripId,
    {int daysAgo = 1,
    double speed = 90,
    double limit = 80,
    int sec = 90,
    bool highRisk = false,
    String? road = 'secondary'}) {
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
    roadClass: road,
  );
}

void main() {
  // the app uses each road's own limit (saved with every violation)
  const engine = RatingEngine();

  RatingResult rate(List<Trip> trips, List<Violation> violations) =>
      engine.calculate(busId: busId, trips: trips, violations: violations, now: now);

  test('caps add up to 100', () {
    expect(RatingConfig.standard.totalCap, 100);
  });

  test('no trips means not rated', () {
    final r = rate([], []);
    expect(r.notRated, isTrue);
    expect(r.isProvisional, isTrue);
    expect(ScoreExplanation.fromResult(r).notRated, isTrue);
    expect(r.penalties.keys, containsAll(PenaltyKey.all));
  });

  test('clean trips keep a perfect score and stop being provisional', () {
    final r = rate([trip('a'), trip('b', hour: 1), trip('c', hour: 2)], []);
    expect(r.score, 100);
    expect(r.tripsCounted, 3);
    expect(r.isProvisional, isFalse);
  });

  test('worked example matches docs/rating_algorithm.md', () {
    // 1 trip 100 km, 1 violation 20% over for 60s (harsh braking is ignored)
    final t = trip('a', daysAgo: 0, harsh: 1);
    final v = violation('a', daysAgo: 0, speed: 96, limit: 80, sec: 60);
    final r = rate([t], [v]);
    expect(r.details[PenaltyKey.frequency]!.points, closeTo(3.0, 1e-9));
    expect(r.details[PenaltyKey.duration]!.points, closeTo(0.5, 1e-9));
    expect(r.details[PenaltyKey.magnitude]!.points, closeTo(3.0, 1e-9)); // 20%+ over
    expect(r.details.length, 3); // only speed
    expect(r.score, 93.5); // 100 - 3 - 0.5 - 3
  });

  test('one Gerik-style event (114.7 km/h on a 60 km/h curve) costs a lot', () {
    final r = rate([trip('a', daysAgo: 0)],
        [violation('a', daysAgo: 0, speed: 114.7, limit: 60, sec: 60, highRisk: true)]);
    expect(r.details[PenaltyKey.magnitude]!.points, closeTo(10.0, 1e-9)); // 50%+ over
    expect(r.score, 86.5); // 100 - 3 - 0.5 - 10
  });

  test('small speeding (under 20% over) gets no extra points', () {
    final r = rate([trip('a', daysAgo: 0)],
        [violation('a', daysAgo: 0, speed: 88, limit: 80)]); // 10% over
    expect(r.details[PenaltyKey.magnitude]!.points, 0);
    expect(r.notRated, isFalse);
  });

  group('grace time by road type', () {
    int countedAfter(String? road, double limit, int sec) => rate([trip('a')],
            [violation('a', speed: limit * 1.1, limit: limit, sec: sec, road: road)])
        .violationsCounted;

    test('expressway (motorway, 90): 2 min forgiven, 3 min counts', () {
      expect(countedAfter('motorway', 90, 120), 0);
      expect(countedAfter('motorway', 90, 180), 1);
    });

    test('main road (trunk / primary, 80): 1.5 min forgiven, 2 min counts', () {
      expect(countedAfter('trunk', 80, 90), 0);
      expect(countedAfter('trunk', 80, 120), 1);
      expect(countedAfter('primary', 80, 90), 0);
      expect(countedAfter('primary', 80, 120), 1);
      expect(countedAfter('primary_link', 80, 120), 1);
    });

    test('state road (secondary, 80): 50 s forgiven, 1 min counts', () {
      expect(countedAfter('secondary', 80, 50), 0);
      expect(countedAfter('secondary', 80, 60), 1);
    });

    test('town / taman / station: 20 s forgiven, 30 s counts', () {
      for (final road in ['tertiary', 'residential', 'service', 'unclassified']) {
        expect(countedAfter(road, 60, 20), 0, reason: road);
        expect(countedAfter(road, 60, 30), 1, reason: road);
      }
    });

    test('old data without road type: guessed from the limit', () {
      final engine = const RatingEngine();
      expect(engine.graceSecFor(limitKmh: 90), 180);
      expect(engine.graceSecFor(limitKmh: 80), 120);
      expect(engine.graceSecFor(limitKmh: 60), 30);
    });

    test('curves are not special: short speeding on a curve is forgiven too', () {
      final r = rate([trip('a')], [violation('a', sec: 10, highRisk: true)]);
      expect(r.violationsCounted, 0);
    });

    test('dangerously fast (50%+ over) always counts, even if short', () {
      final r = rate([trip('a')], [violation('a', speed: 125, limit: 80, sec: 5, road: 'motorway')]);
      expect(r.violationsCounted, 1);
    });
  });

  group('road limits (what the app uses)', () {
    test('the app uses each road\'s own limit', () {
      expect(RatingConfig.standard.fixedLimitKmh, isNull);
    });

    test('75 km/h on a 60 road for 1 min counts (25% over), on an 80 road it is fine', () {
      final town = rate([trip('a', daysAgo: 0)],
          [violation('a', daysAgo: 0, speed: 75, limit: 60, sec: 60)]);
      expect(town.violationsCounted, 1);
      expect(town.details[PenaltyKey.magnitude]!.points, closeTo(3.0, 1e-9));
      final federal = rate([trip('a')], [violation('a', speed: 75, limit: 80, sec: 60)]);
      expect(federal.violationsCounted, 0);
    });

    test('90 km/h on a 60 road (50% over) counts straight away, -10 extra', () {
      final r = rate([trip('a', daysAgo: 0)],
          [violation('a', daysAgo: 0, speed: 90, limit: 60, sec: 5)]);
      expect(r.violationsCounted, 1);
      expect(r.details[PenaltyKey.magnitude]!.points, closeTo(10.0, 1e-9));
    });

    test('violation saved without a limit uses 60 (no road found)', () {
      expect(engine.limitFor(violation('a', limit: 0)), 60);
      final r = rate([trip('a')], [violation('a', speed: 70, limit: 0, sec: 60)]);
      expect(r.violationsCounted, 1);
    });

    test('two phones, one without a limit: uses the phone that has one', () {
      final r = rate([trip('a'), trip('b')], [
        violation('a', speed: 75, limit: 60, sec: 60),
        violation('b', speed: 75, limit: 0, sec: 60),
      ]);
      expect(r.violationsCounted, 1);
    });
  });

  group('fixed 80 km/h limit (optional setting)', () {
    const fixed = RatingEngine(RatingConfig(fixedLimitKmh: 80));
    RatingResult rateFixed(List<Violation> vs) => fixed.calculate(
        busId: busId, trips: [trip('a', daysAgo: 0)], violations: vs, now: now);

    test('75 km/h is fine, even where the road limit is 60', () {
      final r = rateFixed([violation('a', daysAgo: 0, speed: 75, limit: 60, sec: 120)]);
      expect(r.violationsCounted, 0);
      expect(r.score, 100);
    });

    test('90 km/h on a town road: 30 s counts, under 30 s is forgiven', () {
      expect(rateFixed([violation('a', daysAgo: 0, speed: 90, sec: 20, road: 'tertiary')])
          .violationsCounted, 0);
      expect(rateFixed([violation('a', daysAgo: 0, speed: 90, sec: 30, road: 'tertiary')])
          .violationsCounted, 1);
    });

    test('96 km/h (20% over 80) for 1 min: 100 - 3 - 0.5 - 3 = 93.5', () {
      final r = rateFixed([violation('a', daysAgo: 0, speed: 96, limit: 60, sec: 60)]);
      expect(r.score, 93.5);
    });

    test('120 km/h (50% over 80) counts straight away, -10 extra', () {
      final r = rateFixed([violation('a', daysAgo: 0, speed: 120, sec: 5)]);
      expect(r.violationsCounted, 1);
      expect(r.details[PenaltyKey.magnitude]!.points, closeTo(10.0, 1e-9));
    });
  });

  group('many phones on the same bus', () {
    final start = now.subtract(const Duration(hours: 3));
    Trip phone(String id, int minutes, double km) => Trip(
          id: id,
          busId: busId,
          userId: id,
          startTime: start,
          endTime: start.add(Duration(minutes: minutes)),
          status: TripStatus.completed,
          distanceKm: km,
          avgGpsAccuracyM: 6,
        );
    Violation seen(String tripId, int atMinute, {double speed = 90, int sec = 60}) =>
        Violation(
          tripId: tripId,
          busId: busId,
          userId: tripId,
          timestamp: start.add(Duration(minutes: atMinute)),
          location: const GeoPoint(5.4, 100.3),
          speedKmh: speed,
          limitKmh: 80,
          durationSec: sec,
          severity: Severity.warning,
          roadClass: 'secondary',
        );

    test('5 phones on one ride = same score as 1 phone', () {
      final one = rate([phone('p0', 60, 60)], [seen('p0', 10)]);
      final five = rate(
        [for (var i = 0; i < 5; i++) phone('p$i', 60, 60)],
        [for (var i = 0; i < 5; i++) seen('p$i', 10)],
      );
      expect(five.tripsCounted, 1);
      expect(five.violationsCounted, 1);
      expect(five.distanceKm, closeTo(60, 1e-6));
      expect(five.score, one.score);
    });

    test('one person gets off early: ride and speeding still counted once', () {
      // A rides 20 min (20 km), B rides the whole 60 min (60 km).
      // both see the speeding at minute 5, only B sees the one at minute 40.
      final r = rate(
        [phone('A', 20, 20), phone('B', 60, 60)],
        [seen('A', 5), seen('B', 5), seen('B', 40)],
      );
      expect(r.tripsCounted, 1);
      expect(r.violationsCounted, 2);
      expect(r.distanceKm, closeTo(60, 1e-6));
    });

    test('phones that disagree a little are averaged', () {
      final r = rate(
        [phone('A', 60, 60), phone('B', 60, 60)],
        [seen('A', 10, speed: 94), seen('B', 10, speed: 98)], // avg 96 = 20% over
      );
      expect(r.violationsCounted, 1);
      // ride was 3 hours ago, so decay makes it a tiny bit under 3
      expect(r.details[PenaltyKey.magnitude]!.points, closeTo(3.0, 0.05));
    });

    test('two separate rides at different times are both counted', () {
      final later = Trip(
        id: 'later',
        busId: busId,
        userId: 'x',
        startTime: start.add(const Duration(hours: 2)),
        endTime: start.add(const Duration(hours: 3)),
        status: TripStatus.completed,
        distanceKm: 60,
        avgGpsAccuracyM: 6,
      );
      final r = rate([phone('A', 60, 60), later], [seen('A', 10)]);
      expect(r.tripsCounted, 2);
      expect(r.distanceKm, closeTo(120, 1e-6));
    });
  });

  test('time decay: the same event 20 days ago hurts less than yesterday', () {
    final recent = rate([trip('a', daysAgo: 1)], [violation('a', daysAgo: 1)]);
    final old = rate([trip('a', daysAgo: 20)], [violation('a', daysAgo: 20)]);
    expect(old.score, greaterThan(recent.score));
  });

  test('decay weight halves every half-life', () {
    expect(engine.decayWeight(Duration.zero), 1);
    expect(engine.decayWeight(const Duration(days: 15)), closeTo(0.5, 1e-9));
    expect(engine.decayWeight(const Duration(days: 30)), closeTo(0.25, 1e-9));
  });

  test('per-100 km normalisation: more clean driving improves the score', () {
    final few = rate([trip('a')], [violation('a')]);
    final many = rate(
      [trip('a'), for (var i = 0; i < 9; i++) trip('x$i', hour: i + 1)],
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

  test('other buses and data outside the 45-day window are ignored', () {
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
    final r = rate([trip('a'), trip('old', daysAgo: 50)],
        [other, violation('old', daysAgo: 50)]);
    expect(r.tripsCounted, 1);
    expect(r.score, 100);
  });

  test('counts violations in the last 30 days for the explanation', () {
    final r = rate(
      [trip('a', daysAgo: 5), trip('b', daysAgo: 40)],
      [violation('a', daysAgo: 5), violation('a', daysAgo: 5), violation('b', daysAgo: 40)],
    );
    expect(r.violationsCounted, 3);
    expect(r.violationsLast30Days, 2);
  });

  test('score never goes below 0', () {
    final trips = [trip('a')];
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
    final r = rate([trip('a'), trip('b', hour: 1), trip('c', hour: 2)], [violation('a')]);
    final rating = r.toRating();
    expect(rating.busId, busId);
    expect(rating.score, r.score);
    expect(rating.penalties.length, 3);
    expect(rating.trend.single.score, r.score);
  });

  group('harsh braking: no points, flag only', () {
    Trip hoursAgo(String id, int hours, int harsh) {
      final start = now.subtract(Duration(hours: hours));
      return Trip(
        id: id,
        busId: busId,
        userId: 'u',
        startTime: start,
        endTime: start.add(const Duration(minutes: 30)),
        status: TripStatus.completed,
        distanceKm: 20,
        avgGpsAccuracyM: 6,
        harshEventCount: harsh,
      );
    }

    test('harsh braking never takes points off', () {
      final r = rate([hoursAgo('a', 2, 20)], []);
      expect(r.score, 100);
    });

    test('5 harsh events within 24 hours = flagged', () {
      final r = rate([hoursAgo('a', 2, 3), hoursAgo('b', 10, 2)], []);
      expect(r.harshEventsRecent, 5);
      expect(r.harshFlagged, isTrue);
      expect(r.toRating().harshFlagged, isTrue);
    });

    test('4 harsh events within 24 hours = not flagged', () {
      final r = rate([hoursAgo('a', 2, 4)], []);
      expect(r.harshFlagged, isFalse);
    });

    test('many harsh events spread over days = not flagged', () {
      final r = rate([
        hoursAgo('a', 2, 2),
        hoursAgo('b', 30, 3), // older than 24 h
        hoursAgo('c', 60, 4),
      ], []);
      expect(r.harshEventsRecent, 2);
      expect(r.harshFlagged, isFalse);
    });

    test('two phones on the same ride: harsh events counted once', () {
      final start = now.subtract(const Duration(hours: 2));
      Trip phone(String id) => Trip(
            id: id,
            busId: busId,
            userId: id,
            startTime: start,
            endTime: start.add(const Duration(minutes: 30)),
            status: TripStatus.completed,
            distanceKm: 20,
            avgGpsAccuracyM: 6,
            harshEventCount: 3,
          );
      final r = rate([phone('p1'), phone('p2')], []);
      expect(r.harshEventsRecent, 3);
      expect(r.harshFlagged, isFalse);
    });
  });

  group('ScoreExplanation', () {
    test('sorts by biggest penalty and writes the 30-day sentence', () {
      final r = rate([trip('a')],
          [violation('a', speed: 120, limit: 60, highRisk: true)]);
      final ex = ScoreExplanation.fromResult(r);
      expect(ex.items.first.points, greaterThanOrEqualTo(ex.items.last.points));
      expect(ex.highlights.first, '1 speeding event counted in the last 30 days');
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
      expect(ex.items.first.share, closeTo(20 / 30, 1e-9));
      expect(ex.highlights.first, '4 speeding events logged in the last 30 days');
    });
  });
}