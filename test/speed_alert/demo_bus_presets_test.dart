import 'package:bussejiwa/core/models/models.dart';
import 'package:bussejiwa/features/rating/rating_config.dart';
import 'package:bussejiwa/features/speed_alert/demo_bus_presets.dart';
import 'package:bussejiwa/features/speed_alert/speed_compliance_tracker.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('FeaturedDemoBuses', () {
    test('defines WXY 1234, PNQ 5678, and JDT 9012 with exact origins, destinations, and baselines', () {
      expect(FeaturedDemoBuses.all.length, 3);

      // WXY 1234: Penang Sentral -> TBS Kuala Lumpur, baseline 89
      final wxy = FeaturedDemoBuses.byPlate('wxy1234')!;
      expect(wxy.busId, 'demo_bus_01');
      expect(wxy.operatorName, 'Konsortium Bas Ekspres');
      expect(wxy.baselineScore, 89.0);
      expect(wxy.origin.label, 'Penang Sentral');
      expect(wxy.origin.lat, closeTo(5.3945, 0.001));
      expect(wxy.origin.lng, closeTo(100.3652, 0.001));
      expect(wxy.destination.label, 'TBS Kuala Lumpur');
      expect(wxy.destination.lat, closeTo(3.0772, 0.001));
      expect(wxy.destination.lng, closeTo(101.7114, 0.001));

      // PNQ 5678: Jertih -> Tanjung Malim, baseline 94
      final pnq = FeaturedDemoBuses.byPlate('PNQ-5678')!;
      expect(pnq.busId, 'demo_bus_02');
      expect(pnq.operatorName, 'Utara Liner Express');
      expect(pnq.baselineScore, 94.0);
      expect(pnq.origin.label, 'Jertih');
      expect(pnq.origin.lat, closeTo(5.7366, 0.001));
      expect(pnq.origin.lng, closeTo(102.4926, 0.001));
      expect(pnq.destination.label, 'Tanjung Malim');
      expect(pnq.destination.lat, closeTo(3.6836, 0.001));
      expect(pnq.destination.lng, closeTo(101.5205, 0.001));

      // JDT 9012: TBS Kuala Lumpur -> Larkin Sentral, baseline 46
      final jdt = FeaturedDemoBuses.byPlate('JDT 9012')!;
      expect(jdt.busId, 'demo_bus_03');
      expect(jdt.operatorName, 'Selatan Trans');
      expect(jdt.baselineScore, 46.0);
      expect(jdt.origin.label, 'TBS Kuala Lumpur');
      expect(jdt.origin.lat, closeTo(3.0772, 0.001));
      expect(jdt.origin.lng, closeTo(101.7114, 0.001));
      expect(jdt.destination.label, 'Larkin Sentral');
      expect(jdt.destination.lat, closeTo(1.4951, 0.001));
      expect(jdt.destination.lng, closeTo(103.7429, 0.001));

      // forBus resolves by ID or fallback Bus model
      expect(FeaturedDemoBuses.forBus(jdt.toFallbackBus())?.busId, 'demo_bus_03');
    });
  });

  group('DemoRatingCalculator', () {
    final now = DateTime(2026, 12, 13, 12, 0);

    test('starts at exact baseline score at 0 km and improves with compliant driving', () {
      for (final preset in FeaturedDemoBuses.all) {
        final calc = DemoRatingCalculator(
          baselineRating: preset.toBaselineRating(now),
        );

        final initial = calc.recalculate(
          demoDistanceKm: 0.0,
          demoDuration: Duration.zero,
          now: now,
        );
        expect(initial.score, preset.baselineScore);
        expect(initial.tripsCounted, preset.baselineTripsCounted);

        final afterCleanDrive = calc.recalculate(
          demoDistanceKm: 50.0,
          demoDuration: const Duration(minutes: 40),
          now: now,
        );
        expect(afterCleanDrive.score, greaterThan(preset.baselineScore));
        expect(afterCleanDrive.tripsCounted, preset.baselineTripsCounted + 1);
      }
    });

    test('ignores sub-grace minor episodes and deducts points on critical/sustained violations per RatingConfig', () {
      final calc = DemoRatingCalculator(
        baselineRating: FeaturedDemoBuses.pnq5678.toBaselineRating(now),
      );

      // Minor (+12% over 80 km/h limit) for only 20s (< 120s main road grace) -> 0 deduction
      calc.addEpisode(
        CompletedViolationEpisode(
          timestamp: now.subtract(const Duration(minutes: 2)),
          lat: 5.73,
          lng: 102.49,
          peakSpeedKmh: 90.0,
          limitKmh: 80.0,
          durationSec: 20,
          severity: Severity.warning,
          roadName: 'East-West Highway',
          highRiskZone: false,
          roadClass: 'primary',
        ),
        busId: 'demo_bus_02',
      );

      final afterSubGrace = calc.recalculate(
        demoDistanceKm: 0.0,
        demoDuration: const Duration(minutes: 5),
        now: now,
      );
      expect(afterSubGrace.score, 94.0);
      expect(
        afterSubGrace.violationsLast30Days,
        FeaturedDemoBuses.pnq5678.baselineViolationsLast30Days,
      );

      // Critical (>= 50% over 60 km/h limit -> 95 km/h) counts immediately (even < grace)
      // Expect RatingConfig deductions: -3 freq, -10 magnitude, -(0.5 * 60/60) dur = -13.5 from base
      calc.addEpisode(
        CompletedViolationEpisode(
          timestamp: now.subtract(const Duration(minutes: 1)),
          lat: 5.70,
          lng: 102.40,
          peakSpeedKmh: 95.0,
          limitKmh: 60.0,
          durationSec: 60,
          severity: Severity.critical,
          roadName: 'Jalan Gerik',
          highRiskZone: true,
          roadClass: 'tertiary',
        ),
        busId: 'demo_bus_02',
      );

      final afterCritical = calc.recalculate(
        demoDistanceKm: 2.0,
        demoDuration: const Duration(minutes: 6),
        now: now,
      );
      expect(afterCritical.score, lessThan(85.0));
      expect(
        afterCritical.violationsLast30Days,
        FeaturedDemoBuses.pnq5678.baselineViolationsLast30Days + 1,
      );
      expect(
        afterCritical.penalties[PenaltyKey.magnitude],
        greaterThanOrEqualTo(RatingConfig.standard.dangerPoints),
      );

      // Reset clears demo violations and restores baseline score
      calc.reset();
      final afterReset = calc.recalculate(
        demoDistanceKm: 0.0,
        demoDuration: Duration.zero,
        now: now,
      );
      expect(afterReset.score, 94.0);
    });

    test('deducts points immediately for an ongoing activeEpisode and transitions cleanly without double-counting when completed', () {
      final calc = DemoRatingCalculator(
        baselineRating: FeaturedDemoBuses.wxy1234.toBaselineRating(now),
      );
      final ongoing = CompletedViolationEpisode(
        timestamp: now.subtract(const Duration(seconds: 10)),
        lat: 5.3945,
        lng: 100.3652,
        peakSpeedKmh: 140.0,
        limitKmh: 90.0,
        durationSec: 10,
        severity: Severity.critical,
        roadName: 'PLUS Highway',
        highRiskZone: false,
        roadClass: 'motorway',
      );

      final duringOverspeed = calc.recalculate(
        demoDistanceKm: 0.4,
        demoDuration: const Duration(seconds: 20),
        activeEpisode: ongoing,
        now: now,
      );
      expect(duringOverspeed.score, lessThan(89.0));
      expect(
        duringOverspeed.violationsLast30Days,
        FeaturedDemoBuses.wxy1234.baselineViolationsLast30Days + 1,
      );

      calc.addEpisode(ongoing, busId: 'demo_bus_01');
      final afterClosed = calc.recalculate(
        demoDistanceKm: 0.4,
        demoDuration: const Duration(seconds: 20),
        activeEpisode: null,
        now: now,
      );
      expect(afterClosed.score, duringOverspeed.score);
      expect(afterClosed.violationsLast30Days, duringOverspeed.violationsLast30Days);

      // Regression: subsequent clean distance accumulation must NOT rebound the score upward
      final afterMoreCleanKm = calc.recalculate(
        demoDistanceKm: 45.0,
        demoDuration: const Duration(minutes: 40),
        activeEpisode: null,
        now: now.add(const Duration(minutes: 39)),
      );
      expect(afterMoreCleanKm.score, lessThanOrEqualTo(afterClosed.score));
    });
  });
}
