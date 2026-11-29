import 'package:bussejiwa/core/models/models.dart';
import 'package:bussejiwa/features/rating/rating_engine.dart';
import 'package:bussejiwa/features/test_data/east_west_highway.dart';
import 'package:bussejiwa/features/test_data/gps_trace_simulator.dart';
import 'package:bussejiwa/features/test_data/trace_analyzer.dart';
import 'package:flutter_test/flutter_test.dart';

final start = DateTime(2026, 11, 1, 8);

List<AnalyzedTrip> driveMany(DriverProfile profile, int trips, {int seedBase = 0}) {
  const analyzer = TraceAnalyzer();
  return [
    for (var n = 0; n < trips; n++)
      analyzer.analyze(
        GpsTraceSimulator(
          route: n.isEven ? eastWestHighwayGerikToJeli : eastWestHighwayJeliToGerik,
          profile: profile,
          start: start.add(Duration(days: 2 * n)),
          seed: seedBase + n,
        ).generate(),
        tripId: '${profile.name}_$n',
        busId: profile.name,
        userId: 'tester',
      ),
  ];
}

double scoreFor(DriverProfile profile, int trips) {
  final analyzed = driveMany(profile, trips, seedBase: 100);
  return const RatingEngine()
      .calculate(
        busId: profile.name,
        trips: analyzed.map((a) => a.trip).toList(),
        violations: analyzed.expand((a) => a.violations).toList(),
        now: start.add(Duration(days: 2 * trips)),
      )
      .score;
}

void main() {
  group('East-West Highway route', () {
    test('is roughly the Gerik-Jeli distance and has high-risk sections', () {
      final r = eastWestHighwayGerikToJeli;
      expect(r.lengthKm, inInclusiveRange(70, 130));
      expect(r.waypoints.where((w) => w.highRisk), isNotEmpty);
    });

    test('reversed route keeps each leg\'s limit', () {
      final fwd = eastWestHighwayGerikToJeli;
      final back = eastWestHighwayJeliToGerik;
      expect(back.lengthKm, closeTo(fwd.lengthKm, 1e-6));
      for (final km in [1.0, 20.0, 30.0, 50.0, 70.0]) {
        expect(back.legAt(fwd.lengthKm - km).limitKmh, fwd.legAt(km).limitKmh,
            reason: 'at $km km');
      }
    });
  });

  group('GpsTraceSimulator', () {
    test('same seed gives the same trace', () {
      List<double> run() => GpsTraceSimulator(
            route: eastWestHighwayGerikToJeli,
            profile: DriverProfile.moderate,
            start: start,
            seed: 7,
          ).generate().map((s) => s.speedKmh).toList();
      expect(run(), run());
    });

    test('drives the whole route, starts and ends slow, sane values', () {
      final trace = GpsTraceSimulator(
        route: eastWestHighwayGerikToJeli,
        profile: DriverProfile.safe,
        start: start,
      ).generate();
      expect(trace.last.distanceKm, closeTo(eastWestHighwayGerikToJeli.lengthKm, 0.01));
      expect(trace.first.trueSpeedKmh, lessThan(10));
      expect(trace.last.trueSpeedKmh, lessThan(10));
      expect(trace.every((s) => s.speedKmh >= 0 && s.speedKmh < 150), isTrue);
      expect(trace.every((s) => s.accuracyM > 0), isTrue);
      // ~85 km at bus speeds: between 1 and 2.5 hours.
      final hours = trace.last.timestamp.difference(trace.first.timestamp).inMinutes / 60;
      expect(hours, inInclusiveRange(1, 2.5));
    });

    test('reckless drivers spend more time above the limit than safe ones', () {
      int secondsOver(DriverProfile p) => GpsTraceSimulator(
            route: eastWestHighwayGerikToJeli,
            profile: p,
            start: start,
            seed: 3,
          ).generate().where((s) => s.trueSpeedKmh > s.limitKmh + 3).length;
      expect(secondsOver(DriverProfile.reckless),
          greaterThan(secondsOver(DriverProfile.safe)));
    });
  });

  group('TraceAnalyzer', () {
    test('produces a completed trip with matching counts', () {
      final a = driveMany(DriverProfile.reckless, 1).single;
      expect(a.trip.status, TripStatus.completed);
      expect(a.trip.violationCount, a.violations.length);
      expect(a.trip.distanceKm, inInclusiveRange(75, 95));
      expect(a.violations, isNotEmpty);
      for (final v in a.violations) {
        expect(v.speedKmh, greaterThan(v.limitKmh));
        expect(v.durationSec, greaterThanOrEqualTo(3));
        expect(v.tripId, a.trip.id);
      }
    });

    test('poor-GPS trip is discarded', () {
      final trace = GpsTraceSimulator(
        route: eastWestHighwayGerikToJeli,
        profile: DriverProfile.reckless,
        start: start,
        forcePoorGps: true,
      ).generate();
      final a = const TraceAnalyzer()
          .analyze(trace, tripId: 't', busId: 'b', userId: 'u');
      expect(a.trip.status, TripStatus.discarded);
      expect(a.violations, isEmpty); // poor readings never raise alerts
    });

    test('severity placeholders escalate with excess', () {
      expect(TraceAnalyzer.severityFor(8), Severity.warning);
      expect(TraceAnalyzer.severityFor(20), Severity.danger);
      expect(TraceAnalyzer.severityFor(91), Severity.critical);
    });
  });

  test('end to end: the three driver profiles land in different bands', () {
    final safe = scoreFor(DriverProfile.safe, 10);
    final moderate = scoreFor(DriverProfile.moderate, 8);
    final reckless = scoreFor(DriverProfile.reckless, 6);
    // ignore: avoid_print
    print('safe=$safe moderate=$moderate reckless=$reckless');
    expect(safe, greaterThanOrEqualTo(80));
    expect(reckless, lessThan(60));
    expect(safe, greaterThan(moderate));
    expect(moderate, greaterThan(reckless));
  });
}