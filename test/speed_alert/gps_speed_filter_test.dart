import 'package:bussejiwa/features/speed_alert/gps_speed_filter.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('GpsSpeedFilter', () {
    final t0 = DateTime(2026, 12, 11, 4, 0, 0);

    test('accepts accuracy 0.0 and <=60 m, rejects >60 m without mutating state', () {
      final filter = GpsSpeedFilter();

      final bad = filter.process(
        lat: 3.1342,
        lng: 101.6865,
        timestamp: t0,
        accuracyM: 65.0,
        reportedSpeedMs: 20.0,
      );
      expect(bad.accepted, isFalse);
      expect(bad.rejectReason, GpsRejectReason.poorAccuracy);
      expect(bad.smoothedSpeedKmh, 0.0);

      final emulatorAcc = filter.process(
        lat: 3.1342,
        lng: 101.6865,
        timestamp: t0.add(const Duration(seconds: 1)),
        accuracyM: 0.0,
        reportedSpeedMs: 10.0, // 36 km/h
      );
      expect(emulatorAcc.accepted, isTrue);
      expect(emulatorAcc.smoothedSpeedKmh, closeTo(36.0, 0.01));

      final borderline = filter.process(
        lat: 3.1343,
        lng: 101.6865,
        timestamp: t0.add(const Duration(seconds: 2)),
        accuracyM: 55.0,
        reportedSpeedMs: 10.0, // 36 km/h
      );
      expect(borderline.accepted, isTrue);
      expect(borderline.smoothedSpeedKmh, closeTo(36.0, 0.01));
    });

    test('uses positive Doppler reportedSpeedMs on real devices and falls back to Haversine Δdistance/Δtime on emulators', () {
      final filter = GpsSpeedFilter();

      // First sample with speed = -1 and accuracy = 0.0 (typical emulator / desktop)
      final s0 = filter.process(
        lat: 3.10000,
        lng: 101.60000,
        timestamp: t0,
        accuracyM: 0.0,
        reportedSpeedMs: -1.0,
      );
      expect(s0.accepted, isTrue);
      expect(s0.smoothedSpeedKmh, 0.0);
      expect(s0.usedFallbackSpeed, isFalse);

      // 10 seconds later, ~100 m north -> ~36 km/h (~10 m/s) via coordinate delta
      final s1 = filter.process(
        lat: 3.10090,
        lng: 101.60000,
        timestamp: t0.add(const Duration(seconds: 10)),
        accuracyM: 0.0,
        reportedSpeedMs: 0.0,
      );
      expect(s1.accepted, isTrue);
      expect(s1.usedFallbackSpeed, isTrue);
      expect(s1.rawSpeedKmh, inInclusiveRange(33.0, 39.0));
      expect(s1.smoothedSpeedKmh, inInclusiveRange(15.0, 22.0));

      // Real-device Doppler fix (~54 km/h) overrides coordinate-delta fallback
      final s2 = filter.process(
        lat: 3.10105,
        lng: 101.60000,
        timestamp: t0.add(const Duration(seconds: 12)),
        accuracyM: 8.0,
        reportedSpeedMs: 15.0, // 54 km/h
      );
      expect(s2.accepted, isTrue);
      expect(s2.usedFallbackSpeed, isFalse);
      expect(s2.rawSpeedKmh, closeTo(54.0, 0.01));
    });

    test('rejects sudden 0 -> 74 km/h spike and speeds above 160 km/h', () {
      final filter = GpsSpeedFilter();

      filter.process(
        lat: 3.1342,
        lng: 101.6865,
        timestamp: t0,
        accuracyM: 10.0,
        reportedSpeedMs: 0.0,
      );

      // Single-frame jump to 74 km/h in 1 second -> accel 74 km/h/s > 15 km/h/s
      final spike = filter.process(
        lat: 3.1342,
        lng: 101.6865,
        timestamp: t0.add(const Duration(seconds: 1)),
        accuracyM: 10.0,
        reportedSpeedMs: 74.0 / 3.6,
      );
      expect(spike.accepted, isFalse);
      expect(spike.rejectReason, GpsRejectReason.unrealisticAcceleration);
      expect(filter.lastSmoothedSpeedKmh, 0.0);

      // Unrealistic > 160 km/h
      final tooFast = filter.process(
        lat: 3.1342,
        lng: 101.6865,
        timestamp: t0.add(const Duration(seconds: 2)),
        accuracyM: 10.0,
        reportedSpeedMs: 180.0 / 3.6,
      );
      expect(tooFast.accepted, isFalse);
      expect(tooFast.rejectReason, GpsRejectReason.unrealisticSpeed);
    });

    test('smooths speed with rolling window and clamps <3 km/h deadzone to 0', () {
      final filter = GpsSpeedFilter();

      // Feed small stationary drift speeds (< 3 km/h)
      for (var i = 0; i < 4; i++) {
        final s = filter.process(
          lat: 3.1342,
          lng: 101.6865,
          timestamp: t0.add(Duration(seconds: i * 2)),
          accuracyM: 10.0,
          reportedSpeedMs: 2.2 / 3.6,
        );
        expect(s.accepted, isTrue);
        expect(s.smoothedSpeedKmh, 0.0);
      }

      // Gradual acceleration within 15 km/h/s limit
      final step1 = filter.process(
        lat: 3.1343,
        lng: 101.6865,
        timestamp: t0.add(const Duration(seconds: 8)),
        accuracyM: 10.0,
        reportedSpeedMs: 12.0 / 3.6,
      );
      final step2 = filter.process(
        lat: 3.1344,
        lng: 101.6865,
        timestamp: t0.add(const Duration(seconds: 10)),
        accuracyM: 10.0,
        reportedSpeedMs: 24.0 / 3.6,
      );
      expect(step1.accepted, isTrue);
      expect(step2.accepted, isTrue);
      expect(step2.smoothedSpeedKmh, closeTo((2.2 + 2.2 + 12.0 + 24.0) / 4, 0.1));
    });

    test('recovers baseline after 3 consecutive valid samples in a new speed regime', () {
      final filter = GpsSpeedFilter();

      filter.process(
        lat: 3.1342,
        lng: 101.6865,
        timestamp: t0,
        accuracyM: 8.0,
        reportedSpeedMs: 0.0,
      );

      // 2 samples at 60 km/h (1s apart) are rejected as spikes
      final r1 = filter.process(
        lat: 3.1343,
        lng: 101.6865,
        timestamp: t0.add(const Duration(seconds: 1)),
        accuracyM: 8.0,
        reportedSpeedMs: 60.0 / 3.6,
      );
      final r2 = filter.process(
        lat: 3.1344,
        lng: 101.6865,
        timestamp: t0.add(const Duration(seconds: 2)),
        accuracyM: 8.0,
        reportedSpeedMs: 60.0 / 3.6,
      );
      // 3rd consecutive valid sample recovers baseline
      final r3 = filter.process(
        lat: 3.1345,
        lng: 101.6865,
        timestamp: t0.add(const Duration(seconds: 3)),
        accuracyM: 8.0,
        reportedSpeedMs: 60.0 / 3.6,
      );

      expect(r1.accepted, isFalse);
      expect(r2.accepted, isFalse);
      expect(r3.accepted, isTrue);
      expect(r3.smoothedSpeedKmh, closeTo(60.0, 0.01));
    });

    test('filters simulated indoor stationary Wi-Fi jitter to 0 km/h', () {
      final filter = GpsSpeedFilter();

      // Mix of poor-accuracy fixes (>60m) and small 1m jitter with speed=0
      final samples = [
        (lat: 5.41450, lng: 100.32970, acc: 120.0, speedMs: 20.5),
        (lat: 5.41450, lng: 100.32970, acc: 18.0, speedMs: 0.0),
        (lat: 5.41520, lng: 100.32970, acc: 85.0, speedMs: 25.0),
        (lat: 5.41451, lng: 100.32971, acc: 22.0, speedMs: -1.0),
        (lat: 5.41450, lng: 100.32970, acc: 20.0, speedMs: 0.0),
        (lat: 5.41590, lng: 100.33020, acc: 15.0, speedMs: -1.0), // sudden 200m jump -> rejected
      ];

      for (var i = 0; i < samples.length; i++) {
        final s = samples[i];
        final res = filter.process(
          lat: s.lat,
          lng: s.lng,
          timestamp: t0.add(Duration(seconds: i * 2)),
          accuracyM: s.acc,
          reportedSpeedMs: s.speedMs,
        );
        expect(res.smoothedSpeedKmh, lessThan(3.0));
      }
      expect(filter.lastSmoothedSpeedKmh, 0.0);
    });

    test('accepts mock/emulator accuracy 0.0 and recovers after 3 consecutive teleport fixes', () {
      final filter = GpsSpeedFilter();

      // Initial emulator fix in Mountain View with accuracy 0.0
      final mv = filter.process(
        lat: 37.4220,
        lng: -122.0840,
        timestamp: t0,
        accuracyM: 0.0,
        reportedSpeedMs: 0.0,
      );
      expect(mv.accepted, isTrue);
      expect(mv.smoothedSpeedKmh, 0.0);

      // Single jump to Malaysia is rejected as coordinateJump
      final jump1 = filter.process(
        lat: 5.4145,
        lng: 100.3297,
        timestamp: t0.add(const Duration(seconds: 2)),
        accuracyM: 0.0,
        reportedSpeedMs: 0.0,
      );
      final jump2 = filter.process(
        lat: 5.4145,
        lng: 100.3297,
        timestamp: t0.add(const Duration(seconds: 4)),
        accuracyM: 0.0,
        reportedSpeedMs: 0.0,
      );
      // 3rd consecutive fix at the new location recovers baseline cleanly
      final jump3 = filter.process(
        lat: 5.4145,
        lng: 100.3297,
        timestamp: t0.add(const Duration(seconds: 6)),
        accuracyM: 0.0,
        reportedSpeedMs: 0.0,
      );

      expect(jump1.accepted, isFalse);
      expect(jump2.accepted, isFalse);
      expect(jump3.accepted, isTrue);
      expect(jump3.lat, 5.4145);
      expect(jump3.smoothedSpeedKmh, 0.0);
    });

    test('resets fallback speed to 0 on long gap without reported speed', () {
      final filter = GpsSpeedFilter();

      filter.process(
        lat: 3.1342,
        lng: 101.6865,
        timestamp: t0,
        accuracyM: 0.0,
        reportedSpeedMs: 0.0,
      );
      // Moving slowly first
      final moving = filter.process(
        lat: 3.1343,
        lng: 101.6865,
        timestamp: t0.add(const Duration(seconds: 2)),
        accuracyM: 0.0,
        reportedSpeedMs: 0.0,
      );
      expect(moving.accepted, isTrue);
      expect(moving.smoothedSpeedKmh, greaterThan(5.0));

      // After >30s signal gap with no Doppler speed, treat as fresh baseline at 0 km/h
      final reacquired = filter.process(
        lat: 3.1400,
        lng: 101.6900,
        timestamp: t0.add(const Duration(seconds: 45)),
        accuracyM: 0.0,
        reportedSpeedMs: 0.0,
      );
      expect(reacquired.accepted, isTrue);
      expect(reacquired.usedFallbackSpeed, isFalse);
      expect(reacquired.smoothedSpeedKmh, 0.0);
    });

    test('resets speed to 0 via stationary timeout on silence and stationary fixes', () {
      final filter = GpsSpeedFilter(
        stationaryTimeout: const Duration(seconds: 5),
      );

      // Move smoothly at ~18 km/h -> ~28.8 km/h using gradual Doppler speeds
      filter.process(
        lat: 3.1000,
        lng: 101.6000,
        timestamp: t0,
        accuracyM: 5.0,
        reportedSpeedMs: 5.0, // 18 km/h
      );
      final cruise = filter.process(
        lat: 3.1001,
        lng: 101.6000,
        timestamp: t0.add(const Duration(seconds: 2)),
        accuracyM: 5.0,
        reportedSpeedMs: 8.0, // 28.8 km/h
      );
      expect(cruise.smoothedSpeedKmh, greaterThan(20.0));

      // Before 5 seconds of silence, decayIfStationary returns false
      expect(filter.decayIfStationary(t0.add(const Duration(seconds: 5))), isFalse);
      // At >= 5 seconds after last fix, decayIfStationary resets speed to 0
      expect(filter.decayIfStationary(t0.add(const Duration(seconds: 7))), isTrue);
      expect(filter.lastSmoothedSpeedKmh, 0.0);

      // Case B: stationary incoming fixes after moving -> flush after 5s stationary
      filter.reset();
      filter.process(
        lat: 3.1000,
        lng: 101.6000,
        timestamp: t0,
        accuracyM: 5.0,
        reportedSpeedMs: 5.0, // 18 km/h
      );
      final decelerated = filter.process(
        lat: 3.10002,
        lng: 101.6000,
        timestamp: t0.add(const Duration(seconds: 2)),
        accuracyM: 5.0,
        reportedSpeedMs: 0.5, // 1.8 km/h, accel (18-1.8)/2 = 8.1 <= 15
      );
      expect(decelerated.accepted, isTrue);
      expect(decelerated.smoothedSpeedKmh, greaterThan(3.0)); // rolling avg keeps > 3

      // At t0 + 5s since lastMovingTimestamp (t0), stationary timeout flushes window
      final stopped = filter.process(
        lat: 3.10002,
        lng: 101.6000,
        timestamp: t0.add(const Duration(seconds: 5)),
        accuracyM: 5.0,
        reportedSpeedMs: 0.0,
      );
      expect(stopped.accepted, isTrue);
      expect(stopped.smoothedSpeedKmh, 0.0);
    });
  });
}
