import 'package:bussejiwa/core/models/violation.dart';
import 'package:bussejiwa/features/rating/speed_severity.dart';
import 'package:bussejiwa/features/speed_alert/speed_compliance_tracker.dart';
import 'package:bussejiwa/features/speed_alert/speed_zone.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  ResolvedSpeedLimit makeLimit({
    double limit = 80,
    String road = 'Federal Route 1',
    bool highRisk = false,
  }) {
    final resolved = ResolvedSpeedLimit(
      effectiveLimitKmh: limit,
      roadLimitKmh: limit,
      busClassCapKmh: limit,
      source: LimitSource.explicitMaxspeed,
      roadName: road,
      reason: 'OSM maxspeed (${limit.toInt()} km/h)',
      busClassRule: 'Express Bus • Cap ${limit.toInt()} km/h',
      isHighRiskZone: highRisk,
      confidence: 0.9,
    );
    return resolved;
  }

  group('SpeedComplianceTracker', () {
    test('ignores poor GPS accuracy (>30 m)', () {
      final tracker = SpeedComplianceTracker();
      final t0 = DateTime(2026, 12, 8, 9, 0, 0);

      final update = tracker.processSample(
        lat: 3.1,
        lng: 101.7,
        speedKmh: 120,
        accuracyM: 45,
        resolvedLimit: makeLimit(limit: 80),
        timestamp: t0,
      );

      expect(update.ignoredPoorAccuracy, isTrue);
      expect(update.alertToTrigger, isNull);
      expect(tracker.violationCount, 0);
    });

    test('filters short <3s spikes and logs sustained episode with duration & highRiskZone', () {
      final tracker = SpeedComplianceTracker();
      final t0 = DateTime(2026, 12, 8, 9, 0, 0);
      final limit = makeLimit(limit: 50, road: 'Gerik Curve', highRisk: true);

      // Short 2-second spike should NOT log a violation
      tracker.processSample(
        lat: 5.5,
        lng: 101.3,
        speedKmh: 60,
        resolvedLimit: limit,
        timestamp: t0,
      );
      tracker.processSample(
        lat: 5.5,
        lng: 101.3,
        speedKmh: 60,
        resolvedLimit: limit,
        timestamp: t0.add(const Duration(seconds: 2)),
      );
      final spikeEnd = tracker.processSample(
        lat: 5.5,
        lng: 101.3,
        speedKmh: 30, // avg (60+60+30)/3 = 50 <= 53 -> closes spike at 2.5s (<3s)
        resolvedLimit: limit,
        timestamp: t0.add(const Duration(seconds: 2, milliseconds: 500)),
      );
      expect(spikeEnd.completedEpisode, isNull);
      expect(tracker.violationCount, 0);

      // Sustained 6-second breach -> triggers alert & completes Violation episode
      final t1 = t0.add(const Duration(seconds: 10));
      final u0 = tracker.processSample(
        lat: 5.5,
        lng: 101.3,
        speedKmh: 60,
        resolvedLimit: limit,
        timestamp: t1,
        skipSmoothing: true,
      );
      expect(u0.alertToTrigger, Severity.danger); // +10 km/h = 20% over 50

      final u1 = tracker.processSample(
        lat: 5.501,
        lng: 101.301,
        speedKmh: 76, // 50%+ over = critical
        resolvedLimit: limit,
        timestamp: t1.add(const Duration(seconds: 4)),
        skipSmoothing: true,
      );
      expect(u1.alertToTrigger, Severity.critical);
      expect(u1.currentSeverity, Severity.critical);

      final u2 = tracker.processSample(
        lat: 5.502,
        lng: 101.302,
        speedKmh: 45,
        resolvedLimit: limit,
        timestamp: t1.add(const Duration(seconds: 6)),
        skipSmoothing: true,
      );

      expect(u2.completedEpisode, isNotNull);
      final ep = u2.completedEpisode!;
      expect(ep.durationSec, 6);
      expect(ep.peakSpeedKmh, 76);
      expect(ep.limitKmh, 50);
      expect(ep.highRiskZone, isTrue);
      expect(ep.roadName, 'Gerik Curve');
      expect(ep.severity, Severity.critical);
      expect(tracker.violationCount, 1);
    });

    test('escalates alert from warning to danger to critical and flushes open episode', () {
      final tracker = SpeedComplianceTracker();
      final t0 = DateTime(2026, 12, 8, 9, 0, 0);
      final limit = makeLimit(limit: 80);

      // 85 km/h over 80 (+5 km/h > 3 tolerance) -> warning after 3s sustained
      final first = tracker.processSample(
        lat: 3.0,
        lng: 101.7,
        speedKmh: 85,
        resolvedLimit: limit,
        timestamp: t0,
      );
      expect(first.alertToTrigger, isNull);
      final warn = tracker.processSample(
        lat: 3.0,
        lng: 101.7,
        speedKmh: 86,
        resolvedLimit: limit,
        timestamp: t0.add(const Duration(seconds: 3)),
      );
      expect(warn.alertToTrigger, Severity.warning);

      // danger now (96+ on 80)
      final danger = tracker.processSample(
        lat: 3.0,
        lng: 101.7,
        speedKmh: 97,
        resolvedLimit: limit,
        timestamp: t0.add(const Duration(seconds: 5)),
        skipSmoothing: true,
      );
      expect(danger.alertToTrigger, Severity.danger);

      // Same level does not re-trigger
      final repeat = tracker.processSample(
        lat: 3.0,
        lng: 101.7,
        speedKmh: 98,
        resolvedLimit: limit,
        timestamp: t0.add(const Duration(seconds: 6)),
        skipSmoothing: true,
      );
      expect(repeat.alertToTrigger, isNull);

      // Flush closes open episode
      final flushed = tracker.flush(t0.add(const Duration(seconds: 8)));
      expect(flushed, isNotNull);
      expect(flushed!.durationSec, 8);
      expect(flushed.severity, Severity.danger);
    });

    test('emits normal, approaching, and overspeed compliance states', () {
      final tracker = SpeedComplianceTracker();
      final t0 = DateTime(2026, 12, 8, 9, 0, 0);
      final limit = makeLimit(limit: 80);

      final normal = tracker.processSample(
        lat: 3.0,
        lng: 101.7,
        speedKmh: 70,
        resolvedLimit: limit,
        timestamp: t0,
        skipSmoothing: true,
      );
      expect(normal.state, ComplianceState.normal);

      final approaching = tracker.processSample(
        lat: 3.0,
        lng: 101.7,
        speedKmh: 78, // within 5 km/h below 80, not over +3 tolerance
        resolvedLimit: limit,
        timestamp: t0.add(const Duration(seconds: 2)),
        skipSmoothing: true,
      );
      expect(approaching.state, ComplianceState.approaching);
      expect(approaching.completedEpisode, isNull);

      final overspeed = tracker.processSample(
        lat: 3.0,
        lng: 101.7,
        speedKmh: 88,
        resolvedLimit: limit,
        timestamp: t0.add(const Duration(seconds: 4)),
        skipSmoothing: true,
      );
      expect(overspeed.state, ComplianceState.overspeed);
      expect(overspeed.isDebouncedOverspeed, isTrue);
    });

    test('keeps isDebouncedOverspeed false until 3 consecutive seconds over limit', () {
      final tracker = SpeedComplianceTracker();
      final t0 = DateTime(2026, 12, 8, 9, 0, 0);
      final limit = makeLimit(limit: 60);

      final s0 = tracker.processSample(
        lat: 3.0,
        lng: 101.7,
        speedKmh: 75,
        resolvedLimit: limit,
        timestamp: t0,
      );
      expect(s0.state, ComplianceState.overspeed);
      expect(s0.isDebouncedOverspeed, isFalse);
      expect(s0.alertToTrigger, isNull);

      final s1 = tracker.processSample(
        lat: 3.0,
        lng: 101.7,
        speedKmh: 75,
        resolvedLimit: limit,
        timestamp: t0.add(const Duration(seconds: 2)),
      );
      expect(s1.isDebouncedOverspeed, isFalse);
      expect(s1.alertToTrigger, isNull);

      final s2 = tracker.processSample(
        lat: 3.0,
        lng: 101.7,
        speedKmh: 75,
        resolvedLimit: limit,
        timestamp: t0.add(const Duration(seconds: 3)),
      );
      expect(s2.isDebouncedOverspeed, isTrue);
      expect(s2.alertToTrigger, Severity.danger);
    });

    test('severityFor matches SpeedSeverity.of thresholds strictly', () {
      for (final limit in [50.0, 60.0, 80.0]) {
        for (final speed in [55.0, 65.0, 72.0, 88.0, 96.0, 119.0, 120.0]) {
          expect(
            SpeedComplianceTracker.severityFor(speed, limit),
            SpeedSeverity.of(speed, limitKmh: limit),
          );
        }
      }
    });

    test('activeEpisodeSnapshot exposes ongoing debounced overspeed without mutating violationCount', () {
      final tracker = SpeedComplianceTracker();
      final t0 = DateTime(2026, 12, 8, 9, 0, 0);
      final limit = makeLimit(limit: 60, road: 'PLUS Highway');

      // Normal sample -> null
      tracker.processSample(
        lat: 3.1,
        lng: 101.7,
        speedKmh: 55,
        resolvedLimit: limit,
        timestamp: t0,
        skipSmoothing: true,
      );
      expect(tracker.activeEpisodeSnapshot(t0), isNull);

      // Initial overspeed sample (< 3s debounce) -> still null
      tracker.processSample(
        lat: 3.1,
        lng: 101.7,
        speedKmh: 95,
        resolvedLimit: limit,
        timestamp: t0.add(const Duration(seconds: 1)),
      );
      expect(
        tracker.activeEpisodeSnapshot(t0.add(const Duration(seconds: 1))),
        isNull,
      );

      tracker.processSample(
        lat: 3.1005,
        lng: 101.7005,
        speedKmh: 95,
        resolvedLimit: limit,
        timestamp: t0.add(const Duration(seconds: 2)),
      );

      // Debounced (>= 3s, 3-sample window filled at 95) -> returns live snapshot
      final t4 = t0.add(const Duration(seconds: 4));
      tracker.processSample(
        lat: 3.101,
        lng: 101.701,
        speedKmh: 95,
        resolvedLimit: limit,
        timestamp: t4,
      );
      final snap = tracker.activeEpisodeSnapshot(t4);
      expect(snap, isNotNull);
      expect(snap!.peakSpeedKmh, 95.0);
      expect(snap.limitKmh, 60.0);
      expect(snap.durationSec, 3);
      expect(snap.severity, Severity.critical);
      expect(tracker.violationCount, 0);

      // Returning below limit closes episode and clears snapshot
      final t8 = t0.add(const Duration(seconds: 8));
      final closedUpdate = tracker.processSample(
        lat: 3.102,
        lng: 101.702,
        speedKmh: 50,
        resolvedLimit: limit,
        timestamp: t8,
        skipSmoothing: true,
      );
      expect(closedUpdate.completedEpisode, isNotNull);
      expect(tracker.activeEpisodeSnapshot(t8), isNull);
      expect(tracker.violationCount, 1);

      // Manual skipSmoothing override immediately exposes active snapshot
      final t10 = t0.add(const Duration(seconds: 10));
      tracker.processSample(
        lat: 3.103,
        lng: 101.703,
        speedKmh: 100,
        resolvedLimit: limit,
        timestamp: t10,
        skipSmoothing: true,
      );
      final manualSnap = tracker.activeEpisodeSnapshot(t10);
      expect(manualSnap, isNotNull);
      expect(manualSnap!.peakSpeedKmh, 100.0);
      expect(manualSnap.durationSec, 3);
      expect(manualSnap.severity, Severity.critical);

      // Closing a debounced manual episode within < 3s still records the episode (prevents rebound)
      final t11 = t0.add(const Duration(seconds: 11));
      final manualClose = tracker.processSample(
        lat: 3.104,
        lng: 101.704,
        speedKmh: 50,
        resolvedLimit: limit,
        timestamp: t11,
        skipSmoothing: true,
      );
      expect(manualClose.completedEpisode, isNotNull);
      expect(manualClose.completedEpisode!.durationSec, 3);
      expect(manualClose.completedEpisode!.peakSpeedKmh, 100.0);
      expect(tracker.violationCount, 2);
    });
  });
}
